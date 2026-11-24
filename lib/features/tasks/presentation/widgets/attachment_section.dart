import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../data/attachments/attachment_picker.dart';
import '../../../../data/attachments/attachment_service.dart';
import '../../../../data/models/persistence_models.dart';
import '../../../../data/security/attachment_cipher.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/app_feedback.dart';
import '../../../../design_system/components/section_header.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../attachment_viewer_page.dart';
import 'attachment_image_store.dart';

/// 安排详情里的「图片附件」区域（项目二，P4b）。
///
/// ## 为什么三类共用这一块
///
/// 考试、任务、个人安排共用同一个详情页，附件也共用同一套逻辑：附件只认
/// **安排的稳定 ID**，不认类型。为某一类单独做图片区既多一份代码，也会让
/// 「从概览点进去没有图片、从清单点进去有」这种分裂重新出现。
///
/// ## 状态只有这几种，界面必须一一对上
///
/// | 状态 | 界面 | 为什么不能含糊 |
/// |---|---|---|
/// | 读取中 | 骨架 + 「正在读取附件」 | 空列表和"还没读出来"长得一样，不能先显示「还没有图片」 |
/// | 读取失败 | 错误块 + 重试 | 不能显示成"没有图片"，那会让用户以为图丢了 |
/// | 密钥不可用 | 明确说影响全部历史附件 | 只报"这张坏了"会让用户以为是个别文件问题 |
/// | 空 | 「还没有图片」+ 添加按钮 | — |
/// | 有图 | 缩略图网格 + 添加 | — |
/// | 正在添加 | 按钮变「正在保存…」且禁点 | **保存完成前不提示成功** |
///
/// ## 取消不是失败
///
/// 用户在系统选图界面按返回，`pickImage()` 返回 `null`。这条路径不改任何
/// 状态、不弹提示——弹一句"已取消"只会打扰人。
class AttachmentSection extends StatefulWidget {
  const AttachmentSection({
    super.key,
    required this.arrangementId,
    this.gateway,
    this.picker,
    this.imageStore,
  });

  /// 安排的稳定 ID。附件就是按它关联的，三个入口传进来的必须一致。
  final String arrangementId;

  /// 测试注入用；生产环境取 [AttachmentService.maybeRuntime]。
  final AttachmentGateway? gateway;
  final AttachmentPicker? picker;

  /// 测试注入用（避免依赖真实图片解码）。
  final AttachmentImageStore? imageStore;

  @override
  State<AttachmentSection> createState() => _AttachmentSectionState();
}

class _AttachmentSectionState extends State<AttachmentSection> {
  AttachmentGateway? _gateway;
  AttachmentPicker? _picker;
  AttachmentImageStore? _store;

  List<AttachmentRecord> _records = const <AttachmentRecord>[];
  bool _loading = true;
  AttachmentException? _loadError;

  /// 正在添加：期间按钮禁点，且**不**提示成功。
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? AttachmentService.maybeRuntime;
    _picker = widget.picker;
    final AttachmentGateway? gateway = _gateway;
    if (gateway != null) {
      _store = widget.imageStore ?? AttachmentImageStore(gateway: gateway);
    }
    _reload();
  }

  Future<void> _reload() async {
    final AttachmentGateway? service = _gateway;
    if (service == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = const AttachmentException(
            AttachmentFailure.database,
            '附件功能当前不可用，请重启应用后重试。',
          );
        });
      }
      return;
    }
    try {
      final List<AttachmentRecord> records = await service.listFor(
        widget.arrangementId,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _records = records;
        _loading = false;
        _loadError = null;
      });
    } on AttachmentException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  Future<void> _add() async {
    if (_adding) {
      return;
    }
    final AttachmentGateway? service = _gateway;
    final AttachmentPicker picker = _picker ?? PlatformAttachmentPicker();
    if (service == null) {
      AppFeedback.message(context, '附件功能当前不可用，请重启应用后重试。');
      return;
    }

    setState(() => _adding = true);
    String? tempPath;
    final Stopwatch watch = Stopwatch()..start();
    int lastMark = 0;
    void mark(String stage) {
      final int now = watch.elapsedMilliseconds;
      // 只记耗时，不记路径/文件名：这两样都可能带用户信息。
      // 不按 kDebugMode 关闭：正式包同样需要能判断"卡在哪一步"。
      debugPrint('AttachmentPerf $stage=${now - lastMark}ms');
      lastMark = now;
    }

    try {
      final PickedImage? picked = await picker.pickImage();
      mark('pick');
      if (picked == null) {
        // 用户取消：不改任何东西，也不提示。
        return;
      }
      tempPath = picked.path;
      await service.importImage(
        sourcePath: picked.path,
        fileName: picked.fileName,
        mimeType: picked.mimeType,
        arrangementId: widget.arrangementId,
      );
      mark('import');
      await _reload();
      mark('reload');
      if (!mounted) {
        return;
      }
      // 到这一步才是"真的存好了"，之前的任何时刻都不能提示成功。
      AppFeedback.message(context, '已添加 1 张图片');
    } on AttachmentPickerException catch (error) {
      if (mounted) {
        AppFeedback.message(context, error.message);
      }
    } on AttachmentException catch (error) {
      if (mounted) {
        AppFeedback.message(context, error.userMessage);
      }
    } catch (_) {
      // 兜底：不把底层异常原文（可能带路径）透给用户。
      if (mounted) {
        AppFeedback.message(context, AppStrings.writeFailed);
      }
    } finally {
      // 不管成功失败，临时明文都要删。删不掉也没关系：下次启动扫缓存兜底。
      if (tempPath != null) {
        await deletePickedTempFile(tempPath);
      }
      if (mounted) {
        setState(() => _adding = false);
      }
    }
  }

  Future<void> _openViewer(int index) async {
    final AttachmentGateway? service = _gateway;
    final AttachmentImageStore? store = _store;
    if (service == null || store == null || _records.isEmpty) {
      return;
    }
    final AttachmentViewerResult? result = await Navigator.of(context)
        .push<AttachmentViewerResult>(
          MaterialPageRoute<AttachmentViewerResult>(
            builder: (BuildContext context) => AttachmentViewerPage(
              records: List<AttachmentRecord>.of(_records),
              initialIndex: index,
              gateway: service,
              imageStore: store,
            ),
          ),
        );
    if (!mounted) {
      return;
    }
    // 系统返回键回来时 result 是 null，拿不到"有没有改过"，所以**无条件重读**：
    // 一次 listFor 只是一条索引查询，比显示一张已经删掉的图便宜得多。
    await _reload();
    final String? message = result?.message;
    if (message != null && mounted) {
      AppFeedback.message(context, message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SectionHeader(
          title: '图片附件',
          subtitle: _subtitle(),
          actionLabel: _canAdd && !_adding ? '添加' : null,
          onAction: _canAdd && !_adding ? _add : null,
        ),
        const SizedBox(height: AppSpacing.m),
        AppCard(child: _body(context, palette)),
      ],
    );
  }

  String _subtitle() {
    if (_loading) {
      return '正在读取附件';
    }
    if (_records.isEmpty) {
      return '可以为这条安排添加照片，图片加密保存在本机';
    }
    final int count = _records.length;
    return '共 $count 张，已加密保存在本机；点缩略图看大图';
  }

  bool get _canAdd => _gateway != null && _loadError == null;

  Widget _body(BuildContext context, AppPalette palette) {
    if (_loading) {
      return Row(
        children: <Widget>[
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.m),
          Text('正在读取附件…', style: AppTypography.caption(context)),
        ],
      );
    }
    if (_loadError != null) {
      return _errorBlock(context, palette, _loadError!);
    }
    if (_records.isEmpty) {
      return _emptyBlock(context, palette);
    }
    return _grid(context, palette);
  }

  Widget _errorBlock(
    BuildContext context,
    AppPalette palette,
    AttachmentException error,
  ) {
    // 密钥层面的问题影响的是**全部**历史附件，措辞必须比"这张坏了"重。
    final bool keyProblem = error.isKeyProblem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              keyProblem ? Icons.key_off_rounded : Icons.error_outline_rounded,
              size: 18,
              color: palette.danger,
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: Text(
                error.userMessage,
                style: AppTypography.body(context),
              ),
            ),
          ],
        ),
        if (keyProblem) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          Text(
            '这属于密钥问题，影响的是这台设备上的全部历史图片，不是单独某一张。',
            style: AppTypography.caption(context)
                .copyWith(color: palette.textSecondary),
          ),
        ],
        const SizedBox(height: AppSpacing.m),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              setState(() {
                _loading = true;
                _loadError = null;
              });
              _reload();
            },
            child: const Text('重试'),
          ),
        ),
      ],
    );
  }

  Widget _emptyBlock(BuildContext context, AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('还没有图片', style: AppTypography.body(context)),
        const SizedBox(height: AppSpacing.s),
        Text(
          '可以给这条安排补充照片，比如板书、作业截图。添加后会被加密保存。',
          style: AppTypography.caption(context)
              .copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: AppSpacing.m),
        _addButton(context),
      ],
    );
  }

  Widget _grid(BuildContext context, AppPalette palette) {
    // 小屏三列、宽屏最多五列；瓦片本身尺寸固定，避免大字体时被压扁。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final int columns = (width / 96).floor().clamp(3, 5);
        final List<Widget> tiles = <Widget>[
          for (int i = 0; i < _records.length; i++) _tile(context, palette, i),
          _addTile(context, palette),
        ];
        return Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            for (final Widget tile in tiles)
              SizedBox(
                width: (width - AppSpacing.s * (columns - 1)) / columns,
                child: tile,
              ),
          ],
        );
      },
    );
  }

  Widget _tile(BuildContext context, AppPalette palette, int index) {
    final AttachmentRecord record = _records[index];
    return AspectRatio(
      aspectRatio: 1,
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openViewer(index),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              AttachmentThumbnail(
                record: record,
                store: _store!,
                onError: (AttachmentException error) => _showImageError(error),
              ),
              // 序号：图片多时能对上"刚才是第几张"。
              Positioned(
                right: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.background.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    child: Text(
                      '${index + 1}',
                      style: AppTypography.caption(context)
                          .copyWith(fontSize: 11, color: palette.textSecondary),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _addTile(BuildContext context, AppPalette palette) {
    return AspectRatio(
      aspectRatio: 1,
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: _adding ? null : _add,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (_adding)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.add_photo_alternate_outlined,
                  color: palette.textSecondary,
                  size: 24,
                ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _adding ? '正在保存…' : '添加图片',
                textAlign: TextAlign.center,
                style: AppTypography.caption(context)
                    .copyWith(color: palette.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _addButton(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: _adding ? null : _add,
      icon: _adding
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.add_photo_alternate_outlined, size: 18),
      label: Text(_adding ? '正在保存…' : '添加图片'),
    );
  }

  void _showImageError(AttachmentException error) {
    if (!mounted) {
      return;
    }
    AppFeedback.message(context, error.userMessage);
  }
}

/// 单张缩略图：解密 → 缩小 → 显示。
///
/// 解密失败**不能**显示成占位图了事：用户会以为图还在只是没加载出来。
/// 这里画一个明确的失败块，点它能看到原因。
class AttachmentThumbnail extends StatefulWidget {
  const AttachmentThumbnail({
    super.key,
    required this.record,
    required this.store,
    this.onError,
  });

  final AttachmentRecord record;
  final AttachmentImageStore store;
  final void Function(AttachmentException error)? onError;

  @override
  State<AttachmentThumbnail> createState() => _AttachmentThumbnailState();
}

class _AttachmentThumbnailState extends State<AttachmentThumbnail> {
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.store.thumbnailOf(widget.record);
  }

  @override
  void didUpdateWidget(covariant AttachmentThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.id != widget.record.id) {
      _future = widget.store.thumbnailOf(widget.record);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (BuildContext context, AsyncSnapshot<Uint8List> snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        if (snapshot.hasError || !snapshot.hasData) {
          final Object error = snapshot.error ?? 'unknown';
          final AttachmentException? attachmentError =
              error is AttachmentException ? error : null;
          return InkWell(
            onTap: attachmentError == null
                ? null
                : () => widget.onError?.call(attachmentError),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: palette.danger,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '读不出来',
                    style: AppTypography.caption(context)
                        .copyWith(fontSize: 11, color: palette.danger),
                  ),
                ],
              ),
            ),
          );
        }
        return Image.memory(
          snapshot.data!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // 缩略图已经是 240px，这里不再二次缩放。
          errorBuilder:
              (BuildContext context, Object error, StackTrace? stack) {
                return Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: palette.danger,
                  ),
                );
              },
        );
      },
    );
  }
}
