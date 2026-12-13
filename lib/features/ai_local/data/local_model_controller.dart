import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/gguf_metadata.dart';
import '../domain/local_inference.dart';
import '../domain/local_model_status.dart';
import 'local_model_store.dart';

/// 「加载 + 验证」一次做完的结果。
///
/// 分三个字段而不是一个 bool：加载失败、加载成功但推理不通、两级都过，
/// 是三种不同的用户处境，提示语不能混。
class ModelPrepareResult {
  const ModelPrepareResult({
    required this.loaded,
    required this.verified,
    this.failure,
    this.smokeText,
    this.smokeMillis = 0,
  });

  final bool loaded;
  final bool verified;
  final String? failure;

  /// 验证推理的输出原文（界面留痕用，不参与判定）。
  final String? smokeText;
  final int smokeMillis;

  bool get usable => loaded && verified;
}

/// 把"文件 → 检查 → 加载 → 推理"四步串起来，并且**只在对应事件真的发生之后**
/// 才推进状态。
///
/// 为什么要有这一层：`LocalModelStore` 只管文件，`LocalInferenceEngine` 只管
/// 引擎，两者都能各自"成功"，但"文件是合法 GGUF"和"这个模型能在这台手机上
/// 推理"之间隔着一次真实的加载和一次真实的解码。中间任何一层失败，界面都
/// 不该显示"可用"。
class LocalModelController extends ChangeNotifier {
  LocalModelController({
    required this.store,
    required this.engine,
  });

  final LocalModelStore store;
  final LocalInferenceEngine engine;

  LocalModelStatus _status = const LocalModelStatus();
  bool _disposed = false;
  bool _initializedOnce = false;

  /// 正在进行的「加载 + 验证」。页面和助手可能同时触发恢复，
  /// 不合并就会对同一个模型起两次原生加载。
  Future<ModelPrepareResult>? _preparing;

  /// 正在进行的验证推理。两个页面同时回前台时，不该对同一个引擎并发
  /// 两次 generate——原生单线程池会把第二次排到后面，白白多等一轮。
  Future<GenerateResult>? _verifying;

  LocalModelStatus get status => _status;

  /// 是否已经做过一次冷启动检查。
  bool get initialized => _initializedOnce;

  /// 只做一次的冷启动检查。
  ///
  /// 页面反复进出时**不能**重复调 [initialize]：那个方法只复核文件，
  /// 会把 `engineLoaded` 打回 false，界面就表现成"模型被悄悄卸载了"，
  /// 而实际上引擎还在内存里跑。
  Future<void> initializeOnce() async {
    if (_initializedOnce) {
      return;
    }
    _initializedOnce = true;
    try {
      await initialize();
    } on MissingPluginException {
      // 平台没有存储目录能力（桌面 / 单元测试环境）。这不算"模型坏了"，
      // 保持"未导入"即可——把它报成失败会让测试环境里整个面板变红，
      // 而用户在这类平台上本来就导入不了模型。
      _set(const LocalModelStatus());
    } catch (error) {
      // 真机上读不到私有目录是异常情况：要落到"失败"而不是抛给框架，
      // 这个调用点在页面 initState 里，抛出去就是一次崩溃。
      _set(LocalModelStatus(failure: '读不到模型目录：$error'));
    }
  }

  @visibleForTesting
  void resetInitializedForTest() {
    _initializedOnce = false;
  }

  /// 启动时读记录并复核一次文件头（真实模型 5–9 ms，代价可以接受）。
  ///
  /// 复核的意义：上次能导入不代表这次文件还在、还完整（用户可能清了数据、
  /// 存储可能写坏）。**复核通过也只到 [LocalModelStage.fileOk]。**
  Future<void> initialize() async {
    await store.initialize();
    if (!store.hasModel) {
      _set(const LocalModelStatus());
      return;
    }
    await _recheckFile();
  }

  Future<void> _recheckFile() async {
    final File file = store.modelFile;
    if (!await file.exists()) {
      _set(const LocalModelStatus());
      return;
    }
    try {
      final GgufMetadata meta = await GgufReader.readFile(file);
      _set(LocalModelStatus(
        filePresent: true,
        fileChecked: true,
        contextLength: meta.contextLength ?? 0,
        // 复核文件时**不能**顺手把"已加载"抹掉：如果原生引擎此刻正握着
        // 这个模型，界面写成"还没加载"就是另一个方向的谎。冷启动时
        // engine.isLoaded 本来就是 false，所以这里不会凭空造出"已加载"。
        engineLoaded: engine.isLoaded,
        inferenceVerified: engine.isLoaded && _status.inferenceVerified,
        loadMillis: engine.isLoaded ? _status.loadMillis : 0,
      ));
    } on GgufFormatException catch (error) {
      _set(LocalModelStatus(
        filePresent: true,
        fileChecked: false,
        failure: '模型文件检查未通过：${error.message}',
      ));
    } on FileSystemException catch (error) {
      _set(LocalModelStatus(
        filePresent: false,
        fileChecked: false,
        failure: '读不到模型文件：${error.osError?.message ?? error.message}',
      ));
    }
  }

  /// 加载引擎。只有原生层返回"加载成功"才会进入 engineReady。
  Future<EngineLoadResult> loadEngine({int contextLength = 4096}) async {
    if (!_status.fileChecked) {
      return const EngineLoadResult.failure('模型文件还没通过检查，不能加载');
    }
    _set(_status.copyWith(
      loading: true,
      clearFailure: true,
      // 每次重新加载都要重新验证推理：上一个模型跑通不代表这一个能跑。
      inferenceVerified: false,
    ));
    final EngineLoadResult result = await engine.load(
      store.modelFile,
      contextLength: contextLength,
    );
    if (!result.success) {
      store.markFailed(result.failure ?? '模型加载失败');
      _set(_status.copyWith(
        loading: false,
        engineLoaded: false,
        inferenceVerified: false,
        failure: result.failure ?? '模型加载失败',
      ));
      return result;
    }
    await store.markReady();
    _set(_status.copyWith(
      loading: false,
      engineLoaded: true,
      inferenceVerified: false,
      contextLength: result.contextLength,
      loadMillis: result.millis,
      clearFailure: true,
    ));
    return result;
  }

  /// 合成一次极小推理，把状态从"已加载"推到"已验证"。
  ///
  /// 这一步是**唯一**允许把 [LocalModelStatus.usable] 变成 true 的入口。
  /// 用固定输入、固定低温、限死 token 数：它验证的是"能不能解码"，
  /// 不评审回答质量。
  Future<GenerateResult> runSmokeTest() {
    final Future<GenerateResult>? running = _verifying;
    if (running != null) {
      return running;
    }
    final Future<GenerateResult> task = _runSmokeTest();
    _verifying = task;
    return task.whenComplete(() {
      if (identical(_verifying, task)) {
        _verifying = null;
      }
    });
  }

  Future<GenerateResult> _runSmokeTest() async {
    if (!_status.engineLoaded) {
      return const GenerateResult.failure('引擎还没加载，无法验证');
    }
    final GenerateResult result = await engine.generate(
      const <ChatTurn>[
        ChatTurn.user('你好，请只回复"收到"。'),
      ],
      const GenerateOptions(maxTokens: 16, temperature: 0),
    );
    if (result.failed || result.completionTokens <= 0) {
      _set(_status.copyWith(
        inferenceVerified: false,
        failure: result.error ?? '推理没有产出任何 token',
      ));
      return result;
    }
    _set(_status.copyWith(
      inferenceVerified: true,
      clearFailure: true,
      inferenceMillis: result.millis,
    ));
    return result;
  }

  /// 加载模型并**当场跑通一次验证推理**。
  ///
  /// 「加载成功」和「能推理」是两件事，但用户点「加载模型」时想要的是
  /// 后者。旧实现只做到前者：页面徽标写「已加载」，助手却因为没验证过而
  /// 静默退回演示模式（真机 P7 就是这么复现的）。
  ///
  /// 这里不伪造状态：验证推理是**真的跑一次**，不通就如实返回 verified=false。
  Future<ModelPrepareResult> loadAndVerify({int contextLength = 4096}) {
    final Future<ModelPrepareResult>? running = _preparing;
    if (running != null) {
      return running;
    }
    final Future<ModelPrepareResult> task =
        _loadAndVerify(contextLength: contextLength);
    _preparing = task;
    return task.whenComplete(() {
      if (identical(_preparing, task)) {
        _preparing = null;
      }
    });
  }

  Future<ModelPrepareResult> _loadAndVerify({required int contextLength}) async {
    final EngineLoadResult load = await loadEngine(contextLength: contextLength);
    if (!load.success) {
      return ModelPrepareResult(
        loaded: false,
        verified: false,
        failure: load.failure ?? '模型加载失败',
      );
    }
    final GenerateResult smoke = await runSmokeTest();
    if (smoke.failed || smoke.completionTokens <= 0) {
      return ModelPrepareResult(
        loaded: true,
        verified: false,
        failure: smoke.error ?? '模型已加载，但测试推理没有产出任何内容',
        smokeText: smoke.text.trim().isEmpty ? null : smoke.text.trim(),
        smokeMillis: smoke.millis,
      );
    }
    return ModelPrepareResult(
      loaded: true,
      verified: true,
      smokeText: smoke.text.trim().isEmpty ? null : smoke.text.trim(),
      smokeMillis: smoke.millis,
    );
  }

  /// 与原生层对账：原生引擎可能已经随 Activity 销毁被释放，
  /// 而 Dart 侧还停在「已加载」；也可能反过来。
  ///
  /// 返回**对账后**模型是否可用。对账过程中如果发现"原生加载着但没验证"，
  /// 会补跑一次验证——这是唯一能证明它此刻真能推理的证据。
  Future<bool> resyncWithEngine() async {
    if (!_initializedOnce) {
      await initializeOnce();
    }
    if (!_status.fileChecked) {
      return false;
    }
    final bool nativeLoaded = await engine.refreshStatus();
    if (!nativeLoaded) {
      if (_status.engineLoaded) {
        // 原生不在了：如实退回「文件已检查」，不保留"已加载"的假象，
        // 更不能让助手拿一个空引擎去推理。
        await _recheckFile();
      }
      return false;
    }
    if (!_status.engineLoaded) {
      // 原生还活着（页面/引擎重建）：状态跟上，但**不**顺手说已验证。
      _set(_status.copyWith(engineLoaded: true, clearFailure: true));
    }
    if (!_status.inferenceVerified) {
      final GenerateResult smoke = await runSmokeTest();
      return !(smoke.failed || smoke.completionTokens <= 0);
    }
    return true;
  }

  /// 把上次"留在内存里"的模型恢复回来。
  ///
  /// 判定依据是 [LocalModelStore.wantsLoaded]：加载成功时置真、用户按下
  /// 「卸载」时置假。进程被系统回收后再打开助手，正是靠它决定要不要
  /// 自动加载——不是"有文件就偷偷吃 600 MB"。
  Future<bool> restoreIfNeeded() async {
    if (!_initializedOnce) {
      await initializeOnce();
    }
    if (engine.isLoaded && _status.usable) {
      return true;
    }
    if (!store.wantsLoaded) {
      return false;
    }
    if (!_status.fileChecked) {
      await initialize();
      if (!_status.fileChecked) {
        return false;
      }
    }
    if (engine.isLoaded) {
      final bool synced = await resyncWithEngine();
      if (synced) {
        return true;
      }
      if (engine.isLoaded) {
        // 引擎在、但验证不过：这是真实的"不可用"，不要反复重载。
        return false;
      }
      // 原生已经释放（对账时发现）：走到下面重新加载。
    }
    final ModelPrepareResult result = await loadAndVerify();
    return result.usable;
  }

  /// 卸载。文件保留，状态退回 fileOk。
  /// 退回去时要**重新读一次文件**，而不是只把 `engineLoaded` 置 false：
  /// 那样会留下上一次的加载耗时和加载窗口，界面就成了
  /// 「引擎加载成功 · 耗时 1615 ms（未勾选）」这种自相矛盾的样子，
  /// 上下文那行还会把加载时的 4096 当成"文件声明值"报出来。
  Future<void> unload() async {
    await engine.unload();
    await store.markUnloaded();
    if (!engine.isLoaded) {
      await _recheckFile();
    }
  }

  /// 导入新模型。**替换文件前必须先卸引擎**：
  /// 引擎 mmap 着旧文件，一边推理一边换掉目标文件，轻则读到旧权重、
  /// 重则在部分设备上直接崩。
  Future<ModelImportResult> importFrom(
    File source, {
    required int? availableBytes,
    void Function()? onBeforeCopy,
  }) async {
    await _ensureUnloadedForReplace();
    _set(_status.copyWith(importing: true, clearFailure: true));
    onBeforeCopy?.call();
    final ModelImportResult result = await store.importModel(
      source,
      availableBytes: availableBytes,
    );
    await _afterImport(result);
    return result;
  }

  /// 原生选择器已把文件流式写进临时路径，这里只做校验与落地。
  Future<ModelImportResult> adoptPrepared({
    required String displayName,
    required int? availableBytes,
    void Function()? onBeforeCopy,
  }) async {
    await _ensureUnloadedForReplace();
    _set(_status.copyWith(importing: true, clearFailure: true));
    onBeforeCopy?.call();
    final ModelImportResult result = await store.adoptPrepared(
      displayName: displayName,
      availableBytes: availableBytes,
    );
    await _afterImport(result);
    return result;
  }

  Future<void> _afterImport(ModelImportResult result) async {
    if (!result.success) {
      // 导入失败但旧模型还在：状态要退回"文件通过检查"，而不是"失败"。
      final bool stillThere = await store.modelFile.exists();
      if (stillThere && store.record != null) {
        await _recheckFile();
        if (result.message != null) {
          _set(_status.copyWith(failure: result.message));
        }
      } else {
        _set(LocalModelStatus(
          filePresent: false,
          importing: false,
          failure: result.message ?? '导入失败',
        ));
      }
      return;
    }
    await _recheckFile();
  }

  /// 删除模型（含备份文件）。
  Future<void> deleteModel() async {
    await _ensureUnloadedForReplace();
    await store.deleteModel();
    _set(const LocalModelStatus());
  }

  Future<void> _ensureUnloadedForReplace() async {
    if (engine.isLoaded) {
      await engine.unload();
    }
    if (store.phase == LocalModelPhase.ready) {
      await store.markUnloaded();
    }
    _set(_status.copyWith(
      engineLoaded: false,
      inferenceVerified: false,
      // 换模型期间也不该继续显示上一次的加载耗时。
      loadMillis: 0,
    ));
  }

  void cancelImport() => store.cancelImport();

  /// 给界面一点进展反馈：把 store 的导入进度映射进来。
  void syncProgress() {
    if (store.isImporting || store.phase == LocalModelPhase.importing) {
      _set(_status.copyWith(importing: true));
    }
  }

  /// 引擎是否真的可用（原生确认过）。
  bool get engineLoaded => engine.isLoaded;

  void _set(LocalModelStatus next) {
    _status = next;
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    // 退出页面时把模型吐出来。这里不 await：dispose 是同步的，
    // 而原生卸载是异步的；引擎自己会保证卸载在生成结束后执行。
    engine.unload();
    super.dispose();
  }
}
