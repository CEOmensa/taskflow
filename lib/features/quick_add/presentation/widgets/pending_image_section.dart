/// 两个创建面板共用的「待选图片」区（V2.12 抽出）。
///
/// 职责边界与 [QuickAddSheet] 原来那一段完全一致：
/// - 面板只管「选、看、移除」，选出来的只是私有缓存里的临时明文；
/// - 加密入库由调用方在安排拿到稳定 ID 之后做；
/// - 取消 / 移除 / dispose 时清临时明文，已移交所有权的不再碰。
///
/// 抽成独立组件是为了让「消息转清单」直接复用同一套选图交互、
/// 同一套错误提示和同一套清理规则，而不是复制一个长得很像的分区。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../data/attachments/attachment_picker.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_feedback.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../picked_image_persistence.dart';

class PendingImageSection extends StatefulWidget {
  const PendingImageSection({
    super.key,
    this.picker,
    this.discardTemp,
    this.keyPrefix = 'quick-add-image',
    this.onChanged,
  });

  final AttachmentPicker? picker;

  /// 删临时明文的实现；生产环境走 [deletePickedTempFile]。
  final DiscardTempFile? discardTemp;

  /// 缩略图与移除按钮的 key 前缀；两个面板各自传，测试不会撞车。
  final String keyPrefix;

  /// 图片数量或选图状态变化时通知父级刷新（例如更新提交按钮可用态）。
  final VoidCallback? onChanged;

  @override
  State<PendingImageSection> createState() => PendingImageSectionState();
}

class PendingImageSectionState extends State<PendingImageSection> {
  final List<PickedImage> _images = <PickedImage>[];
  bool _picking = false;
  bool _handedOff = false;

  AttachmentPicker get _picker => widget.picker ?? PlatformAttachmentPicker();

  DiscardTempFile get _discardTemp =>
      widget.discardTemp ?? deletePickedTempFile;

  /// 当前待选图片（只读副本）。
  List<PickedImage> get images => List<PickedImage>.unmodifiable(_images);

  bool get picking => _picking;

  /// 提交成功后告诉组件：临时文件已由调用方负责，dispose 不再清理。
  void handOff() {
    _handedOff = true;
  }

  /// 部分失败后只保留这些序号对应的图片（它们仍是可重试的临时明文）。
  ///
  /// 已成功入库的图临时文件已被删掉，不该再出现在待选列表里。
  void keepOnly(Iterable<int> indexes, {bool discardDropped = true}) {
    final Set<int> keep = indexes.toSet();
    final List<PickedImage> dropped = <PickedImage>[];
    for (int i = _images.length - 1; i >= 0; i--) {
      if (!keep.contains(i)) {
        dropped.add(_images.removeAt(i));
      }
    }
    if (dropped.isNotEmpty) {
      _notify();
      if (discardDropped) {
        for (final PickedImage image in dropped) {
          unawaited(_discardTemp(image.path));
        }
      }
    }
  }

  @override
  void dispose() {
    if (!_handedOff) {
      for (final PickedImage image in _images) {
        unawaited(_discardTemp(image.path));
      }
    }
    super.dispose();
  }

  void _notify() => widget.onChanged?.call();

  Future<void> pick() async {
    if (_picking) {
      return;
    }
    setState(() => _picking = true);
    _notify();
    try {
      final PickedImage? picked = await _picker.pickImage();
      // 用户在系统界面按返回：不是失败，不弹提示、不改任何状态。
      if (picked == null) {
        return;
      }
      if (!mounted) {
        // 面板已经关掉：这张图没人要了，立刻删临时明文。
        await _discardTemp(picked.path);
        return;
      }
      setState(() => _images.add(picked));
      _notify();
    } on AttachmentPickerException catch (error) {
      if (mounted) {
        AppFeedback.message(context, error.message);
      }
    } catch (_) {
      // 兜底不透底层异常原文（可能带路径）。
      if (mounted) {
        AppFeedback.message(context, '没能添加这张图片，请重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _picking = false);
        _notify();
      }
    }
  }

  void removeAt(int index) {
    final PickedImage removed = _images.removeAt(index);
    setState(() {});
    _notify();
    unawaited(_discardTemp(removed.path));
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_images.isEmpty)
          OutlinedButton.icon(
            key: Key('${widget.keyPrefix}-add'),
            onPressed: _picking ? null : pick,
            icon: _picking
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(_picking ? '正在读取…' : '添加图片'),
          )
        else
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              for (int i = 0; i < _images.length; i++)
                _thumb(context, palette, i),
              _addTile(context, palette),
            ],
          ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _images.isEmpty
              ? '可以附上板书、作业截图。图片加密保存在本机，单张不超过 20 MB。'
              : '已选 ${_images.length} 张，保存后才加密入库；点右上角 × 可以移除。',
          style: AppTypography.caption(context),
        ),
      ],
    );
  }

  Widget _thumb(BuildContext context, AppPalette palette, int index) {
    final PickedImage image = _images[index];
    return SizedBox(
      key: Key('${widget.keyPrefix}-$index'),
      width: 72,
      height: 72,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: ColoredBox(
                color: palette.surfaceMuted,
                child: Image.file(
                  File(image.path),
                  fit: BoxFit.cover,
                  // 测试环境里路径可能是假的：画个占位，不要抛异常把面板打崩。
                  errorBuilder:
                      (BuildContext context, Object error, StackTrace? stack) =>
                          Icon(
                    Icons.image_outlined,
                    color: palette.textSecondary,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            child: Semantics(
              button: true,
              label: '移除第 ${index + 1} 张图片',
              child: InkWell(
                key: Key('${widget.keyPrefix}-remove-$index'),
                onTap: () => removeAt(index),
                customBorder: const CircleBorder(),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: palette.background.withValues(alpha: 0.86),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addTile(BuildContext context, AppPalette palette) {
    return SizedBox(
      width: 72,
      height: 72,
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          key: Key('${widget.keyPrefix}-add-tile'),
          onTap: _picking ? null : pick,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (_picking)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 20,
                  color: palette.textSecondary,
                ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _picking ? '正在读取' : '再加一张',
                textAlign: TextAlign.center,
                style: AppTypography.caption(context).copyWith(fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
