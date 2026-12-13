import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../data/repositories/repositories.dart';

class CloudConfig {
  const CloudConfig({
    this.id = '',
    required this.baseUrl,
    required this.model,
    required this.provider,
    required this.encryptedKey,
    this.assistantEnabled = false,
    this.takeoverEnabled = false,
  });
  final String id, baseUrl, model, provider, encryptedKey;
  final bool assistantEnabled, takeoverEnabled;
  Map<String, Object?> toJson() => {
    'id': id,
    'url': baseUrl,
    'model': model,
    'provider': provider,
    'key': encryptedKey,
    'assistantEnabled': assistantEnabled,
    'takeoverEnabled': takeoverEnabled,
  };
}

String? identifyProvider(Uri uri) {
  const hosts = <String, String>{
    'api.openai.com': 'OpenAI',
    'api.deepseek.com': 'DeepSeek',
    'dashscope.aliyuncs.com': '阿里云百炼',
    'ark.cn-beijing.volces.com': '火山引擎方舟',
    'open.bigmodel.cn': '智谱 AI',
    'api.moonshot.cn': 'Moonshot AI',
    'api.siliconflow.cn': '硅基流动',
    'api.minimax.chat': 'MiniMax',
  };
  return hosts[uri.host.toLowerCase()];
}

Uri validateCloudBase(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('请输入不带账号、查询参数的 HTTPS 服务地址');
  }
  return uri;
}

class CloudModelStore extends ChangeNotifier {
  CloudModelStore._();
  static final instance = CloudModelStore._();
  static const _legacyKey = 'cloud_model_v1';
  static const _key = 'cloud_models_v2';
  static const MethodChannel _channel = MethodChannel(
    'cn.edu.cumt.taskflow/keystore',
  );
  SettingsRepository? _settings;
  final List<CloudConfig> _configs = [];
  List<CloudConfig> get configs => List.unmodifiable(_configs);
  CloudConfig? config;
  String _assistantMode = 'local';
  String? _assistantId;
  String get assistantMode => _assistantMode;
  String? get assistantModelId => _assistantId;
  bool get assistantUsesLocal => _assistantMode == 'local';
  CloudConfig? get assistantConfig {
    if (assistantUsesLocal) return null;
    for (final value in _configs) {
      if (value.id == _assistantId && value.assistantEnabled) return value;
    }
    return null;
  }

  Object get assistantSelectionKey => (
    _assistantMode,
    _assistantId,
    assistantConfig?.baseUrl,
    assistantConfig?.model,
    assistantConfig?.encryptedKey,
  );
  Object get takeoverSelectionKey => (
    _takeoverMode,
    _takeoverId,
    takeoverConfig?.baseUrl,
    takeoverConfig?.model,
    takeoverConfig?.encryptedKey,
  );
  // Legacy keeps existing installations' model and authorization unchanged.
  String _takeoverMode = 'legacy';
  String? _takeoverId;
  String get takeoverMode => _takeoverMode;
  String? get takeoverModelId => _takeoverId;
  bool get takeoverUsesLocal =>
      _takeoverMode == 'local' ||
      (_takeoverMode == 'legacy' && config?.takeoverEnabled != true) ||
      (_takeoverMode == 'follow' && config?.assistantEnabled != true);
  CloudConfig? get takeoverConfig {
    if (takeoverUsesLocal) return null;
    if (_takeoverMode == 'legacy' || _takeoverMode == 'follow') {
      final value = config;
      return value?.takeoverEnabled == true ? value : null;
    }
    for (final value in _configs) {
      if (value.id == _takeoverId && value.takeoverEnabled) return value;
    }
    return null;
  }

  CloudConfig _decode(Map<String, dynamic> data, {String? fallbackId}) {
    validateCloudBase(data['url'] as String);
    final id = data['id'] as String? ?? fallbackId;
    if (id == null ||
        id.isEmpty ||
        (data['model'] as String).trim().isEmpty ||
        (data['key'] as String).isEmpty)
      throw const FormatException('invalid cloud configuration');
    return CloudConfig(
      id: id,
      baseUrl: data['url'] as String,
      model: data['model'] as String,
      provider: data['provider'] as String,
      encryptedKey: data['key'] as String,
      assistantEnabled: data['assistantEnabled'] == true,
      takeoverEnabled: data['takeoverEnabled'] == true,
    );
  }

  Future<void> attach(SettingsRepository settings) async {
    final raw = await settings.read(_key);
    final legacy = raw == null ? await settings.read(_legacyKey) : null;
    final loaded = <CloudConfig>[];
    CloudConfig? active;
    var takeoverMode = 'legacy';
    String? takeoverId;
    String? assistantMode;
    String? assistantId;
    if (raw != null) {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final entries = data['configs'] as List;
      for (final item in entries) {
        loaded.add(_decode(Map<String, dynamic>.from(item as Map)));
      }
      final activeId = data['activeId'];
      final storedMode = data['takeoverMode'];
      if (storedMode is String &&
          <String>{'legacy', 'local', 'follow', 'cloud'}.contains(storedMode))
        takeoverMode = storedMode;
      takeoverId = data['takeoverId'] as String?;
      assistantMode = data['assistantMode'] as String?;
      assistantId = data['assistantId'] as String?;
      for (final item in loaded) {
        if (item.id == activeId) active = item;
      }
      if (loaded.isNotEmpty && active == null)
        throw const FormatException('invalid active cloud configuration');
    } else if (legacy != null) {
      active = _decode(
        jsonDecode(legacy) as Map<String, dynamic>,
        fallbackId: 'legacy',
      );
      loaded.add(active);
    }
    _settings = settings;
    _configs
      ..clear()
      ..addAll(loaded);
    config = active;
    _takeoverMode = takeoverMode;
    _takeoverId = takeoverId;
    _assistantMode = assistantMode == 'cloud'
        ? 'cloud'
        : assistantMode == 'local'
        ? 'local'
        : active?.assistantEnabled == true
        ? 'cloud'
        : 'local';
    _assistantId = assistantMode == 'cloud'
        ? assistantId
        : assistantMode == 'local'
        ? null
        : active?.assistantEnabled == true
        ? active?.id
        : null;
    if (_takeoverMode == 'follow' ||
        _takeoverMode == 'legacy' ||
        assistantMode == null) {
      // Pin the model currently in use so removing the follow option never
      // silently changes the selected model or grants cloud authorization.
      await _persist(
        loaded,
        active,
        takeoverMode: _takeoverMode == 'follow'
            ? (active?.assistantEnabled == true ? 'cloud' : 'local')
            : _takeoverMode == 'legacy'
            ? (active?.takeoverEnabled == true ? 'cloud' : 'local')
            : _takeoverMode,
        takeoverId: _takeoverMode == 'follow'
            ? (active?.assistantEnabled == true ? active?.id : null)
            : _takeoverMode == 'legacy'
            ? (active?.takeoverEnabled == true ? active?.id : null)
            : _takeoverId,
      );
      return;
    }
    notifyListeners();
  }

  Future<void> _persist(
    List<CloudConfig> values,
    CloudConfig? active, {
    String? takeoverMode,
    String? takeoverId,
    String? assistantMode,
    String? assistantId,
  }) async {
    final settings = _settings;
    if (settings == null) throw StateError('本机存储尚未准备好');
    await settings.write(
      _key,
      jsonEncode({
        'activeId': active?.id,
        'takeoverMode': takeoverMode ?? _takeoverMode,
        'takeoverId': takeoverMode == null ? _takeoverId : takeoverId,
        'assistantMode': assistantMode ?? _assistantMode,
        'assistantId': assistantMode == null ? _assistantId : assistantId,
        'configs': [for (final value in values) value.toJson()],
      }),
    );
    _configs
      ..clear()
      ..addAll(values);
    config = active;
    if (takeoverMode != null) {
      _takeoverMode = takeoverMode;
      _takeoverId = takeoverId;
    }
    if (assistantMode != null) {
      _assistantMode = assistantMode;
      _assistantId = assistantId;
    }
    notifyListeners();
  }

  CloudConfig _withAuthorization(
    CloudConfig value, {
    required bool assistant,
    required bool takeover,
  }) => CloudConfig(
    id: value.id,
    baseUrl: value.baseUrl,
    model: value.model,
    provider: value.provider,
    encryptedKey: value.encryptedKey,
    assistantEnabled: assistant,
    takeoverEnabled: takeover,
  );

  Future<void> save({
    required String url,
    required String model,
    required String apiKey,
    bool selectAsActive = true,
  }) async {
    final uri = validateCloudBase(url);
    if (model.trim().isEmpty ||
        apiKey.trim().isEmpty ||
        apiKey.contains('\n') ||
        apiKey.contains('\r')) {
      throw const FormatException('请填写模型名称和 API Key');
    }
    if (_settings == null) throw StateError('本机存储尚未准备好');
    final encrypted = await _channel.invokeMethod<String>('wrap', {
      'plain': apiKey.trim(),
    });
    if (encrypted == null || encrypted.isEmpty) throw StateError('密钥加密失败');
    var nextId = DateTime.now().microsecondsSinceEpoch;
    while (_configs.any((item) => item.id == nextId.toString())) {
      nextId++;
    }
    final next = CloudConfig(
      id: nextId.toString(),
      baseUrl: uri.toString().replaceFirst(RegExp(r'/+$'), ''),
      model: model.trim(),
      provider: identifyProvider(uri) ?? '自定义服务',
      encryptedKey: encrypted,
    );
    await _persist([
      ..._configs,
      next,
    ], selectAsActive || config == null ? next : config);
  }

  Future<void> select(String id) async {
    final index = _configs.indexWhere((item) => item.id == id);
    if (index < 0) throw StateError('配置不存在');
    if (config?.id == id) return;
    final values = [..._configs];
    await _persist(values, values[index]);
  }

  Future<void> _setAuthorization({bool? assistant, bool? takeover}) async {
    final current = config;
    if (current == null) throw StateError('请先保存配置');
    final next = _withAuthorization(
      current,
      assistant: assistant ?? current.assistantEnabled,
      takeover: takeover ?? current.takeoverEnabled,
    );
    final values = [
      for (final item in _configs) item.id == current.id ? next : item,
    ];
    await _persist(values, next);
  }

  Future<void> setAssistantEnabled(bool enabled) async {
    if (enabled) {
      final id = config?.id;
      if (id == null) throw StateError('请先保存配置');
      await selectAssistantModel(id);
    } else {
      await _setAuthorization(assistant: false);
      await selectAssistantModel(null);
    }
  }

  Future<void> setTakeoverEnabled(bool enabled) async {
    if (enabled) {
      final id = config?.id;
      if (id == null) throw StateError('请先保存配置');
      await selectTakeoverModel(id);
    } else {
      await _setAuthorization(takeover: false);
      await selectTakeoverModel(null);
    }
  }

  /// A cloud selection requires user consent before calling this method.
  Future<void> selectAssistantModel(String? id) async {
    final values = [..._configs];
    CloudConfig? active = config;
    if (id != null) {
      final index = values.indexWhere((item) => item.id == id);
      if (index < 0) throw StateError('配置不存在');
      final old = values[index];
      final next = _withAuthorization(
        old,
        assistant: true,
        takeover: old.takeoverEnabled,
      );
      values[index] = next;
      if (active?.id == id) active = next;
    }
    await _persist(
      values,
      active,
      assistantMode: id == null ? 'local' : 'cloud',
      assistantId: id,
    );
  }

  /// Caller must obtain consent before enabling a cloud model.
  Future<void> selectTakeoverModel(String? id) async {
    if (id == null) {
      await _persist([..._configs], config, takeoverMode: 'local');
      return;
    }
    final index = _configs.indexWhere((item) => item.id == id);
    if (index < 0) throw StateError('配置不存在');
    final values = [..._configs];
    final old = values[index];
    final next = _withAuthorization(
      old,
      assistant: old.assistantEnabled,
      takeover: true,
    );
    values[index] = next;
    await _persist(
      values,
      config?.id == id ? next : config,
      takeoverMode: 'cloud',
      takeoverId: id,
    );
  }

  /// Follow only previously authorized providers; never send to a new provider silently.
  Future<void> followAssistantForTakeover() async {
    final current = config;
    if (current?.assistantEnabled == true && current?.takeoverEnabled != true) {
      throw StateError('请先授权接管使用当前云端模型');
    }
    await _persist([..._configs], current, takeoverMode: 'follow');
  }

  Future<String> keyFor(CloudConfig value) async {
    final key = await _channel.invokeMethod<String>('unwrap', {
      'blob': value.encryptedKey,
    });
    if (key == null || key.isEmpty) throw StateError('无法读取密钥');
    return key;
  }

  Future<void> remove([String? id]) async {
    final target = id ?? config?.id;
    if (target == null) return;
    final values = _configs.where((item) => item.id != target).toList();
    final active = config?.id == target ? null : config;
    // Deleting the selected entry never silently authorizes a different one.
    if (active == null && values.isNotEmpty) {
      await _persist(values, values.first);
    } else {
      await _persist(values, active);
    }
  }
}

/// Response shape only; never contains response content or credentials.
class CloudResponseFormatException implements Exception {
  const CloudResponseFormatException(this.code);
  final String code;
}

String cloudErrorMessage(Object error) {
  if (error is CloudResponseFormatException) {
    return '云端响应格式异常或内容为空，请重试';
  }
  if (error is FormatException) {
    return '请求配置格式无效，请检查地址、模型 ID 和 API Key';
  }
  if (error is HttpException) {
    if (error.message.contains('认证失败')) {
      return '云端认证失败，请检查 API Key 或权限';
    }
    if (error.message.contains('余额不足')) {
      return '云端账户余额不足，请检查服务商账户';
    }
    if (error.message.contains('请求过于频繁')) {
      return '云端请求过于频繁，请稍后重试';
    }
    return error.message;
  }
  if (error is TimeoutException) return '云端连接超时，请检查网络后重试';
  return '云端连接失败，请检查网络或设备安全存储';
}

/// No redirects: a credential is never forwarded to a different host.
class CloudApiClient {
  HttpClient? _client;
  bool _cancelled = false;
  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  @visibleForTesting
  static String parseResponse(String body) {
    Object? data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      throw const CloudResponseFormatException('invalid_json');
    }
    if (data is! Map ||
        data['choices'] is! List ||
        (data['choices'] as List).isEmpty) {
      throw const CloudResponseFormatException('missing_choices');
    }
    final choice = (data['choices'] as List).first;
    if (choice is! Map || choice['message'] is! Map) {
      throw const CloudResponseFormatException('missing_message');
    }
    final content = (choice['message'] as Map)['content'];
    if (content is! String || content.trim().isEmpty) {
      throw const CloudResponseFormatException('empty_content');
    }
    return content;
  }

  Future<String> send({
    required String url,
    required String model,
    required String apiKey,
    required List<Map<String, String>> messages,
  }) async {
    if (model.trim().isEmpty ||
        apiKey.trim().isEmpty ||
        apiKey.contains('\n') ||
        apiKey.contains('\r')) {
      throw const FormatException('请填写有效的模型名称和 API Key');
    }
    final base = validateCloudBase(url);
    final path = base.path.replaceFirst(RegExp(r'/+$'), '');
    final endpoint = base.replace(path: '$path/chat/completions');
    _cancelled = false;
    final host = base.host;
    debugPrint(
      'TFLLM|CLOUD|request_started|host=$host|model_present=${model.trim().isNotEmpty}',
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    _client = client;
    try {
      final request = await client
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      request.write(
        jsonEncode({
          'model': model,
          'messages': messages,
          'stream': false,
          'max_tokens': model.trim().toLowerCase() == 'deepseek-reasoner'
              ? 1024
              : 256,
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 45),
      );
      debugPrint('TFLLM|CLOUD|response_status|code=${response.statusCode}');
      if (response.statusCode >= 300 && response.statusCode < 400)
        throw const HttpException('服务返回了重定向，请检查地址');
      if (response.statusCode == 401 || response.statusCode == 403)
        throw const HttpException('认证失败，请检查 API Key 或权限');
      if (response.statusCode == 402) throw const HttpException('余额不足');
      if (response.statusCode == 429) throw const HttpException('请求过于频繁');
      if (response.statusCode != 200)
        throw HttpException('服务返回错误（HTTP ${response.statusCode}）');
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        if (bytes.length + chunk.length > 1048576) {
          throw const FormatException('服务返回内容过大');
        }
        bytes.addAll(chunk);
      }
      final body = utf8.decode(bytes);
      final text = parseResponse(body);
      debugPrint('TFLLM|CLOUD|response_parsed|text_present=true');
      if (_cancelled) throw const HttpException('请求已取消');
      return text;
    } catch (error) {
      if (error is CloudResponseFormatException) {
        debugPrint('TFLLM|CLOUD|response_format|reason=${error.code}');
      }
      final category = error is HttpException
          ? 'http'
          : error is FormatException || error is CloudResponseFormatException
          ? 'format'
          : error is TimeoutException
          ? 'timeout'
          : 'transport';
      debugPrint('TFLLM|CLOUD|request_failed|category=$category');
      rethrow;
    } finally {
      if (identical(_client, client)) _client = null;
      client.close(force: true);
    }
  }
}
