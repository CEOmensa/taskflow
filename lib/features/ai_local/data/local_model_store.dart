import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/gguf_metadata.dart';
import '../domain/model_import_check.dart';
import 'atomic_file_replace.dart';

/// 本地模型的生命周期状态。
///
/// 刻意把「已导入」和「可用」分开：
/// - [imported] 只表示**文件在位、格式通过检查**，引擎还没加载过它；
/// - [ready] 只由原生层**实际加载成功**之后才允许进入。
///
/// 把两者合并，就等于用一个 GGUF 文件头去宣称"模型可用了"——这正是
/// 指令里明确禁止的写法。
enum LocalModelPhase {
  /// 没有导入任何模型。
  none,

  /// 正在复制文件。
  importing,

  /// 正在让引擎加载（由推理层驱动）。
  loading,

  /// 文件在位且检查通过，但引擎尚未加载。
  imported,

  /// 引擎已加载，可以推理。
  ready,

  /// 上一次操作失败。
  failed,
}

/// 模型记录的持久化形态。**不存绝对路径**：路径由目录推出来，
/// 存进去既没意义，也容易在下一次安装目录变化后变成死路。
class LocalModelRecord {
  const LocalModelRecord({
    required this.fileName,
    required this.displayName,
    required this.bytes,
    required this.importedAt,
    this.architecture,
    this.modelName,
    this.contextLength,
    this.wantsLoaded = false,
  });

  /// 应用私有目录下的落地文件名（固定，不采用用户选的原始文件名，
  /// 避免 `../` 之类的路径穿越与超长文件名）。
  final String fileName;

  /// 给界面显示的原始文件名。
  final String displayName;
  final int bytes;
  final DateTime importedAt;
  final String? architecture;
  final String? modelName;
  final int? contextLength;

  /// 用户**上次把模型留在内存里**（加载成功、没有按过卸载）。
  ///
  /// 这是"意图"，不是"状态"：进程被系统回收后引擎一定不在了，但用户
  /// 的意图还在。带上它，助手页才能在下次打开时把模型恢复回来，而不是
  /// 悄悄退回演示模式；用户主动点过卸载之后，这里就是 false，不会再
  /// 被自动装回去。
  final bool wantsLoaded;

  LocalModelRecord copyWith({bool? wantsLoaded}) => LocalModelRecord(
        fileName: fileName,
        displayName: displayName,
        bytes: bytes,
        importedAt: importedAt,
        architecture: architecture,
        modelName: modelName,
        contextLength: contextLength,
        wantsLoaded: wantsLoaded ?? this.wantsLoaded,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'fileName': fileName,
        'displayName': displayName,
        'bytes': bytes,
        'importedAt': importedAt.toIso8601String(),
        'architecture': architecture,
        'modelName': modelName,
        'contextLength': contextLength,
        'wantsLoaded': wantsLoaded,
      };

  static LocalModelRecord? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final Object? fileName = raw['fileName'];
    final Object? bytes = raw['bytes'];
    if (fileName is! String || fileName.isEmpty || bytes is! int) {
      return null;
    }
    return LocalModelRecord(
      fileName: fileName,
      displayName: raw['displayName'] is String
          ? raw['displayName'] as String
          : fileName,
      bytes: bytes,
      importedAt: DateTime.tryParse('${raw['importedAt']}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      architecture: raw['architecture'] as String?,
      modelName: raw['modelName'] as String?,
      contextLength: raw['contextLength'] as int?,
      // 老记录没有这个字段：默认 false，宁可让用户多点一次"加载模型"，
      // 也不要在升级后无提示地吃掉几百 MB 内存。
      wantsLoaded: raw['wantsLoaded'] == true,
    );
  }
}

/// 一次导入尝试的结果。
enum ModelImportOutcome {
  /// 导入成功，文件已落地。
  imported,

  /// 用户取消。
  cancelled,

  /// 检查未通过（格式、空间、损坏等）。
  rejected,

  /// 复制过程中出错（IO 失败、空间在复制中耗尽）。
  failed,

  /// 已有导入在进行中。
  busy,
}

class ModelImportResult {
  const ModelImportResult(this.outcome, {this.message, this.check});

  final ModelImportOutcome outcome;

  /// 给用户看的一句话；成功时为 null。
  final String? message;
  final ModelImportCheck? check;

  bool get success => outcome == ModelImportOutcome.imported;
}

/// 本地模型存储。
///
/// 职责只有一件：**把用户选的文件安全地变成"应用私有目录里一个通过格式检查的文件"**。
/// 它不加载模型、不推理、不碰数据库。
///
/// 几个刻意的设计：
/// 1. 先写临时文件，校验通过才 rename——中途失败不会留下一个看起来可用的半个模型；
/// 2. 落地文件名固定为 `model.gguf`，不用用户原始文件名（路径穿越、超长名、编码问题全避开）；
/// 3. 复制按块进行并上报进度，不把 1GB 一次性读进内存（手机会直接被杀）；
/// 4. 支持取消：取消后删掉临时文件，状态回退到导入前。
class LocalModelStore extends ChangeNotifier {
  LocalModelStore({
    required Future<Directory> Function() directoryProvider,
    this.validator = const ModelImportValidator(),
    this.replaceStrategy = const AtomicFileReplace(),
  }) : _directoryProvider = directoryProvider;

  final Future<Directory> Function() _directoryProvider;
  final ModelImportValidator validator;

  /// 替换落地文件的方式。抽成可注入，是为了能测"改名失败"这条路径——
  /// 真机上的磁盘满是偶发的，不能靠等它发生来验证。
  final AtomicFileReplace replaceStrategy;

  /// 落地文件名。固定值，不来自用户输入。
  static const String modelFileName = 'model.gguf';
  static const String recordFileName = 'ai_local_model.json';
  static const String tempFileName = 'model.importing.part';

  /// 替换期间的旧模型备份。替换成功后才删；失败时改回原名。
  static const String backupFileName = 'model.gguf.bak';

  /// 复制块大小。1 MiB 在手机上是个折中：太小则进度回调过于频繁，
  /// 太大则取消响应变慢、进度条跳跃。
  static const int chunkBytes = 1024 * 1024;

  LocalModelRecord? _record;
  LocalModelPhase _phase = LocalModelPhase.none;
  double _progress = 0;
  String? _failureMessage;
  bool _cancelRequested = false;
  bool _importing = false;
  bool _disposed = false;

  LocalModelRecord? get record => _record;
  LocalModelPhase get phase => _phase;
  double get progress => _progress;
  String? get failureMessage => _failureMessage;
  bool get isImporting => _importing;

  /// 引擎是否可用。**只有 [LocalModelPhase.ready] 才算**。
  bool get isReady => _phase == LocalModelPhase.ready;

  /// 文件在位（可能还没被引擎加载）。
  bool get hasModel => _record != null && _phase != LocalModelPhase.none;

  /// 用户上次把模型留在了内存里（加载成功且没按过卸载）。
  bool get wantsLoaded => _record?.wantsLoaded == true;

  Directory? _directoryCache;

  /// 测试注入用：不依赖 path_provider。
  Future<Directory> ensureDirectory() async {
    final Directory cached = _directoryCache ??= await _directoryProvider();
    if (!await cached.exists()) {
      await cached.create(recursive: true);
    }
    return cached;
  }

  Directory get _directory {
    final Directory? cached = _directoryCache;
    if (cached == null) {
      throw StateError('请先 await ensureDirectory() 或 initialize()');
    }
    return cached;
  }

  File get modelFile => File('${_directory.path}${Platform.pathSeparator}$modelFileName');
  File get _tempFile => File('${_directory.path}${Platform.pathSeparator}$tempFileName');
  File get _backupFile => File('${_directory.path}${Platform.pathSeparator}$backupFileName');
  File get _recordFile => File('${_directory.path}${Platform.pathSeparator}$recordFileName');

  /// 启动时读取上次的记录。文件被外部删掉就当没有模型——
  /// 不能让界面显示"已导入"却指向一个不存在的文件。
  Future<void> initialize() async {
    await ensureDirectory();
    await _loadRecord();
  }

  Future<void> _loadRecord() async {
    // 上次进程在"旧模型已改名成备份、新模型还没就位"之间被杀掉时，
    // model.gguf 会缺失而 model.gguf.bak 还在——那是用户原本能用的模型，
    // 不清不响地丢掉 1 GB 等于让用户重新下载一遍。先尝试恢复再说。
    if (!await modelFile.exists() && await _backupFile.exists()) {
      try {
        await _backupFile.rename(modelFile.path);
      } on FileSystemException {
        // 恢复不了就按"没有模型"处理，但备份文件留着，不主动删用户数据。
      }
    }

    LocalModelRecord? record;
    try {
      if (await _recordFile.exists()) {
        record = LocalModelRecord.fromJson(
          jsonDecode(await _recordFile.readAsString()),
        );
      }
    } on FormatException {
      record = null;
    } on FileSystemException {
      record = null;
    }

    if (record != null && !await modelFile.exists()) {
      record = null;
      await _deleteQuietly(_recordFile);
    }

    _record = record;
    _phase = record == null ? LocalModelPhase.none : LocalModelPhase.imported;
    _progress = 0;
    _failureMessage = null;
    _notify();
  }

  /// 导入一个模型文件。
  ///
  /// [availableBytes] 由调用方从原生层取；取不到就传 null，
  /// 此时跳过空间检查但会留下一条提醒。
  Future<ModelImportResult> importModel(
    File source, {
    required int? availableBytes,
  }) async {
    if (_importing) {
      return const ModelImportResult(
        ModelImportOutcome.busy,
        message: '已有模型正在导入，请先等它结束或取消',
      );
    }
    // 立刻置位，而不是等检查完再置：否则两次快速点击会同时通过检查。
    _importing = true;
    _cancelRequested = false;
    final LocalModelPhase previousPhase = _record == null
        ? LocalModelPhase.none
        : LocalModelPhase.imported;

    try {
      await ensureDirectory();

      final ModelImportCheck check = await validator.check(
        file: source,
        availableBytes: availableBytes,
      );
      if (!check.acceptable) {
        // 导入失败不能把已有模型的可用状态一起打掉：
        // 用户手里明明还有一个能用的模型，界面不该变成"失败"。
        _phase = previousPhase;
        _failureMessage = check.rejectMessage;
        _notify();
        return ModelImportResult(
          ModelImportOutcome.rejected,
          message: check.rejectMessage,
          check: check,
        );
      }

      _phase = LocalModelPhase.importing;
      _progress = 0;
      _failureMessage = null;
      _notify();

      final String displayName = source.uri.pathSegments.isEmpty
          ? modelFileName
          : source.uri.pathSegments.last;

      final bool copied = await _copyWithProgress(source, check.fileBytes);
      if (!copied) {
        await _deleteQuietly(_tempFile);
        _phase = previousPhase;
        _progress = previousPhase == LocalModelPhase.none ? 0 : 1;
        _failureMessage = null;
        _notify();
        return const ModelImportResult(
          ModelImportOutcome.cancelled,
          message: '已取消导入',
        );
      }

      // 复制完再验一次文件头：防的是复制过程中被截断
      // （空间刚好耗尽时最常见），而不是防用户选错文件。
      final GgufMetadata metadata;
      try {
        metadata = await GgufReader.readFile(_tempFile);
      } on GgufFormatException catch (error) {
        await _deleteQuietly(_tempFile);
        _phase = previousPhase;
        _failureMessage = '复制后的文件校验失败：${error.message}';
        _notify();
        return ModelImportResult(
          ModelImportOutcome.failed,
          message: _failureMessage,
        );
      }

      return await _commitFromTemp(check, metadata, displayName, previousPhase);
    } on FileSystemException catch (error) {
      await _deleteQuietly(_tempFile);
      _phase = previousPhase;
      _failureMessage =
          '复制模型文件失败：${error.osError?.message ?? error.message}';
      _notify();
      return ModelImportResult(
        ModelImportOutcome.failed,
        message: _failureMessage,
      );
    } finally {
      _importing = false;
    }
  }

  /// 把已经落在 [tempFileName] 位置的文件正式接收为当前模型。
  ///
  /// 原生选择器是**直接把文件流式写进这个临时路径**的（模型动辄 1 GB+，
  /// 先写缓存再拷一遍等于白写两倍数据）。所以这里不再复制，只做
  /// "校验 → 原子改名 → 写记录"。
  ///
  /// 前提：调用方已经确认 [tempFileName] 存在。校验仍然照做——
  /// 原生层只验了前 4 个字节，不足以排除复制中途被截断。
  Future<ModelImportResult> adoptPrepared({
    required String displayName,
    required int? availableBytes,
  }) async {
    if (_importing) {
      return const ModelImportResult(
        ModelImportOutcome.busy,
        message: '已有模型正在导入，请先等它结束或取消',
      );
    }
    _importing = true;
    // 与 [importModel] 对齐：上一次取消留下的标志不能带进这次导入，
    // 否则这次一进来就被当成"用户已取消"。
    _cancelRequested = false;
    final LocalModelPhase previousPhase = _record == null
        ? LocalModelPhase.none
        : LocalModelPhase.imported;
    try {
      await ensureDirectory();
      if (!await _tempFile.exists()) {
        _phase = previousPhase;
        _failureMessage = '没有收到选中的文件';
        _notify();
        return const ModelImportResult(
          ModelImportOutcome.failed,
          message: '没有收到选中的文件',
        );
      }

      _phase = LocalModelPhase.importing;
      _progress = 0;
      _failureMessage = null;
      _notify();

      final ModelImportCheck check = await validator.check(
        file: _tempFile,
        availableBytes: availableBytes,
      );
      if (!check.acceptable) {
        await _deleteQuietly(_tempFile);
        _phase = previousPhase;
        _failureMessage = check.rejectMessage;
        _notify();
        return ModelImportResult(
          ModelImportOutcome.rejected,
          message: check.rejectMessage,
          check: check,
        );
      }

      // 「取消导入」在流式写入路径上唯一来得及生效的位置就在这里：
      // 原生层已经把文件写完、校验刚做完，还没碰旧模型。此时撤掉临时文件，
      // 状态退回导入前的样子——旧模型一个字节都没动。
      //
      // 注意这里**不能**覆盖旧模型：用户点的是取消，不是"换一个"。
      if (_cancelRequested) {
        await _deleteQuietly(_tempFile);
        _phase = previousPhase;
        _progress = previousPhase == LocalModelPhase.none ? 0 : 1;
        _failureMessage = null;
        _notify();
        return const ModelImportResult(
          ModelImportOutcome.cancelled,
          message: '已取消导入',
        );
      }

      return await _commitFromTemp(check, check.metadata!, displayName, previousPhase);
    } on FileSystemException catch (error) {
      await _deleteQuietly(_tempFile);
      _phase = previousPhase;
      _failureMessage = '保存模型文件失败：${error.osError?.message ?? error.message}';
      _notify();
      return ModelImportResult(
        ModelImportOutcome.failed,
        message: _failureMessage,
      );
    } finally {
      _importing = false;
    }
  }

  /// 原子替换 + 落记录。两条导入路径共用。
  ///
  /// 顺序是「旧模型改名成备份 → 新模型就位 → 写记录 → 删备份」。中间任何一步
  /// 失败都能退回去；只有记录也写成功，才算这次导入真的成立。
  Future<ModelImportResult> _commitFromTemp(
    ModelImportCheck check,
    GgufMetadata metadata,
    String displayName,
    LocalModelPhase previousPhase,
  ) async {
    final ReplaceOutcome replaced = await replaceStrategy.replace(
      temp: _tempFile,
      target: modelFile,
      backup: _backupFile,
      // 记录写完才算成功，所以备份先留着。
      keepBackup: true,
    );
    if (!replaced.success) {
      await _deleteQuietly(_tempFile);
      _phase = previousPhase;
      _failureMessage = replaced.restored
          ? '替换模型失败，原来的模型已恢复：${replaced.error}'
          : '替换模型失败，且原来的模型没能恢复，请重新导入：${replaced.error}';
      _notify();
      return ModelImportResult(
        ModelImportOutcome.failed,
        message: _failureMessage,
      );
    }

    final LocalModelRecord record = LocalModelRecord(
      fileName: modelFileName,
      displayName: displayName,
      bytes: check.fileBytes > 0
          ? check.fileBytes
          : await modelFile.length(),
      importedAt: DateTime.now(),
      architecture: metadata.architecture,
      modelName: metadata.name,
      contextLength: metadata.contextLength,
    );
    try {
      await _writeRecord(record);
    } catch (error) {
      // 新模型已经躺在原位，但"哪个模型、多大、什么架构"没记下来。
      // 这种情况不能算导入成功：下次启动会把 1 GB 的文件当成不存在。
      // 能恢复就恢复，恢复不了就如实说清楚。
      final bool restored =
          await replaceStrategy.restoreBackup(_backupFile, modelFile);
      _phase = previousPhase;
      _failureMessage = restored
          ? '模型记录写入失败，已退回原来的模型：$error'
          : '模型记录写入失败，且原模型未能恢复，请重新导入：$error';
      _notify();
      return ModelImportResult(ModelImportOutcome.failed, message: _failureMessage);
    }
    await replaceStrategy.discardBackup(_backupFile);

    _record = record;
    _phase = LocalModelPhase.imported;
    _progress = 1;
    _failureMessage = null;
    _notify();
    return ModelImportResult(ModelImportOutcome.imported, check: check);
  }

  /// 给原生选择器用的落地目标路径。
  ///
  /// 原生侧把文件直接流式写到这里，随后由 [adoptPrepared] 校验并改名。
  Future<String> preparedTempPath() async {
    final Directory dir = await ensureDirectory();
    return '${dir.path}${Platform.pathSeparator}$tempFileName';
  }

  /// 开始一次新的选择之前，先清掉上一次留下的残片。
  ///
  /// 不清的话会出现这种情况：上次导入失败留下一个完整的 model.importing.part，
  /// 这次用户点了选择又取消了，接着就把它当成"刚选的文件"接进来——
  /// 用户从没选过它，却莫名其妙多出一个模型。
  Future<void> clearPreparedTemp() async {
    await ensureDirectory();
    await _deleteQuietly(_tempFile);
  }

  /// 复制并上报进度。返回 false 表示被取消。
  Future<bool> _copyWithProgress(File source, int totalBytes) async {
    final RandomAccessFile reader = await source.open();
    final RandomAccessFile writer =
        await _tempFile.open(mode: FileMode.write);
    int copied = 0;
    try {
      while (true) {
        if (_cancelRequested) {
          return false;
        }
        final List<int> chunk = await reader.read(chunkBytes);
        if (chunk.isEmpty) {
          break;
        }
        await writer.writeFrom(chunk);
        copied += chunk.length;
        _progress = totalBytes <= 0 ? 0 : copied / totalBytes;
        _notify();
      }
      await writer.flush();
      return !_cancelRequested;
    } finally {
      await reader.close();
      await writer.close();
    }
  }

  /// 用户点「取消导入」。实际中断发生在下一个块边界——1 MiB 内，
  /// 界面上基本是即时的。
  void cancelImport() {
    if (_importing) {
      _cancelRequested = true;
    }
  }

  /// 删除已导入的模型。
  Future<void> deleteModel() async {
    await ensureDirectory();
    await _deleteQuietly(_tempFile);
    await _deleteQuietly(modelFile);
    await _deleteQuietly(_backupFile);
    await _deleteQuietly(_recordFile);
    _record = null;
    _phase = LocalModelPhase.none;
    _progress = 0;
    _failureMessage = null;
    _notify();
  }

  /// 由推理层驱动状态：开始加载。
  void markLoading() {
    if (_record == null) {
      return;
    }
    _phase = LocalModelPhase.loading;
    _failureMessage = null;
    _notify();
  }

  /// 引擎加载成功。**只有原生层确认可以推理时才允许调用。**
  Future<void> markReady() async {
    if (_record == null) {
      return;
    }
    // 记下"用户希望它留在内存里"。这一步写盘不是状态展示：进程被杀后
    // 它是助手页恢复模型的唯一依据，丢了就会静默退回演示模式。
    _record = _record!.copyWith(wantsLoaded: true);
    _phase = LocalModelPhase.ready;
    _failureMessage = null;
    _notify();
    await _persistIntent();
  }

  /// 加载或推理失败。
  void markFailed(String message) {
    _phase = LocalModelPhase.failed;
    _failureMessage = message;
    _notify();
  }

  /// 引擎被卸载（换模型、退出页面），文件仍在。
  Future<void> markUnloaded() async {
    if (_record == null) {
      _phase = LocalModelPhase.none;
    } else {
      // 用户明确卸载过：下次打开助手**不要**自动装回来。
      _record = _record!.copyWith(wantsLoaded: false);
      _phase = LocalModelPhase.imported;
    }
    _progress = 1;
    _notify();
    await _persistIntent();
  }

  Future<void> _writeRecord(LocalModelRecord record) async {
    // 先写临时文件再改名：断电/被杀时不会留下半个 JSON。
    // 临时名带时间戳：markReady/markUnloaded 的写盘是异步的，和导入
    // 自己的写盘可能挨得很近，共用一个 .tmp 会互相截断。
    final File tmp = File(
      '${_recordFile.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await tmp.writeAsString(jsonEncode(record.toJson()), flush: true);
    await _deleteQuietly(_recordFile);
    await tmp.rename(_recordFile.path);
  }

  /// 把"意图"（wantsLoaded）写回记录文件。
  ///
  /// 写失败只吞掉错误：内存里的状态仍然是对的，下一次状态变更会重写；
  /// 而"已经加载好的模型"不该因为一条小 JSON 写不进去就判成不可用。
  Future<void> _persistIntent() async {
    final LocalModelRecord? record = _record;
    if (record == null) {
      return;
    }
    try {
      await _writeRecord(record);
    } on FileSystemException {
      // 见上。
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // 删不掉不该让整个流程失败：多半是文件已被别人删掉。
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelRequested = true;
    super.dispose();
  }
}
