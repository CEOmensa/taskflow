import 'package:flutter/material.dart';

import '../../app/app_config.dart';
import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_card.dart';
import 'state_views.dart';

/// 后续功能的统一占位页面。
///
/// 明确告知「尚未开放」，绝不把占位伪装成已完成的功能。
class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage({
    super.key,
    required this.title,
    this.description = AppConfig.placeholderMessage,
    this.icon = Icons.hourglass_top_rounded,
  });

  final String title;
  final String description;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(title, style: AppTypography.cardTitle(context)),
        iconTheme: IconThemeData(color: palette.textPrimary),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            children: <Widget>[
              Expanded(
                child: Center(
                  child: EmptyState(
                    icon: icon,
                    title: title,
                    message: description,
                  ),
                ),
              ),
              AppCard(
                backgroundColor: palette.brandSoft,
                borderColor: Colors.transparent,
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.info_outline_rounded,
                      size: AppSpacing.icon,
                      color: palette.brand,
                    ),
                    const SizedBox(width: AppSpacing.m),
                    Expanded(
                      child: Text(
                        'TaskFlow Offline 1.0 · 项目一只搭建基础框架与 UI 系统，'
                        '业务功能将在后续项目逐步接入。',
                        style: AppTypography.caption(context)
                            .copyWith(color: palette.brandInk),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
