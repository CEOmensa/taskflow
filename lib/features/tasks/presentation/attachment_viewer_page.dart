import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../data/attachments/attachment_service.dart';
import '../../../data/models/persistence_models.dart';
import '../../../data/security/attachment_cipher.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import 'widgets/attachment_image_store.dart';

/// 大图查看页的返回结果。
///
/// 删除最后一张时会**立刻退回详情页**，所以"删掉了 / 有文件待清理"这两句话
/// 必须带回上一页去说——在正在被 pop 的页面上弹提示条，提示条会跟着页面
/// 一起消失（这一版踩过：删完最后一张，用户什么都没看到）。
class AttachmentViewerResult {
  const AttachmentViewerResult({required this.changed, this.message});

  final bool changed;

  /// 需要由上一页显示的提示（目前已用于"最后一张删除后"的结果说明）。
  final String? message;
}

/// 大图查看（项目二，P4b）。
///
/// ## 为什么单独一页而不是弹窗
///
/// 图片要能缩放、要能左右翻、要在小屏上占满屏。做成 `Dialog` 会同时受
/// 父页面的安全区、键盘、圆角影响，还会在旋转/分屏时错位。
///
/// ## 一次只解一张原图
///
/// [PageView] 只构建当前页（`allowImplicitScrolling` 保持默认 false），
/// 每页进来才向 [AttachmentImageStore.fullBytes] 要原图，而 store 只缓存
/// **最近一张**。翻到第 5 张时第 1 张的字节已经释放——这是刻意的：
/// 一屏外解几份 20 MB 明文，低端机直接 OOM。
///
/// ## 删除的三种结果都要说清楚
///
/// | 结果 | 提示 |
/// |---|---|
/// | 记录和文件都删了 | 「已删除这张图片」 |
/// | 记录删了、文件删不掉 | 「已删除，但有 1 个文件暂时删不掉，已记为待清理」+ **不承诺一小时** |
/// | 没删掉（写库失败） | 「没有删除成功」+ 图还在 |
///
/// 返回值：`true` 表示有过改动（详情页据此重新拉列表）。
class AttachmentViewerPage extends StatefulWidget {
  const AttachmentViewerPage({
    super.key,
    required this.records,
    required this.initialIndex,
    required this.gateway,
    required this.imageStore,
  });

  final List<AttachmentRecord> records;
  final int initialIndex;
  final AttachmentGateway gateway;
  final AttachmentImageStore imageStore;

  @override
  State<AttachmentViewerPage> createState() => _AttachmentViewerPageState();
}

class _AttachmentViewerPageState extends State<AttachmentViewerPage> {
  late PageController _controller;
  late List<AttachmentRecord> _records;
  late int _index;
  bool _changed = false;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _records = List<AttachmentRecord>.of(widget.records);
    _index = widget.initialIndex.clamp(
      0,
      _records.isEmpty ? 0 : _records.length - 1,
    );
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  AttachmentRecord? get _current =>
      _index >= 0 && _index < _records.length ? _records[_index] : null;

  Future<void> _confirmDelete() async {
    final AttachmentRecord? record = _current;
    if (record == null || _deleting) {
      return;
    }
    final bool? confirmed = await AppFeedback.confirmDelete(
      context,
      title: '这张图片',
      message:
          '「${record.fileName}」会从这条安排里移除，之后无法恢复。'
          '（删除安排本身仍然可以撤销；撤销时这张图如果还在，会一起回来。）',
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _deleting = true);
    try {
      final AttachmentCleanupReport report = await widget.gateway.delete(
        record,
      );
      widget.imageStore.forget(record.id);
      if (!mounted) {
        return;
      }
      _changed = true;
      setState(() {
        _records = List<AttachmentRecord>.of(_records)..removeAt(_index);
        if (_index >= _records.length) {
          _index = _records.isEmpty ? 0 : _records.length - 1;
        }
      });
      // 删掉当前这张后 PageView 的页数变了，位置跟着修正。
      if (_records.isEmpty) {
        // 最后一张：退回详情页，把结果说明带回去（在这里弹会跟着页面消失）。
        //
        // 必须等这一帧结束再 pop：确认弹窗刚刚关掉，Navigator 还在处理它的
        // 退场，同一帧里再 pop 会触发 `!_debugLocked` 断言（真机上是黑屏）。
        final String message = _deleteMessage(report);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          Navigator.of(context)
              .pop(AttachmentViewerResult(changed: true, message: message));
        });
        return;
      }
      _controller.jumpToPage(_index);
      _showMessage(_deleteMessage(report));
    } on AttachmentException catch (error) {
      if (mounted) {
        _showMessage(error.userMessage);
      }
    } catch (_) {
      if (mounted) {
        _showMessage(AppStrings.writeFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _deleting = false);
      }
    }
  }

  /// 删除结果的措辞。
  ///
  /// **不能写"一小时内一定清掉"**，也不能写"下次启动就会清"。
  /// 真实机制是：记录先被删掉，文件变成没人引用的孤儿，由启动时的
  /// `purgeOrphans` 扫目录回收；而它只删 **mtime 超过 1 小时**的文件。
  /// 也就是说残留要消失，得同时满足三件事——用户之后再启动过应用、
  /// 那时文件已过保护期、那次删除又成功。任何一条不成立就继续留着。
  String _deleteMessage(AttachmentCleanupReport report) {
    if (report.complete) {
      return '已删除这张图片';
    }
    return '已删除这张图片。有 ${report.pendingFiles.length} 个文件暂时删不掉，'
        '已记为待清理：要等你下次启动应用、由清理流程回收，且这些文件得先超过'
        '1 小时保护期才会被扫到。在那之前、或之后一直不再打开应用，'
        '它们会继续留在这台设备上——这里不做时间保证。';
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 5),
          persist: false,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: '关闭',
          onPressed: () =>
              Navigator.of(context)
                  .pop(AttachmentViewerResult(changed: _changed)),
        ),
        title: Text(
          _records.isEmpty ? '图片' : '${_index + 1} / ${_records.length}',
          style: AppTypography.cardTitle(context)
              .copyWith(color: Colors.white, fontSize: 16),
        ),
        actions: <Widget>[
          if (_deleting)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppSpacing.l),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: '删除这张图片',
              onPressed: _records.isEmpty ? null : _confirmDelete,
            ),
        ],
      ),
      body: _records.isEmpty
          ? Center(
              child: Text(
                '这张图片已经不在了',
                style: AppTypography.body(context)
                    .copyWith(color: palette.textSecondary),
              ),
            )
          : PageView.builder(
              controller: _controller,
              itemCount: _records.length,
              onPageChanged: (int index) => setState(() => _index = index),
              itemBuilder: (BuildContext context, int index) {
                return _FullImage(
                  key: ValueKey<String>(_records[index].id),
                  record: _records[index],
                  store: widget.imageStore,
                );
              },
            ),
    );
  }
}

/// 一页大图：解密 → 显示 → 可缩放。
class _FullImage extends StatefulWidget {
  const _FullImage({super.key, required this.record, required this.store});

  final AttachmentRecord record;
  final AttachmentImageStore store;

  @override
  State<_FullImage> createState() => _FullImageState();
}

class _FullImageState extends State<_FullImage> {
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.store.fullBytes(widget.record);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (BuildContext context, AsyncSnapshot<Uint8List> snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                CircularProgressIndicator(color: Colors.white),
                SizedBox(height: AppSpacing.m),
                Text('正在解密…', style: TextStyle(color: Colors.white70)),
              ],
            ),
          );
        }
        if (snapshot.hasError || !snapshot.hasData) {
          final Object? error = snapshot.error;
          final AttachmentException? attachmentError =
              error is AttachmentException ? error : null;
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white70,
                    size: 32,
                  ),
                  const SizedBox(height: AppSpacing.m),
                  Text(
                    attachmentError?.userMessage ?? '这张图片读不出来',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          );
        }
        return Center(
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: Image.memory(
              snapshot.data!,
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
        );
      },
    );
  }
}
