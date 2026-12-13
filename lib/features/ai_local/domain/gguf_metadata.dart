import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// GGUF 文件头解析。
///
/// 只在**导入前**做两件事：
/// 1. 确认这真的是 GGUF（magic + 版本），而不是把随便一个 bin / zip 改名成 `.gguf`；
/// 2. 读出架构名与模型名，供界面显示与引擎兼容性提示。
///
/// 明确不做的事：
/// - 不校验张量数据完整性（要读完 1GB 才能算，导入时就该只做快速判断）；
/// - 不判断"这个架构当前引擎支不支持"——那要问原生层，这里只是把架构名交出去；
/// - 不认为"解析通过 = 一定能加载"。真的能不能跑，只有实际加载才知道。
///
/// 因此本类给出的结论一律是"格式**看起来**合法"，绝不能对外说成"模型可用"。
class GgufMetadata {
  const GgufMetadata({
    required this.version,
    required this.tensorCount,
    required this.metadataCount,
    this.architecture,
    this.name,
    this.contextLength,
  });

  /// GGUF 容器版本，官方当前为 2 与 3。
  final int version;
  final int tensorCount;
  final int metadataCount;

  /// `general.architecture`，例如 `qwen35`、`qwen3`。引擎按它选计算图。
  final String? architecture;

  /// `general.name`，仅供界面显示，不参与任何判断。
  final String? name;

  /// `*.context_length`，模型训练上下文，供界面提示，不参与判断。
  final int? contextLength;

  /// 界面用的一行摘要。
  String get summary {
    final String arch = architecture ?? '未知架构';
    final String modelName = name ?? '未命名模型';
    return '$modelName · $arch · GGUF v$version';
  }
}

/// 解析失败的原因。全部是**结构性**问题，不涉及语义。
enum GgufFormatProblem {
  /// 前 4 个字节不是 `GGUF`。
  badMagic,

  /// 版本不是 2 或 3。
  unsupportedVersion,

  /// 文件被截断：读到一半没有数据了。
  truncated,

  /// 元数据里字段长度荒谬（例如声称字符串有 2^63 字节）。
  corruptedValue,

  /// 读文件本身失败（权限、IO 错误）。
  unreadable,

  /// 声明了元数据数量，却一个架构字段都没读到。
  missingArchitecture,
}

class GgufFormatException implements Exception {
  const GgufFormatException(this.problem, this.detail);

  final GgufFormatProblem problem;
  final String detail;

  /// 给用户看的中文说明。不带路径，不带字节偏移之外的内部细节。
  String get message {
    switch (problem) {
      case GgufFormatProblem.badMagic:
        return '不是 GGUF 模型文件（文件头不匹配），请确认选的是 .gguf 模型权重';
      case GgufFormatProblem.unsupportedVersion:
        return 'GGUF 版本不受支持：$detail';
      case GgufFormatProblem.truncated:
        return '模型文件不完整（读取时被截断），可能下载或复制中断';
      case GgufFormatProblem.corruptedValue:
        return '模型文件元数据异常：$detail';
      case GgufFormatProblem.unreadable:
        return '无法读取模型文件：$detail';
      case GgufFormatProblem.missingArchitecture:
        return '模型文件缺少架构信息，引擎无法判断如何加载';
    }
  }

  @override
  String toString() => 'GgufFormatException(${problem.name}: $detail)';
}

/// GGUF 读取。默认只读前 [defaultMaxBytes] 字节——元数据总在最前面，
/// 没必要为了校验把一个 1GB 的文件整个读进内存（手机上会直接 OOM）。
class GgufReader {
  const GgufReader._();

  /// 4 MiB 对任何真实模型都绰绰有余：Qwen3.5-2B 的全部 KV 元数据不到 100 KB。
  static const int defaultMaxBytes = 4 * 1024 * 1024;

  /// 从文件读取并解析。文件不足 4 MiB 时按实际长度读。
  static Future<GgufMetadata> readFile(
    File file, {
    int maxBytes = defaultMaxBytes,
  }) async {
    final int length;
    try {
      length = await file.length();
    } on FileSystemException catch (error) {
      throw GgufFormatException(
        GgufFormatProblem.unreadable,
        error.osError?.message ?? error.message,
      );
    }
    if (length <= 0) {
      throw const GgufFormatException(
        GgufFormatProblem.truncated,
        '文件为空',
      );
    }
    final int toRead = length < maxBytes ? length : maxBytes;
    Uint8List bytes;
    try {
      final RandomAccessFile handle = await file.open();
      try {
        bytes = await handle.read(toRead);
      } finally {
        await handle.close();
      }
    } on FileSystemException catch (error) {
      throw GgufFormatException(
        GgufFormatProblem.unreadable,
        error.osError?.message ?? error.message,
      );
    }
    return readBytes(bytes);
  }

  /// 最多扫多少条元数据。
  ///
  /// 真实的 Qwen 系 GGUF 里，`general.architecture`、`general.name`、
  /// `*.context_length` 都在前 20 条以内；再往后就是分词器词表（十几万条字符串），
  /// 而导入校验只读前 4 MiB，继续扫只会撞上"读不完"。
  /// 40 条是给字段顺序异常的文件留的余量。
  static const int maxKvScan = 40;

  /// 从字节解析。
  ///
  /// 关于"读到一半断了"的处理口径：
  /// - **还没拿到架构**就断了 → 抛 [GgufFormatProblem.truncated]，判为损坏；
  /// - **已经拿到架构**、后续元数据读不完 → 接受，返回已知部分。
  ///   因为架构是唯一必需的字段，而没读完多半是分词器词表太大撞上 4 MiB 上限。
  ///   真正能否加载，仍然要由原生层实际加载来回答。
  /// - 结构性损坏（长度荒谬、类型编号未知）**任何情况下都不吞**——
  ///   这类文件一定是坏的，不能因为架构字段恰好在前面就放过。
  static GgufMetadata readBytes(Uint8List bytes) {
    final _Cursor cursor = _Cursor(bytes);

    // magic: 4 字节 ASCII "GGUF"
    if (cursor.remaining < 4) {
      throw const GgufFormatException(GgufFormatProblem.truncated, '不足 4 字节，连文件头都不完整');
    }
    final int m0 = cursor.u8();
    final int m1 = cursor.u8();
    final int m2 = cursor.u8();
    final int m3 = cursor.u8();
    if (m0 != 0x47 || m1 != 0x47 || m2 != 0x55 || m3 != 0x46) {
      throw GgufFormatException(
        GgufFormatProblem.badMagic,
        '前四字节为 ${_hex(<int>[m0, m1, m2, m3])}，期望 47 47 55 46 ("GGUF")',
      );
    }

    final int version = cursor.u32();
    if (version != 2 && version != 3) {
      throw GgufFormatException(
        GgufFormatProblem.unsupportedVersion,
        'v$version（仅支持 v2 / v3）',
      );
    }

    final int tensorCount = cursor.u64();
    final int metadataCount = cursor.u64();

    // 单个 KV 至少 12 字节（key 长度 8 + 类型 4），这里只用来挡住荒谬计数，
    // 真正的边界由 _Cursor 在每次读取时检查。
    if (metadataCount > bytes.length) {
      throw GgufFormatException(
        GgufFormatProblem.corruptedValue,
        '声称有 $metadataCount 条元数据，超过文件本身长度',
      );
    }

    String? architecture;
    String? name;
    int? contextLength;

    int index = 0;
    final int scanLimit =
        metadataCount < maxKvScan ? metadataCount : maxKvScan;
    try {
      for (; index < scanLimit; index++) {
        final String key = cursor.string();
        final int type = cursor.u32();

        if (type == _typeString) {
          final String value = cursor.string();
          if (key == 'general.architecture') {
            architecture = value;
          } else if (key == 'general.name') {
            name = value;
          }
        } else if (type == _typeUint32 || type == _typeInt32) {
          final int value = cursor.u32();
          if (key.endsWith('.context_length') && contextLength == null) {
            contextLength = value;
          }
        } else if (type == _typeUint64 || type == _typeInt64) {
          final int value = cursor.u64();
          if (key.endsWith('.context_length') && contextLength == null) {
            contextLength = value;
          }
        } else {
          cursor.skipValue(type);
        }

        // 三个字段齐了就可以停。再往后是分词器词表，动辄十几万条字符串，
        // 而我们只读前 4 MiB，读它既没必要也读不完。
        if (architecture != null && name != null && contextLength != null) {
          break;
        }
      }
    } on GgufFormatException catch (error) {
      // 只容忍"读不完"，不容忍结构性损坏。
      // 吞掉 corruptedValue 会把真正坏掉的文件当成合法模型放进来。
      if (error.problem != GgufFormatProblem.truncated) {
        rethrow;
      }
      if (architecture == null) {
        rethrow;
      }
      // 架构已拿到：后续元数据超出读取范围，接受已读部分。
    }

    if (architecture == null) {
      throw GgufFormatException(
        GgufFormatProblem.missingArchitecture,
        '已读 $index 条元数据，未见 general.architecture',
      );
    }

    return GgufMetadata(
      version: version,
      tensorCount: tensorCount,
      metadataCount: metadataCount,
      architecture: architecture,
      name: name,
      contextLength: contextLength,
    );
  }

  static String _hex(List<int> values) =>
      values.map((int v) => v.toRadixString(16).padLeft(2, '0')).join(' ');
}

// GGUF 元数据类型编号（官方 gguf 规范）。
const int _typeUint8 = 0;
const int _typeInt8 = 1;
const int _typeUint16 = 2;
const int _typeInt16 = 3;
const int _typeUint32 = 4;
const int _typeInt32 = 5;
const int _typeFloat32 = 6;
const int _typeBool = 7;
const int _typeString = 8;
const int _typeArray = 9;
const int _typeUint64 = 10;
const int _typeInt64 = 11;
const int _typeFloat64 = 12;

/// 小端游标。每个读取方法都先检查剩余长度，越界一律抛 [GgufFormatProblem.truncated]。
class _Cursor {
  _Cursor(this._bytes) : _view = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _view;
  int _offset = 0;

  int get remaining => _bytes.length - _offset;

  void _need(int n) {
    if (remaining < n) {
      throw GgufFormatException(
        GgufFormatProblem.truncated,
        '偏移 $_offset 处需要 $n 字节，只剩 $remaining',
      );
    }
  }

  int u8() {
    _need(1);
    return _bytes[_offset++];
  }

  int u32() {
    _need(4);
    final int v = _view.getUint32(_offset, Endian.little);
    _offset += 4;
    return v;
  }

  /// GGUF 用 uint64 表示长度与计数。Dart 的 int 是 64 位有符号，超出范围会变负数，
  /// 这类值一定是损坏，直接拒绝而不是截断使用。
  int u64() {
    _need(8);
    final int v = _view.getUint64(_offset, Endian.little);
    _offset += 8;
    if (v < 0) {
      throw GgufFormatException(
        GgufFormatProblem.corruptedValue,
        '偏移 ${_offset - 8} 处的 64 位整数溢出：${v.toUnsigned(64)}',
      );
    }
    return v;
  }

  /// GGUF 字符串：uint64 长度 + UTF-8 字节（无终止符）。
  String string() {
    final int length = u64();
    if (length > remaining) {
      throw GgufFormatException(
        GgufFormatProblem.corruptedValue,
        '字符串声称长度 $length，超过剩余 $remaining 字节',
      );
    }
    final int start = _offset;
    _offset += length;
    // 允许非法 UTF-8 不炸：模型名里出现怪字符不该导致导入失败，替换即可。
    return const Utf8Decoder(allowMalformed: true)
        .convert(Uint8List.sublistView(_bytes, start, start + length));
  }

  /// 跳过一个已知类型的值。数组递归跳过。
  void skipValue(int type) {
    switch (type) {
      case _typeUint8:
      case _typeInt8:
      case _typeBool:
        _need(1);
        _offset += 1;
      case _typeUint16:
      case _typeInt16:
        _need(2);
        _offset += 2;
      case _typeUint32:
      case _typeInt32:
      case _typeFloat32:
        _need(4);
        _offset += 4;
      case _typeUint64:
      case _typeInt64:
      case _typeFloat64:
        _need(8);
        _offset += 8;
      case _typeString:
        string();
      case _typeArray:
        final int elementType = u32();
        final int count = u64();
        // 每个元素至少 1 字节；据此挡住"声称 10 亿个元素"这类损坏值，
        // 否则下面的循环会在小文件上白转很久。
        if (count > remaining) {
          throw GgufFormatException(
            GgufFormatProblem.corruptedValue,
            '数组声称 $count 个元素，超过剩余 $remaining 字节',
          );
        }
        for (int i = 0; i < count; i++) {
          skipValue(elementType);
        }
      default:
        throw GgufFormatException(
          GgufFormatProblem.corruptedValue,
          '未知元数据类型编号 $type',
        );
    }
  }
}
