import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/section_header.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';

/// 设置项描述数据（纯展示配置，不含业务逻辑）。
class SettingsItem {
  const SettingsItem({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.accent = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool accent;
}

/// 设置分组：一个模块标题 + 一张统一卡片，内部用细分割线区分条目。
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.title,
    required this.items,
  });

  final String title;
  final List<SettingsItem> items;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SectionHeader(title: title),
        const SizedBox(height: AppSpacing.m),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: <Widget>[
              for (int i = 0; i < items.length; i++) ...<Widget>[
                _row(context, items[i], palette),
                if (i < items.length - 1)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 56,
                    color: palette.divider,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    SettingsItem item,
    AppPalette palette,
  ) {
    return Semantics(
      button: true,
      label: item.title,
      child: InkWell(
        onTap: item.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.l,
            vertical: AppSpacing.m,
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: item.accent
                      ? palette.brandSoft
                      : palette.surfaceAlt,
                  borderRadius: BorderRadius.circular(AppSpacing.s),
                ),
                child: Icon(
                  item.icon,
                  size: 18,
                  color: item.accent ? palette.brand : palette.textSecondary,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.cardTitle(context)
                          .copyWith(fontSize: 14),
                    ),
                    if (item.subtitle != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption(context)
                            .copyWith(fontSize: 11.5),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              item.trailing ??
                  Icon(Icons.chevron_right_rounded,
                      size: 18, color: palette.textHint),
            ],
          ),
        ),
      ),
    );
  }
}
