import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../data/third_party_licenses.dart';

/// 「我的 → 设置 → 关于 → 开源许可」。
///
/// ## 为什么应用里必须有这一页
///
/// llama.cpp 是 MIT 许可，要求「许可声明与版权声明须包含在软件的所有副本
/// 或实质部分中」。我们把它的代码静态链进了 `libtaskflow_llm.so` 并打进
/// APK —— APK 就是「副本」，所以**必须在应用内可见**，只在仓库放一个
/// LICENSE 文件不够。
///
/// 这一页同时把「代码许可」和「模型权重许可」分开写：模型不随应用分发，
/// 混在一起会让人以为装了应用就带了模型。
class OpenSourceLicensesPage extends StatelessWidget {
  const OpenSourceLicensesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    return AppScaffold(
      title: '开源许可与第三方声明',
      subtitle: 'llama.cpp · 依赖 · 模型权重',
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          _engineCard(context, palette),
          const SizedBox(height: AppSpacing.m),
          _licenseTextCard(context, palette),
          const SizedBox(height: AppSpacing.m),
          _dependenciesCard(context, palette),
          const SizedBox(height: AppSpacing.m),
          _modelWeightsCard(context, palette),
          const SizedBox(height: AppSpacing.m),
          _fullListButton(context, palette),
        ],
      ),
    );
  }

  Widget _engineCard(BuildContext context, AppPalette palette) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('本地推理引擎', style: AppTypography.cardTitle(context)),
          const SizedBox(height: AppSpacing.s),
          Text(
            'llama.cpp　MIT',
            style: AppTypography.bodyStrong(context),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'tag $kLlamaCppTag\n提交 $kLlamaCppCommit\n'
            '以源码静态链入 $kLlamaCppArtifact（不额外引入 .so 依赖）',
            style: AppTypography.caption(context),
          ),
        ],
      ),
    );
  }

  Widget _licenseTextCard(BuildContext context, AppPalette palette) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('llama.cpp 许可原文', style: AppTypography.cardTitle(context)),
          const SizedBox(height: AppSpacing.s),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.m),
            decoration: BoxDecoration(
              color: palette.surfaceAlt,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: SelectableText(
              kLlamaCppLicenseText.trim(),
              style: AppTypography.caption(context).copyWith(height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dependenciesCard(BuildContext context, AppPalette palette) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('随应用分发的其他组件', style: AppTypography.cardTitle(context)),
          const SizedBox(height: AppSpacing.s),
          for (final DependencyNotice notice in kDependencyNotices)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${notice.name}　${notice.license}',
                    style: AppTypography.bodyStrong(context),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${notice.version} · ${notice.usage}',
                    style: AppTypography.caption(context),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _modelWeightsCard(BuildContext context, AppPalette palette) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.info_outline_rounded,
                  size: AppSpacing.iconSmall, color: palette.textSecondary),
              const SizedBox(width: AppSpacing.xs),
              Text('模型权重不属于上面这些许可',
                  style: AppTypography.cardTitle(context)),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(kModelWeightsNote.trim(), style: AppTypography.body(context)),
        ],
      ),
    );
  }

  Widget _fullListButton(BuildContext context, AppPalette palette) {
    return AppCard(
      onTap: () => showLicensePage(
        context: context,
        applicationName: 'TaskFlow',
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.description_outlined, size: AppSpacing.icon),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Flutter 与 Android 依赖的完整清单',
                    style: AppTypography.bodyStrong(context)),
                const SizedBox(height: 2),
                Text(
                  '由构建产物里的 NOTICES 生成，条目较多',
                  style: AppTypography.caption(context),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: palette.textHint),
        ],
      ),
    );
  }
}
