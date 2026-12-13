// 本地推理链路探针（开发用，**不随正式包发布**）。
//
// 目的：在真机/模拟器上验证
//   Dart → MethodChannel → Kotlin → JNI → llama.cpp → GGUF
// 这条链路真的能加载模型、完成一次合成推理、被停止、被卸载、被再次加载。
//
// 它刻意**不碰**任何业务数据：
//   - 不用真实数据库、不创建清单、不读通知、不启用自动接管；
//   - 模型落在独立的 `files/llm_probe/` 目录，绝不动 `files/ai_local/model.gguf`；
//   - 输入是写死的合成句子，输出只写进 `files/llm_probe/probe_result.json`。
//
// 构建（正式入口仍是 lib/main.dart，这个入口只用于验证）：
//   flutter build apk --release --target tools/llm_probe/main.dart \
//     --target-platform android-x64 -Pdisable-abi-filtering=true
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';
import 'package:taskflow/features/ai_local/domain/local_model_status.dart';

final List<_Step> _steps = <_Step>[];
final ValueNotifier<int> _revision = ValueNotifier<int>(0);
bool _started = false;

class _Step {
  _Step(this.name, this.data, {this.ok = true});

  final String name;
  final Map<String, Object?> data;
  final bool ok;
}

void _record(String name, Map<String, Object?> data, {bool ok = true}) {
  _steps.add(_Step(name, data, ok: ok));
  _revision.value++;
  // 同时进 logcat，结果文件拿不到时还有退路。
  debugPrint('PROBE $name ${jsonEncode(data)}');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _ProbeApp());
}

class _ProbeApp extends StatefulWidget {
  const _ProbeApp();

  @override
  State<_ProbeApp> createState() => _ProbeAppState();
}

class _ProbeAppState extends State<_ProbeApp> {
  @override
  void initState() {
    super.initState();
    // 自动开跑：探针要能被脚本一键驱动（adb am start 之后不需要人去点按钮），
    // 否则每次验证都要手动点一下，容易漏也容易点错。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 400), _run);
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('本地推理链路探针')),
        body: ValueListenableBuilder<int>(
          valueListenable: _revision,
          builder: (BuildContext context, int _, Widget? __) {
            return ListView(
              padding: const EdgeInsets.all(12),
              children: <Widget>[
                for (final _Step s in _steps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${s.ok ? "✓" : "✗"} ${s.name}\n'
                      '${const JsonEncoder.withIndent("  ").convert(s.data)}',
                      style: TextStyle(
                        fontSize: 11,
                        color: s.ok ? const Color(0xFF222222) : const Color(0xFFB00020),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _started ? null : _run,
          label: Text(_started ? '运行中…' : '重新运行'),
        ),
      ),
    );
  }
}

Future<Directory> _probeDir() async {
  final Directory ext = (await getExternalStorageDirectory())!;
  final Directory dir = Directory('${ext.path}/llm_probe');
  await dir.create(recursive: true);
  // inbox 必须由**应用自己**建：如果先由 adb shell 建出来，目录属主是 shell，
  // 应用连 stat 都会拿到 EACCES（errno 13），看起来像"没有权限读 SD 卡"。
  await Directory('${dir.path}/inbox').create(recursive: true);
  return dir;
}

/// 模型来源：外部私有目录里预先 push 进去的文件。
Future<File?> _findSourceModel(Directory probeDir) async {
  final Directory inbox = Directory('${probeDir.path}/inbox');
  if (!await inbox.exists()) {
    return null;
  }
  await for (final FileSystemEntity entity in inbox.list()) {
    if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
      return entity;
    }
  }
  return null;
}

/// 读当前进程的常驻内存。用来证明"卸载之后内存真的降下来了"，
/// 而不是只改了一个布尔量。
int? _rssKb() {
  try {
    for (final String line in File('/proc/self/status').readAsLinesSync()) {
      if (line.startsWith('VmRSS:')) {
        final List<String> parts = line.split(RegExp(r'\s+'));
        if (parts.length >= 2) {
          return int.tryParse(parts[1]);
        }
      }
    }
  } on FileSystemException {
    return null;
  }
  return null;
}

Future<void> _run() async {
  _started = true;
  _revision.value++;
  final Stopwatch all = Stopwatch()..start();
  final Directory probeDir = await _probeDir();

  final LocalModelStore store = LocalModelStore(
    directoryProvider: () async => Directory('${probeDir.path}/models'),
  );
  final PlatformLocalEngine engine = PlatformLocalEngine();
  final LocalModelController controller =
      LocalModelController(store: store, engine: engine);

  try {
    _record('env', <String, Object?>{
      'platform': Platform.operatingSystem,
      'dartVersion': Platform.version,
      'device': Platform.operatingSystemVersion,
      'rssKbBefore': _rssKb(),
      'probeDir': probeDir.path,
    });

    final File? source = await _findSourceModel(probeDir);
    if (source == null) {
      _record('source_missing', <String, Object?>{
        'hint': '把模型 push 到 ${probeDir.path}/inbox/ 再重试',
      }, ok: false);
      return;
    }
    _record('source', <String, Object?>{
      'path': source.path,
      'bytes': await source.length(),
    });

    // ---- 1. 空间检查：故意报一个很小的可用空间 -------------------------
    // 不真的把手机写满，但要确认这道闸门会拦，而不是"反正空间够就跳过了"。
    final ModelImportResult noSpace = await store.importModel(
      source,
      availableBytes: 1024 * 1024,
    );
    _record('reject_no_space', <String, Object?>{
      'outcome': noSpace.outcome.name,
      'message': noSpace.message,
      'modelFileExists': await store.modelFile.exists(),
    }, ok: !noSpace.success && !await store.modelFile.exists());

    // ---- 2. 真实导入 + 重复点击（并发） --------------------------------
    final Future<ModelImportResult> first =
        controller.importFrom(source, availableBytes: null);
    final ModelImportResult duplicate = await controller.importFrom(
      source,
      availableBytes: null,
    );
    final ModelImportResult imported = await first;
    _record('import', <String, Object?>{
      'outcome': imported.outcome.name,
      'duplicateOutcome': duplicate.outcome.name,
      'bytes': await store.modelFile.exists() ? await store.modelFile.length() : 0,
      'stage': controller.status.stage.name,
      'fileChecked': controller.status.fileChecked,
      'engineLoaded': controller.status.engineLoaded,
      'usable': controller.status.usable,
    }, ok: imported.success && duplicate.outcome == ModelImportOutcome.busy);

    // 关键断言：文件检查通过，但**不算可用**。
    _record('stage_after_import', <String, Object?>{
      'stage': controller.status.stage.name,
      'usable': controller.status.usable,
      'label': controller.status.label,
    }, ok: controller.status.stage == LocalModelStage.fileOk &&
        controller.status.usable == false);

    // ---- 3. 加载引擎 ---------------------------------------------------
    final int rssBeforeLoad = _rssKb() ?? -1;
    final EngineLoadResult load = await controller.loadEngine(contextLength: 2048);
    final int rssAfterLoad = _rssKb() ?? -1;
    _record('load', <String, Object?>{
      'success': load.success,
      'millis': load.millis,
      'contextLength': load.contextLength,
      'failure': load.failure,
      'rssBeforeKb': rssBeforeLoad,
      'rssAfterKb': rssAfterLoad,
      'rssDeltaKb': rssAfterLoad > 0 && rssBeforeLoad > 0
          ? rssAfterLoad - rssBeforeLoad
          : null,
      'stage': controller.status.stage.name,
      'usable': controller.status.usable,
    }, ok: load.success && controller.status.usable == false);
    if (!load.success) {
      return;
    }

    // ---- 4. 合成推理 + 主 isolate 心跳 --------------------------------
    // 心跳能证明"推理期间 Dart 事件循环没被堵住"：如果推理占着 UI 线程，
    // 50 ms 的定时器会大面积丢掉。
    final Stopwatch t1 = Stopwatch()..start();
    int ticks = 0;
    final Timer heartbeat =
        Timer.periodic(const Duration(milliseconds: 50), (Timer _) => ticks++);
    final GenerateResult firstOut = await controller.runSmokeTest();
    t1.stop();
    heartbeat.cancel();
    final int expectedTicks = t1.elapsedMilliseconds ~/ 50;
    _record('smoke_generate', <String, Object?>{
      'millis': t1.elapsedMilliseconds,
      'text': firstOut.text,
      'chars': firstOut.text.length,
      'promptTokens': firstOut.promptTokens,
      'completionTokens': firstOut.completionTokens,
      'error': firstOut.error,
      'heartbeatTicks': ticks,
      'heartbeatExpected': expectedTicks,
      'isolateBlocked': expectedTicks > 0 && ticks < expectedTicks ~/ 2,
      'stage': controller.status.stage.name,
      'usable': controller.status.usable,
    }, ok: !firstOut.failed && firstOut.completionTokens > 0);

    // ---- 5. 长生成中途停止 ---------------------------------------------
    final Stopwatch t2 = Stopwatch()..start();
    final Future<GenerateResult> pending = engine.generate(
      const <ChatTurn>[
        ChatTurn.user('请用三句话介绍待办清单的作用。'),
      ],
      const GenerateOptions(maxTokens: 160, temperature: 0),
    );
    await Future<void>.delayed(const Duration(milliseconds: 900));
    final Stopwatch stopWatch = Stopwatch()..start();
    await engine.stopGeneration();
    final GenerateResult stopped = await pending;
    stopWatch.stop();
    t2.stop();
    _record('stop_mid_generation', <String, Object?>{
      'stoppedFlag': stopped.stopped,
      'completionTokens': stopped.completionTokens,
      'charsBeforeStop': stopped.text.length,
      'totalMillis': t2.elapsedMilliseconds,
      'stopLatencyMillis': stopWatch.elapsedMilliseconds,
      'error': stopped.error,
    }, ok: stopped.stopped);

    // ---- 6. 卸载：内存要真的降 ------------------------------------------
    final int rssBeforeUnload = _rssKb() ?? -1;
    await controller.unload();
    // 给 malloc 一点时间把页还回去；不 sleep 的话这个数字没意义。
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final int rssAfterUnload = _rssKb() ?? -1;
    _record('unload', <String, Object?>{
      'engineLoaded': engine.isLoaded,
      'stage': controller.status.stage.name,
      'rssBeforeKb': rssBeforeUnload,
      'rssAfterKb': rssAfterUnload,
      'rssDropKb': rssBeforeUnload > 0 && rssAfterUnload > 0
          ? rssBeforeUnload - rssAfterUnload
          : null,
    }, ok: !engine.isLoaded);

    // ---- 7. 同进程内重复加载 --------------------------------------------
    final EngineLoadResult reload = await controller.loadEngine(contextLength: 2048);
    _record('reload', <String, Object?>{
      'success': reload.success,
      'millis': reload.millis,
      'failure': reload.failure,
      'stage': controller.status.stage.name,
    }, ok: reload.success);
    if (reload.success) {
      final GenerateResult again = await engine.generate(
        const <ChatTurn>[ChatTurn.user('嗯')],
        // 给足 24 个 token：Qwen3.5 会先吐 <think> 段，预算太小会被
        // 思考段吃光，看起来像"模型没输出"（实测 8 个 token 就是空的）。
        const GenerateOptions(maxTokens: 24, temperature: 0),
      );
      _record('reload_generate', <String, Object?>{
        'text': again.text,
        'completionTokens': again.completionTokens,
        'error': again.error,
      }, ok: !again.failed);

      // ---- 7b. 应用进入后台时推理继续吗 ---------------------------------
      // 这里只负责"开始并报告结果"，按键由外部脚本根据
      // PROBE_BG_BEGIN 这条标记去按 HOME —— Dart 没法自己按。
      debugPrint('PROBE_BG_BEGIN');
      final Stopwatch bg = Stopwatch()..start();
      final GenerateResult background = await engine.generate(
        const <ChatTurn>[
          ChatTurn.user('请用五句话说明待办清单的好处。'),
        ],
        const GenerateOptions(maxTokens: 200, temperature: 0),
      );
      bg.stop();
      _record('background_generation', <String, Object?>{
        'millis': bg.elapsedMilliseconds,
        'completionTokens': background.completionTokens,
        'chars': background.text.length,
        'stopped': background.stopped,
        'error': background.error,
      }, ok: !background.failed && background.completionTokens > 0);

      await controller.unload();
    }

    // ---- 8. 坏文件不能顶掉已有模型 --------------------------------------
    final File badTemp = File('${store.modelFile.parent.path}/model.importing.part');
    await badTemp.writeAsBytes(utf8.encode('not a gguf at all'), flush: true);
    final int before = await store.modelFile.length();
    final ModelImportResult bad = await store.adoptPrepared(
      displayName: 'bad.gguf',
      availableBytes: null,
    );
    final int after = await store.modelFile.exists() ? await store.modelFile.length() : -1;
    _record('reject_bad_import', <String, Object?>{
      'outcome': bad.outcome.name,
      'message': bad.message,
      'sizeBefore': before,
      'sizeAfter': after,
      'oldModelKept': before == after && after > 0,
    }, ok: !bad.success && before == after && after > 0);
  } catch (error, stack) {
    _record('uncaught', <String, Object?>{
      'error': '$error',
      'stack': '$stack'.split('\n').take(6).join('\n'),
    }, ok: false);
  } finally {
    await _finish(probeDir, all);
  }
}

Future<void> _finish(Directory probeDir, Stopwatch all) async {
  all.stop();
  final Map<String, Object?> report = <String, Object?>{
    'generatedAt': DateTime.now().toIso8601String(),
    'totalMillis': all.elapsedMilliseconds,
    'platform': Platform.operatingSystemVersion,
    'rssKbFinal': _rssKb(),
    'allOk': _steps.every((_Step s) => s.ok),
    'steps': <Map<String, Object?>>[
      for (final _Step s in _steps)
        <String, Object?>{'name': s.name, 'ok': s.ok, 'data': s.data},
    ],
  };
  final File out = File('${probeDir.path}/probe_result.json');
  try {
    await out.writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true,
    );
    debugPrint('PROBE_DONE ${out.path}');
  } on FileSystemException catch (error) {
    // 写不出结果文件时至少把结论留在 logcat，不能让整轮白跑。
    debugPrint('PROBE_DONE_WRITE_FAILED $error');
    debugPrint('PROBE_REPORT ${jsonEncode(report)}');
  }
  _revision.value++;
}
