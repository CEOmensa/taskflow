import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../data/cloud_model_store.dart';

const Map<String, String> cloudProviderPresets = {
  'DeepSeek': 'https://api.deepseek.com/v1',
  '月之暗面': 'https://api.moonshot.cn/v1',
  '豆包（火山方舟）': 'https://ark.cn-beijing.volces.com/api/v3',
  '通义千问（百炼）': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
};

const Map<String, List<String>> cloudModelPresets = {
  'DeepSeek': ['deepseek-flash', 'deepseek-v4-pro'],
  '月之暗面': ['kimi-k3.1-pro', 'kimi-k3.1-pro-highspeed', 'kimi-k3'],
  '豆包（火山方舟）': [
    'doubao-seed-2-1-lite-260915',
    'doubao-seed-2-1-pro-260915',
    'doubao-seed-2-1-turbo-260628',
    'doubao-seed-evolving',
    'doubao-seed-2-0-lite-260428',
    'doubao-seed-2-0-mini-260428',
  ],
  '通义千问（百炼）': [
    'qwen3.8-flash',
    'qwen3.7-plus',
    'qwen4-max',
    'qwen4-35b-a3b',
    'qwen3.6-plus',
    'qwen3.6-flash',
    'qwen3.5-plus',
    'qwen3.5-flash',
    'qwen-plus',
    'qwen-max',
  ],
};

const Map<String, String> cloudModelNames = {
  'deepseek-flash': 'DeepSeek V4.1 Flash',
  'deepseek-v4-pro': 'DeepSeek V4 Pro',
  'kimi-k3.1-pro': 'Kimi K3.1 Pro',
  'kimi-k3.1-pro-highspeed': 'Kimi K3.1 Pro 高速版',
  'kimi-k3': 'Kimi K3',
  'doubao-seed-2-1-lite-260915': '豆包 Seed 2.1 Lite',
  'doubao-seed-2-1-pro-260915': '豆包 Seed 2.1 Pro',
  'doubao-seed-2-1-turbo-260628': '豆包 Seed 2.1 Turbo',
  'doubao-seed-evolving': '豆包 Seed Evolving',
  'doubao-seed-2-0-lite-260428': '豆包 Seed 2.0 Lite',
  'doubao-seed-2-0-mini-260428': '豆包 Seed 2.0 Mini',
  'qwen3.8-flash': '千问 Qwen3.8 Flash',
  'qwen3.7-plus': '千问 Qwen3.7 Plus',
  'qwen4-max': '千问 Qwen4 Max',
  'qwen4-35b-a3b': '千问 Qwen4 35B',
  'qwen3.6-plus': '千问 Qwen3.6 Plus',
  'qwen3.6-flash': '千问 Qwen3.6 Flash',
  'qwen3.5-plus': '千问 Qwen3.5 Plus',
  'qwen3.5-flash': '千问 Qwen3.5 Flash',
  'qwen-plus': '千问 Qwen Plus',
  'qwen-max': '千问 Qwen Max',
};

const Map<String, String> cloudModelDescriptions = {
  'deepseek-flash': '快速、均衡，适合日常使用',
  'deepseek-v4-pro': '适合复杂理解与推理',
  'kimi-k3.1-pro': '适合长文本、对话和复杂任务',
  'kimi-k3.1-pro-highspeed': '响应更快，费用较高',
  'kimi-k3': '适合长文本与推理任务',
  'doubao-seed-2-1-lite-260915': '快速、均衡，适合日常使用',
  'doubao-seed-2-1-pro-260915': '适合复杂理解与推理',
  'doubao-seed-2-1-turbo-260628': '侧重响应速度',
  'doubao-seed-evolving': '适合复杂任务与智能体',
  'qwen3.8-flash': '快速、费用较低',
  'qwen3.7-plus': '能力、速度与费用均衡',
  'qwen4-max': '适合复杂理解与推理',
  'qwen4-35b-a3b': '通用对话与任务处理',
};

class CloudModelPage extends StatefulWidget {
  const CloudModelPage({super.key, this.client});
  final CloudApiClient? client;
  @override
  State<CloudModelPage> createState() => _CloudModelPageState();
}

class _CloudModelPageState extends State<CloudModelPage> {
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _busy = false;
  bool _showKey = false;
  String? _notice;
  bool _showMoreModels = false;

  @override
  void initState() {
    super.initState();
    final current = CloudModelStore.instance.config;
    _url.text = current?.baseUrl ?? '';
    _model.text = current?.model ?? '';
    for (final preset in cloudProviderPresets.entries) {
      if (preset.value == _url.text.trim().replaceFirst(RegExp(r'/+$'), '')) {
        _showMoreModels = cloudModelPresets[preset.key]!
            .skip(4)
            .contains(_model.text.trim());
      }
    }
    _url.addListener(_redraw);
    _model.addListener(_redraw);
  }

  void _selectProvider(String name, String url) {
    if (_url.text.trim().replaceFirst(RegExp(r'/+$'), '') != url) {
      _model.text = cloudModelPresets[name]!.first;
      _key.clear();
      _notice = null;
      _showMoreModels = false;
    }
    _url.text = url;
    FocusScope.of(context).unfocus();
    setState(() {});
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _url.removeListener(_redraw);
    _model.removeListener(_redraw);
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _showValidationError(String message) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('验证失败'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    final url = _url.text.trim();
    final model = _model.text.trim();
    final key = _key.text.trim();
    try {
      validateCloudBase(url);
      if (model.isEmpty ||
          key.isEmpty ||
          key.contains('\n') ||
          key.contains('\r')) {
        throw const FormatException('请填写有效的模型 ID 和 API Key');
      }
    } on FormatException catch (error) {
      await _showValidationError(cloudErrorMessage(error));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('验证并保存模型？'),
        content: Text('将向 ${Uri.parse(url).host} 发送一条测试消息，可能产生少量费用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('验证并保存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await (widget.client ?? CloudApiClient()).send(
        url: url,
        model: model,
        apiKey: key,
        messages: const [
          {'role': 'user', 'content': '请回复“收到”。'},
        ],
      );
      if (!mounted) return;
      await CloudModelStore.instance.save(
        url: url,
        model: model,
        apiKey: key,
        selectAsActive: false,
      );
      if (mounted) {
        _key.clear();
        setState(() => _notice = '验证成功，模型已保存');
      }
    } catch (error) {
      if (mounted) await _showValidationError(cloudErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('测试云端连接？'),
        content: Text(
          '将向 ${Uri.tryParse(_url.text)?.host ?? ''} 发送一条测试消息，可能产生少量费用。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('测试'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      var key = _key.text.trim();
      final stored = CloudModelStore.instance.config;
      if (key.isEmpty &&
          stored != null &&
          _url.text.trim() == stored.baseUrl &&
          _model.text.trim() == stored.model) {
        key = await CloudModelStore.instance.keyFor(stored);
      }
      if (key.isEmpty) throw const FormatException('请先输入 API Key，或使用已保存的完整配置');
      await CloudApiClient().send(
        url: _url.text,
        model: _model.text.trim(),
        apiKey: key,
        messages: const [
          {'role': 'user', 'content': '请回复“收到”。'},
        ],
      );
      if (mounted) setState(() => _notice = '连接成功，模型已返回内容。');
    } catch (error) {
      if (mounted) await _showValidationError(cloudErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSaved(CloudConfig value) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除模型配置？'),
        content: Text(
          '将删除 ${value.provider} · ${value.model} 的配置和本机保存的密钥。${CloudModelStore.instance.assistantModelId == value.id ? ' AI 助手需要重新选择模型。' : ''}${CloudModelStore.instance.takeoverModelId == value.id ? ' AI 接管需要重新选择模型。' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await CloudModelStore.instance.remove(value.id);
      final active = CloudModelStore.instance.config;
      _url.text = active?.baseUrl ?? '';
      _model.text = active?.model ?? '';
      _key.clear();
      if (mounted) setState(() => _notice = '已删除模型配置和密钥。');
    } catch (_) {
      if (mounted) setState(() => _notice = '删除失败，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testSaved(CloudConfig value) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('测试云端连接？'),
        content: Text('将向 ${Uri.parse(value.baseUrl).host} 发送一条测试消息，可能产生少量费用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('测试'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !CloudModelStore.instance.configs.any((item) => identical(item, value)))
      return;
    setState(() => _busy = true);
    try {
      final key = await CloudModelStore.instance.keyFor(value);
      if (!CloudModelStore.instance.configs.any(
        (item) => identical(item, value),
      ))
        return;
      await CloudApiClient().send(
        url: value.baseUrl,
        model: value.model,
        apiKey: key,
        messages: const [
          {'role': 'user', 'content': '请回复“收到”。'},
        ],
      );
      if (mounted)
        setState(() => _notice = '${value.provider} · ${value.model} 连接成功');
    } catch (error) {
      if (mounted) await _showValidationError(cloudErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final normalizedUrl = _url.text.trim().replaceFirst(RegExp(r'/+$'), '');
    String? selectedProvider;
    for (final preset in cloudProviderPresets.entries) {
      if (preset.value == normalizedUrl) selectedProvider = preset.key;
    }
    final models = cloudModelPresets[selectedProvider] ?? const <String>[];
    return Scaffold(
      appBar: AppBar(title: const Text('云端 API 模型')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('已保存的 API 模型'),
          if (CloudModelStore.instance.configs.isNotEmpty)
            for (final value in CloudModelStore.instance.configs)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    title: Text('${value.provider} · ${value.model}'),
                    trailing: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        IconButton(
                          tooltip: '测试连接',
                          onPressed: _busy ? null : () => _testSaved(value),
                          icon: const Icon(Icons.wifi_tethering),
                        ),
                        IconButton(
                          tooltip: '删除模型',
                          onPressed: _busy ? null : () => _deleteSaved(value),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          const SizedBox(height: 20),
          Text('选择服务商', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final preset in cloudProviderPresets.entries)
                  SizedBox(
                    width: (constraints.maxWidth - 12) / 2,
                    child: AppCard(
                      padding: EdgeInsets.zero,
                      backgroundColor: selectedProvider == preset.key
                          ? context.palette.brandSoft
                          : null,
                      borderColor: selectedProvider == preset.key
                          ? context.palette.brandInk
                          : null,
                      child: ListTile(
                        title: Text(preset.key),
                        trailing: selectedProvider == preset.key
                            ? Icon(
                                Icons.check_circle,
                                color: context.palette.brandInk,
                              )
                            : null,
                        onTap: _busy
                            ? null
                            : () => _selectProvider(preset.key, preset.value),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _url,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'API 基础地址',
              hintText: 'https://api.example.com/v1',
            ),
          ),
          if (models.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('选择模型', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            for (final model in models.take(
              _showMoreModels ? models.length : 4,
            ))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  backgroundColor: _model.text.trim() == model
                      ? context.palette.brandSoft
                      : null,
                  borderColor: _model.text.trim() == model
                      ? context.palette.brandInk
                      : null,
                  child: ListTile(
                    title: Text(cloudModelNames[model] ?? model),
                    subtitle: Text(cloudModelDescriptions[model] ?? model),
                    leading: model == models.first
                        ? Text(
                            '推荐',
                            style: TextStyle(color: context.palette.brandInk),
                          )
                        : null,
                    trailing: _model.text.trim() == model
                        ? Icon(
                            Icons.check_circle,
                            color: context.palette.brandInk,
                          )
                        : null,
                    onTap: _busy
                        ? null
                        : () => setState(() => _model.text = model),
                  ),
                ),
              ),
            if (models.length > 4)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _showMoreModels = !_showMoreModels),
                child: Text(_showMoreModels ? '收起更多模型' : '更多模型'),
              ),
            const SizedBox(height: 8),
          ],
          TextField(
            key: const Key('cloud-model-id'),
            controller: _model,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: '模型 ID'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            enabled: !_busy,
            obscureText: !_showKey,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'API Key',
              suffixIcon: IconButton(
                onPressed: () => setState(() => _showKey = !_showKey),
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              ),
            ),
          ),
          if (_notice != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(_notice!),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: const Text('保存为新模型'),
          ),
          OutlinedButton(
            onPressed: _busy ? null : _test,
            child: const Text('测试连接'),
          ),
        ],
      ),
    );
  }
}
