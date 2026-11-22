/// 数据库打不开时的界面（项目二，P2）。
///
/// ## 这个页面存在的意义
///
/// 它不"修复"任何东西。它做三件事：
/// 1. 说清楚**数据还在**（原文件没被删、没被覆盖）；
/// 2. 给一个可执行的动作（重试），而不是让用户对着白屏；
/// 3. 把技术细节折叠起来——普通用户不需要看，排查问题时能展开。
///
/// ## 为什么没有"清空数据重新开始"按钮
///
/// 那个按钮看起来"很有用"，实际上是**一次点击毁掉全部数据**。
/// 需求明确要求"打不开时不静默创建空库覆盖旧数据"，一个醒目的
/// "清空重来"只是把静默换成了手动，代价一样。真要做数据重置，
/// 应该放在设置里的"数据管理"，并且要用户输入确认词。
library;

import 'package:flutter/material.dart';

import '../data/local/app_database.dart';

/// 重试回调。
///
/// 返回 `null` 表示重试成功（调用方已经 `runApp` 换上正常界面）；
/// 返回一个 [DatabaseOpenFailure] 表示仍然失败，页面据此更新文案。
typedef DatabaseRetryCallback = Future<DatabaseOpenFailure?> Function();

/// 启动失败页。
class DatabaseErrorApp extends StatefulWidget {
  const DatabaseErrorApp({
    super.key,
    required this.failure,
    required this.onRetry,
  });

  final DatabaseOpenFailure failure;
  final DatabaseRetryCallback onRetry;

  @override
  State<DatabaseErrorApp> createState() => _DatabaseErrorAppState();
}

class _DatabaseErrorAppState extends State<DatabaseErrorApp> {
  bool _retrying = false;
  String? _retryMessage;

  Future<void> _retry() async {
    setState(() {
      _retrying = true;
      _retryMessage = null;
    });
    final DatabaseOpenFailure? failure = await widget.onRetry();
    if (!mounted) {
      return;
    }
    if (failure != null) {
      setState(() {
        _retrying = false;
        _retryMessage = failure.message;
      });
    }
    // 成功时根组件已被替换，这里不需要再 setState。
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3F5BD9),
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: scheme, useMaterial3: true),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.lock_outline, size: 40, color: scheme.primary),
                    const SizedBox(height: 16),
                    Text(
                      '本地数据打不开',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      widget.failure.message,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 20),
                    _Point(
                      icon: Icons.shield_outlined,
                      text: '原有数据文件已被保留，应用没有删除或覆盖它。',
                    ),
                    const SizedBox(height: 10),
                    _Point(
                      icon: Icons.system_update_alt,
                      text: '请勿卸载重装：卸载会连同应用私有目录一起清除，数据将无法找回。',
                    ),
                    if (_retryMessage != null) ...<Widget>[
                      const SizedBox(height: 16),
                      Text(
                        _retryMessage!,
                        style: TextStyle(color: scheme.error),
                      ),
                    ],
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _retrying ? null : _retry,
                        child: Text(_retrying ? '正在重试…' : '重试'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _TechnicalDetails(failure: widget.failure),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.outline),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}

class _TechnicalDetails extends StatelessWidget {
  const _TechnicalDetails({required this.failure});

  final DatabaseOpenFailure failure;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('技术细节', style: TextStyle(fontSize: 13)),
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: SelectableText(
            <String>[
              '原因分类：${failure.reason.name}',
              if (failure.technicalDetail != null)
                '底层信息：${failure.technicalDetail}',
              if (failure.backupPath != null) '已自动备份：${failure.backupPath}',
              '说明：此处不包含任何任务内容、消息原文或密钥。',
            ].join('\n'),
            style: const TextStyle(fontSize: 12, height: 1.5),
          ),
        ),
      ],
    );
  }
}
