import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../data/cloud_model_store.dart';
import '../../ai_local/data/local_model_runtime.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';

enum ModelConsumer { assistant, takeover }

class ModelSelectionPage extends StatefulWidget {
  const ModelSelectionPage({super.key, required this.consumer});
  final ModelConsumer consumer;

  @override
  State<ModelSelectionPage> createState() => _ModelSelectionPageState();
}

class _ModelSelectionPageState extends State<ModelSelectionPage> {
  bool _busy = false;
  bool get _assistant => widget.consumer == ModelConsumer.assistant;

  @override
  void initState() {
    super.initState();
    AiTakeoverStore.instance.addListener(_changed);
  }

  @override
  void dispose() {
    AiTakeoverStore.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _toggle(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (enabled) {
        await AiTakeoverStore.instance.enable();
      } else {
        await AiTakeoverStore.instance.disable();
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('设置失败，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(CloudConfig? model) async {
    if (_busy) return;
    final store = CloudModelStore.instance;
    if (model != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_assistant ? '选择此模型？' : '启用云端 AI 接管？'),
          content: Text(
            '${_assistant ? '对话内容及相关日程摘要' : '待处理通知正文'}会发送至 ${Uri.parse(model.baseUrl).host}，可能产生费用。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_assistant ? '选择' : '启用'),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          !store.configs.any((item) => identical(item, model)))
        return;
    }
    setState(() => _busy = true);
    try {
      if (_assistant) {
        await store.selectAssistantModel(model?.id);
      } else {
        await store.selectTakeoverModel(model?.id);
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('模型切换失败，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = CloudModelStore.instance;
    final selected = _assistant ? store.assistantConfig : store.takeoverConfig;
    final local = _assistant
        ? store.assistantUsesLocal
        : store.takeoverUsesLocal;
    final name =
        LocalModelRuntime.controller.store.record?.displayName ?? '本地模型';
    return Scaffold(
      appBar: AppBar(title: Text(_assistant ? '选择助手模型' : '选择接管模型')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (!_assistant)
            SwitchListTile(
              key: const Key('ai-takeover-switch'),
              title: const Text('AI 接管'),
              value: AiTakeoverStore.instance.enabled,
              onChanged: _busy ? null : _toggle,
            ),
          if (LocalModelRuntime.controller.store.record != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AppCard(
                padding: EdgeInsets.zero,
                borderColor: local ? context.palette.brandInk : null,
                child: ListTile(
                  key: const Key('model-choice-local'),
                  title: Text(name),
                  trailing: local ? const Text('当前使用') : null,
                  onTap: _busy || local ? null : () => _select(null),
                ),
              ),
            ),
          for (final model in store.configs)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AppCard(
                padding: EdgeInsets.zero,
                borderColor: selected?.id == model.id
                    ? context.palette.brandInk
                    : null,
                child: ListTile(
                  key: ValueKey('model-choice-${model.id}'),
                  title: Text('${model.provider} · ${model.model}'),
                  trailing: selected?.id == model.id
                      ? const Text('当前使用')
                      : null,
                  onTap: _busy || selected?.id == model.id
                      ? null
                      : () => _select(model),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
