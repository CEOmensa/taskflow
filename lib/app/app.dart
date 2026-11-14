import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../navigation/app_navigation.dart';
import '../navigation/navigation_config.dart';
import 'app_config.dart';
import 'app_theme.dart';

/// 应用根组件。
///
/// 主题切换通过 [AppConfig.themeMode] 驱动整个 MaterialApp 重建，
/// 因此「我的 → 主题设置」是真实生效的功能，而不是装饰性入口。
class TaskFlowApp extends StatelessWidget {
  const TaskFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppConfig.themeMode,
      builder: (BuildContext context, ThemeMode mode, Widget? _) {
        return MaterialApp(
          title: AppConfig.appName,
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const <Locale>[
            Locale('zh', 'CN'),
            Locale('en', 'US'),
          ],
          initialRoute: AppRoutes.shell,
          onGenerateRoute: AppNavigation.onGenerateRoute,
          onUnknownRoute: AppNavigation.onUnknownRoute,
          navigatorKey: AppNavigator.rootKey,
        );
      },
    );
  }
}
