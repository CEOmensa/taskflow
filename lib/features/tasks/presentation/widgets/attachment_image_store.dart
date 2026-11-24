/// 附件的解密与缩略图缓存（项目二，P4b）。
///
/// ## 为什么要专门一层
///
/// 附件是**加密**存储的：每次显示都要走一遍"读密文 → AES-GCM 解密 →
/// 校验哈希 → 解码图片"。这一步的耗时**因设备和内容而异**（本机模拟器的
/// 19 MB 图实测解密要 7–10 秒，见 `docs/v2.9.4_p4b_image_attachments.md`；
/// 没有物理真机数据，不做"几十毫秒"这类推断），而列表里一屏可能有十几张
/// 缩略图。直接 `ListView` 里逐张解密会有两个问题：
///
/// 1. **并发解密**：十几张同时解密，内存峰值 = 十几份明文（可能上 GB）；
/// 2. **重复解密**：滚动来回一次就重新解一遍，白烧 CPU。
///
/// 这一层就是解决这两件事：并发度限死（[maxConcurrent]），解密结果缓存
/// **缩略图**（不是原图字节），并给出明确的上限。
///
/// ## 缓存的是缩略图，不是原图
///
/// `readBytes` 拿到的是**完整明文**。如果把它缓存下来，20 MB × 12 张就是
/// 240 MB —— 必被系统杀。所以这里把明文解码成 240px 宽的 PNG 再缓存，
/// 一张缩略图通常几十 KB，整个缓存上限 [maxThumbnailEntries] × 几十 KB。
///
/// 原图字节只在"打开大图"时按需读，且**缓存上限 1 张**（见 [fullBytes]）。
///
/// ## 失败要有区别
///
/// 解密失败分三种，界面上的说法完全不同：
/// - 密钥不可用 → 影响**所有**历史附件，要提示"密钥丢失"，不能让用户以为只是这张坏了；
/// - 认证标签失败 / 结构性损坏 → 只有这一张，提示"这张图片损坏"；
/// - 文件不在了 → 提示"文件已被清理"。
///
/// 这里把 [AttachmentException] 原样往上抛，由界面按 `failure` 分流，
/// 不在这里吞成一句笼统的"加载失败"。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../../data/attachments/attachment_service.dart';
import '../../../../data/models/persistence_models.dart';

/// 缩略图目标宽度（逻辑像素）。2 倍屏上约 480px，够清楚又不至于占内存。
const int kThumbnailTargetWidth = 240;

/// 同一时刻最多解几张。
///
/// 2 是一个折中：1 会让多图页面明显"排队"；3 以上在低端机上内存峰值不划算。
const int kMaxConcurrentDecrypt = 2;

/// 缩略图缓存条目上限。一张几十 KB，40 张约 1–3 MB。
const int kMaxThumbnailEntries = 40;

/// 把明文图片字节缩成小 PNG。默认实现走 `dart:ui` 解码。
///
/// 抽成 typedef 只有一个原因：`flutter test` 里没有真实的图片解码环境
/// （`instantiateImageCodec` 要么不解码、要么必须 `runAsync`），而这一层
/// 真正要测的是"并发闸门 / 缓存淘汰 / 失败传播"，不是解码器本身。
/// 测试注入一个恒等实现即可。
typedef ThumbnailEncoder = Future<Uint8List> Function(Uint8List plain);

/// 解密 + 缩略图缓存。
class AttachmentImageStore {
  AttachmentImageStore({
    required AttachmentGateway gateway,
    this.maxConcurrent = kMaxConcurrentDecrypt,
    ThumbnailEncoder? encoder,
  }) : _gateway = gateway,
       _encode = encoder ?? _downscaleToPng;

  final AttachmentGateway _gateway;
  final int maxConcurrent;
  final ThumbnailEncoder _encode;

  /// 已完成的小图（PNG 字节），按插入顺序淘汰。
  final LinkedHashMap<String, Uint8List> _thumbnails =
      LinkedHashMap<String, Uint8List>();

  /// 正在解密中的任务，同一个 id 不重复解。
  final Map<String, Future<Uint8List>> _inFlight =
      <String, Future<Uint8List>>{};

  /// 大图缓存：只留最近一张。
  String? _fullId;
  Uint8List? _fullBytes;

  int _running = 0;
  final List<Completer<void>> _waiting = <Completer<void>>[];

  /// 已经缓存的缩略图数量（测试用）。
  @visibleForTesting
  int get cachedThumbnails => _thumbnails.length;

  /// 读取缩略图。命中缓存直接返回；否则解密、缩到 [kThumbnailTargetWidth]。
  ///
  /// 抛 [AttachmentException] 表示这张图读不出来，由界面按失败类型分流。
  Future<Uint8List> thumbnailOf(AttachmentRecord record) {
    final String key = record.id;
    final Uint8List? cached = _thumbnails.remove(key);
    if (cached != null) {
      // 命中即刷新顺序（LRU）。不是必需的精致，但很便宜。
      _thumbnails[key] = cached;
      return Future<Uint8List>.value(cached);
    }
    final Future<Uint8List>? running = _inFlight[key];
    if (running != null) {
      return running;
    }
    final Future<Uint8List> task = _withSlot(() async {
      final Stopwatch watch = Stopwatch()..start();
      final Uint8List plain = await _gateway.readBytes(record);
      final int readMs = watch.elapsedMilliseconds;
      final Uint8List small = await _encode(plain);
      // 只记字节数与耗时，不记 id / 文件名。正式包也要能看，所以不限 debug。
      debugPrint(
        'AttachmentPerf thumb plain=${plain.length}B '
        'decrypt=${readMs}ms encode=${watch.elapsedMilliseconds - readMs}ms',
      );
      _putThumbnail(key, small);
      return small;
    });
    _inFlight[key] = task;
    return task.whenComplete(() => _inFlight.remove(key));
  }

  /// 读取原图字节（大图查看用）。只缓存最近一张。
  Future<Uint8List> fullBytes(AttachmentRecord record) async {
    if (_fullId == record.id && _fullBytes != null) {
      return _fullBytes!;
    }
    final Uint8List bytes = await _withSlot(() => _gateway.readBytes(record));
    _fullId = record.id;
    _fullBytes = bytes;
    return bytes;
  }

  /// 删除某张图的缓存。删除成功后必须调用，否则会显示一张已经删掉的图。
  void forget(String attachmentId) {
    _thumbnails.remove(attachmentId);
    if (_fullId == attachmentId) {
      _fullId = null;
      _fullBytes = null;
    }
  }

  void clear() {
    _thumbnails.clear();
    _inFlight.clear();
    _fullId = null;
    _fullBytes = null;
  }

  void _putThumbnail(String key, Uint8List bytes) {
    _thumbnails.remove(key);
    _thumbnails[key] = bytes;
    while (_thumbnails.length > kMaxThumbnailEntries) {
      _thumbnails.remove(_thumbnails.keys.first);
    }
  }

  /// 并发闸门。
  ///
  /// 用"排队 + 计数"而不是 `Future.wait` 分批：界面是边滚边请求的，
  /// 分批会把后来的请求卡到整批结束。
  Future<T> _withSlot<T>(Future<T> Function() action) async {
    if (_running >= maxConcurrent) {
      final Completer<void> waiter = Completer<void>();
      _waiting.add(waiter);
      await waiter.future;
    }
    _running++;
    try {
      return await action();
    } finally {
      _running--;
      if (_waiting.isNotEmpty) {
        _waiting.removeAt(0).complete();
      }
    }
  }

  /// 把任意尺寸的图片字节缩成固定宽度的小 PNG。
  ///
  /// 为什么转 PNG 而不是直接 `Image.memory(cacheWidth:)`：`cacheWidth` 只
  /// 影响**解码**，原始字节仍然要留在 widget 树里。转成小 PNG 之后，
  /// 原始那几 MB 就可以立刻被回收。
  static Future<Uint8List> _downscaleToPng(Uint8List bytes) async {
    final ui.Codec codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: kThumbnailTargetWidth,
    );
    try {
      final ui.FrameInfo frame = await codec.getNextFrame();
      final ui.Image image = frame.image;
      try {
        final ByteData? data = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data == null) {
          throw StateError('thumbnail encode failed');
        }
        return data.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}
