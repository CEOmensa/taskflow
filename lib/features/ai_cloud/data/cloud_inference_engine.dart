import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../ai_local/domain/local_inference.dart';
import 'cloud_model_store.dart';

/// Uses the existing assistant validation layer; no model output writes data directly.
class CloudInferenceEngine implements LocalInferenceEngine {
  CloudInferenceEngine(
    this.config, {
    this.forTakeover = false,
    CloudApiClient? client,
  }) : client = client ?? CloudApiClient();
  final CloudConfig config;
  final bool forTakeover;
  final CloudApiClient client;
  bool _stopped = false;
  @override
  bool get isLoaded => true;
  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    _stopped = false;
    debugPrint(
      'TFLLM|CLOUD|engine_start|mode=${forTakeover ? 'takeover' : 'assistant'}',
    );
    try {
      final key = await CloudModelStore.instance.keyFor(config);
      if (_stopped ||
          !_matchesSelected() ||
          !(forTakeover ? config.takeoverEnabled : config.assistantEnabled))
        return const GenerateResult(
          text: '',
          stopped: true,
          promptTokens: 0,
          completionTokens: 0,
          millis: 0,
        );
      final text = await client.send(
        url: config.baseUrl,
        model: config.model,
        apiKey: key,
        messages: messages
            .map((m) => <String, String>{'role': m.role, 'content': m.content})
            .toList(),
      );
      debugPrint('TFLLM|CLOUD|engine_result|success');
      return GenerateResult(
        text: text,
        stopped: _stopped,
        promptTokens: 0,
        completionTokens: 0,
        millis: 0,
      );
    } catch (error) {
      if (_stopped)
        return const GenerateResult(
          text: '',
          stopped: true,
          promptTokens: 0,
          completionTokens: 0,
          millis: 0,
        );
      debugPrint('TFLLM|CLOUD|engine_result|failure');
      return GenerateResult.failure(cloudErrorMessage(error));
    }
  }

  bool _matchesSelected() {
    final selected = forTakeover
        ? CloudModelStore.instance.takeoverConfig
        : CloudModelStore.instance.assistantConfig;
    return selected != null &&
        selected.id == config.id &&
        selected.baseUrl == config.baseUrl &&
        selected.model == config.model &&
        selected.encryptedKey == config.encryptedKey;
  }

  @override
  Future<void> stopGeneration() async {
    _stopped = true;
    client.cancel();
  }

  @override
  Future<void> unload() => stopGeneration();
  @override
  Future<bool> refreshStatus() async => true;
  @override
  Future<EngineLoadResult> load(File model, {int contextLength = 4096}) async =>
      const EngineLoadResult.failure('云端模型无需加载文件');
  @override
  void setTokenListener(void Function(String piece)? listener) {}
}
