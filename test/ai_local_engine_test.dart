import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';

/// 这一层是"原生返回码 → 领域对象"的翻译层。测试重点不是模型跑得好不好，
/// 而是**每种失败都被如实翻译，不会退化成"大概成功"**。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel(PlatformLocalEngine.channelName);
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late PlatformLocalEngine engine;
  late File model;

  setUp(() async {
    calls = <MethodCall>[];
    engine = PlatformLocalEngine();
    model = File('${Directory.systemTemp.path}${Platform.pathSeparator}fake.gguf');
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> emitToken(String piece) async {
    final ByteData data = const StandardMethodCodec()
        .encodeMethodCall(MethodCall('token', <String, Object?>{'piece': piece}));
    await messenger.handlePlatformMessage(channel.name, data, (ByteData? _) {});
  }

  void mock(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (MethodCall call) {
      calls.add(call);
      return handler(call);
    });
  }

  group('load', () {
    test('原生确认加载成功才置 isLoaded，并带回上下文长度', () async {
      mock((MethodCall call) async => <String, Object?>{
            'ok': true,
            'millis': 812,
            'contextLength': 2048,
          });

      final EngineLoadResult result = await engine.load(model);

      expect(result.success, isTrue);
      expect(result.millis, 812);
      expect(result.contextLength, 2048);
      expect(engine.isLoaded, isTrue);
      expect(engine.contextLength, 2048);
      expect(calls.single.method, 'load');
      expect(calls.single.arguments['path'], model.path);
    });

    test('原生说失败：带出原因，且 isLoaded 保持 false', () async {
      mock((MethodCall call) async => <String, Object?>{
            'ok': false,
            'error': '上下文创建失败：可用内存不足（KV cache 分配不出来）',
          });

      final EngineLoadResult result = await engine.load(model);

      expect(result.success, isFalse);
      expect(result.failure, contains('内存不足'));
      expect(engine.isLoaded, isFalse);
    });

    test('原生返回 null（通道没接上）不当作成功', () async {
      mock((MethodCall call) async => null);

      final EngineLoadResult result = await engine.load(model);

      expect(result.success, isFalse);
      expect(engine.isLoaded, isFalse);
    });

    test('没有原生实现时给出"这台设备没有引擎"，不是静默失败', () async {
      // 不设 mock handler：调用会抛 MissingPluginException。
      final EngineLoadResult result = await engine.load(model);

      expect(result.success, isFalse);
      expect(result.failure, contains('本地推理引擎'));
      expect(engine.isLoaded, isFalse);
    });

    test('已经加载过再 load：先卸载旧的，避免两个模型同时驻留', () async {
      mock((MethodCall call) async {
        if (call.method == 'load') {
          return <String, Object?>{'ok': true, 'millis': 10, 'contextLength': 1024};
        }
        return true;
      });

      await engine.load(model);
      await engine.load(model);

      expect(calls.map((MethodCall c) => c.method).toList(),
          <String>['load', 'stop', 'unload', 'load']);
    });
  });

  group('generate', () {
    setUp(() {
      mock((MethodCall call) async {
        if (call.method == 'load') {
          return <String, Object?>{'ok': true, 'millis': 1, 'contextLength': 2048};
        }
        if (call.method == 'generate') {
          await emitToken('好');
          await emitToken('的');
          return <String, Object?>{
            'status': 0,
            'text': '好的',
            'promptTokens': 12,
            'completionTokens': 2,
            'millis': 640,
            'stopped': false,
          };
        }
        return null;
      });
    });

    test('流式片段按到达顺序回调，最终结果以返回值为准', () async {
      final List<String> pieces = <String>[];
      engine.setTokenListener(pieces.add);
      await engine.load(model);

      final GenerateResult result = await engine.generate(
        <ChatTurn>[const ChatTurn.user('你好')],
        const GenerateOptions(maxTokens: 32),
      );

      expect(pieces, <String>['好', '的']);
      expect(result.text, '好的');
      expect(result.promptTokens, 12);
      expect(result.completionTokens, 2);
      expect(result.failed, isFalse);
      expect(result.stopped, isFalse);
    });

    test('被停止：stopped 为真，已产出的半截文本照实返回', () async {
      mock((MethodCall call) async {
        if (call.method == 'load') {
          return <String, Object?>{'ok': true, 'millis': 1, 'contextLength': 2048};
        }
        await emitToken('前半');
        return <String, Object?>{
          'status': PlatformLocalEngine.statusStopped,
          'text': '前半',
          'promptTokens': 9,
          'completionTokens': 1,
          'millis': 200,
        };
      });
      await engine.load(model);

      final GenerateResult result = await engine.generate(
        <ChatTurn>[const ChatTurn.user('写长一点')],
        const GenerateOptions(maxTokens: 200),
      );

      expect(result.stopped, isTrue);
      expect(result.text, '前半');
      expect(result.failed, isFalse);
    });

    test('负返回码翻成人话，并标记为失败（不是"空回答"）', () async {
      mock((MethodCall call) async {
        if (call.method == 'load') {
          return <String, Object?>{'ok': true, 'millis': 1, 'contextLength': 2048};
        }
        return <String, Object?>{
          'status': PlatformLocalEngine.statusPromptTooLong,
          'text': '',
          'promptTokens': 0,
          'completionTokens': 0,
          'millis': 0,
        };
      });
      await engine.load(model);

      final GenerateResult result = await engine.generate(
        <ChatTurn>[const ChatTurn.user('超长输入')],
        const GenerateOptions(),
      );

      expect(result.failed, isTrue);
      expect(result.error, contains('上下文长度'));
    });

    test('引擎没加载时不会调用原生层', () async {
      calls.clear();
      final GenerateResult result = await engine.generate(
        <ChatTurn>[const ChatTurn.user('你好')],
        const GenerateOptions(),
      );

      expect(result.failed, isTrue);
      expect(calls, isEmpty);
    });
  });

  group('stop / unload / status', () {
    test('stop 直接把 stop 发下去', () async {
      mock((MethodCall call) async => null);
      await engine.stopGeneration();
      expect(calls.single.method, 'stop');
    });

    test('unload：先 stop 再 unload，之后 isLoaded 变 false', () async {
      mock((MethodCall call) async {
        if (call.method == 'load') {
          return <String, Object?>{'ok': true, 'millis': 1, 'contextLength': 2048};
        }
        return true;
      });
      await engine.load(model);
      calls.clear();

      await engine.unload();

      expect(calls.map((MethodCall c) => c.method).toList(),
          <String>['stop', 'unload']);
      expect(engine.isLoaded, isFalse);
    });

    test('原生拒绝卸载（还有生成在跑）时不能假装已卸载', () async {
      mock((MethodCall call) async {
        if (call.method == 'load') {
          return <String, Object?>{'ok': true, 'millis': 1, 'contextLength': 2048};
        }
        if (call.method == 'unload') {
          return false;
        }
        return null;
      });
      await engine.load(model);

      await engine.unload();

      expect(engine.isLoaded, isTrue);
    });

    test('refreshStatus 以原生为准（应用重建后同步真实状态）', () async {
      mock((MethodCall call) async => <String, Object?>{'loaded': true});
      final bool loaded = await engine.refreshStatus();
      expect(loaded, isTrue);
      expect(engine.isLoaded, isTrue);
    });
  });
}
