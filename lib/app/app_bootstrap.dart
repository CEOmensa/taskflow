/// 应用启动编排（项目二，P1–P3）。
///
/// ## 为什么单独一个文件
///
/// 启动顺序是有硬约束的，散在 `main.dart` 里迟早被人调换：
///
/// ```
/// 1. 取数据库口令（Keystore 解包，失败就停在这里）
/// 2. 打开加密数据库（失败就停在这里，绝不删库重建）
/// 3. 建仓储
/// 4. 从数据库加载安排与设置
/// 5. runApp
/// ```
///
/// 任何一步失败，都进入"明确的错误页"，而不是带着半截状态启动——
/// 半截状态最典型的后果是：页面显示空清单，用户以为数据丢了，
/// 然后又在空库上建了一堆新任务，覆盖了真正的数据文件。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/utils/app_clock.dart';
import '../data/attachments/attachment_picker.dart';
import '../data/attachments/attachment_service.dart';
import '../data/local/app_database.dart';
import '../data/models/persistence_models.dart';
import '../data/notifications/notification_gateway.dart';
import '../data/notifications/notification_ingest.dart';
import '../data/notifications/notification_review_repository.dart';
import '../data/notifications/notification_wake_coordinator.dart';
import '../data/repositories/repositories.dart';
import '../data/repositories/sqlite_repositories.dart';
import '../data/security/database_key_manager.dart';
import '../shared/data/arrangement_store.dart';
import '../features/ai_takeover/data/ai_takeover_store.dart';
import '../features/ai_cloud/data/cloud_model_store.dart';
import 'app.dart';
import 'database_error_app.dart';

/// 启动成功后交给 UI 的服务集合。
class AppServices {
  const AppServices({
    required this.database,
    required this.context,
    required this.arrangements,
    required this.messages,
    required this.attachments,
    required this.attachmentFiles,
    required this.settings,
    required this.logs,
    required this.notificationReceipts,
    required this.notificationIngest,
  });

  final AppDatabase database;
  final SqliteDatabaseContext context;
  final ArrangementRepository arrangements;
  final MessageRepository messages;
  final AttachmentRepository attachments;

  /// 附件的文件层（加解密 + 落盘 + 孤儿清理）。P4b 的界面从这里取。
  final AttachmentService attachmentFiles;

  final SettingsRepository settings;
  final OperationLogRepository logs;

  /// 通知去重回执（项目五）。界面不需要它，留给诊断与测试。
  final NotificationReceiptRepository notificationReceipts;

  /// 通知收取编排（项目五）。消息页与通知设置页会主动调它。
  final NotificationIngest notificationIngest;
}

/// 启动结果。
sealed class AppStartup {
  const AppStartup();
}

class AppReady extends AppStartup {
  const AppReady(this.services);
  final AppServices services;
}

class AppFailed extends AppStartup {
  const AppFailed(this.failure);
  final DatabaseOpenFailure failure;
}

class AppBootstrap {
  const AppBootstrap._();

  /// 执行启动流程。**不抛异常**：所有失败都翻译成 [AppFailed]。
  static Future<AppStartup> start({
    DatabaseKeyManager? keyManager,
    AppDatabase Function(String password)? openDatabase,
  }) async {
    try {
      final DatabaseKeyManager manager = keyManager ?? DatabaseKeyManager();
      final String password = await manager.obtainDatabasePassword();

      final AppDatabase database = openDatabase != null
          ? openDatabase(password)
          : await AppDatabase.open(password: password);

      final SqliteDatabaseContext context = SqliteDatabaseContext(database.db);
      final SqliteArrangementRepository arrangementRepository =
          SqliteArrangementRepository(context);
      final SqliteAttachmentRepository attachmentRepository =
          SqliteAttachmentRepository(context);
      final SqliteSettingsRepository settingsRepository =
          SqliteSettingsRepository(context);
      final SqliteOperationLogRepository logRepository =
          SqliteOperationLogRepository(context);
      final SqliteNotificationReceiptRepository receiptRepository =
          SqliteNotificationReceiptRepository(context);

      // 附件的文件层。构造本身不碰磁盘，真正的读写发生在第一次用时。
      final AttachmentService attachmentService = AttachmentService(
        repository: attachmentRepository,
      );

      await ArrangementStore.instance.loadFromRepository(
        arrangementRepository,
      );

      await AiTakeoverStore.instance.attachSettings(settingsRepository);
      await CloudModelStore.instance.attach(settingsRepository);

      // 回收站过期清理（V2.7 B2 的既有行为，数据落库后照样要做）。
      // 放在加载之后：清理的是库里真实存在的记录，不是内存里的种子。
      // v4 起必须 await：先让永久删除在库里写下附件孤儿痕迹，再做下面的
      // 附件对账，避免"清理还没开始，密文先被扫掉"的竞态。
      await ArrangementStore.instance.purgeExpired();

      // 通知收取（项目五）。
      //
      // 原生侧的 [NotificationSpool] 在 Flutter 不运行时也会把系统通知
      // 加密暂存起来。这里把它们取回来、去重、经 ArrangementStore 落库。
      //
      // **失败不阻断启动**：通知是增量能力，取不回来最多是后续再看，
      // 绝不能因为一条通知读不出来就让用户进不了清单。
      final NotificationIngest ingest = NotificationIngest.attach(
        gateway: PlatformNotificationListenerGateway(),
        receipts: receiptRepository,
        reviewRepository: SqliteNotificationReviewRepository(database.db),
      );
      NotificationWakeCoordinator(ingest).attach();
      try {
        await ingest.pull();
      } catch (error) {
        if (kDebugMode) {
          // 只打类型：异常 message 可能带原生的路径或包名。
          debugPrint('通知收取失败：${error.runtimeType}');
        }
      }

      // Existing pending messages and later committed additions are handled
      // independently of the currently open page.
      AiTakeoverStore.instance.startMonitoring();

      // 附件一致性收尾（P4a），两步都要，顺序不能反：
      //
      // 1. **对账**：附件行指向的安排若已不存在，这行就是孤儿（外键是
      //    ON DELETE SET NULL，删安排不会删附件行），连行带密文删掉。
      // 2. **扫文件**：剩下的"有文件没记录"由扫目录兜底。
      //
      // 这样"删安排忘了删图片"不会留下永久垃圾——不依赖任何调用方自律。
      // 两步失败都不影响启动：它们清理的是无用数据，不该阻断任何事。
      AttachmentService.attachRuntime(attachmentService);

      // 选图临时缓存（P4b）：应用自己产生、自己清。
      //
      // 选图后原生层会在 `cacheDir/p4b-pick/` 留一份明文拷贝，正常流程里
      // 导入完就删；崩溃或被强杀时可能漏删。这里兜底扫一次，**只删超过
      // 1 小时**的（用户可能正停在选图界面上）。失败不影响启动。
      try {
        await PlatformAttachmentPicker().sweepCache();
      } catch (error) {
        if (kDebugMode) {
          debugPrint('选图缓存清理失败：${error.runtimeType}');
        }
      }
      try {
        final AttachmentCleanupReport reconciled = await attachmentService
            .reconcileOrphans(
              arrangementExists: (String id) async =>
                  await arrangementRepository.findById(id) != null,
            );
        final AttachmentCleanupReport swept = await attachmentService
            .purgeOrphans();

        if (reconciled.rowsRemoved > 0 || swept.filesRemoved > 0) {
          await logRepository.append(
            OperationLogEntry(
              entityType: 'attachment',
              entityId: 'orphan',
              action: 'swept',
              // 只记数量，不记路径（路径可能带用户目录结构）。
              detail:
                  '对账删除附件 ${reconciled.rowsRemoved} 条，'
                  '清理无引用文件 ${swept.filesRemoved} 个',
              createdAt: AppClock.now(),
            ),
          );
        }
        if (!reconciled.complete || !swept.complete) {
          // 删不掉的文件不是"清理完成"：留着下次再试，并留下痕迹。
          await logRepository.append(
            OperationLogEntry(
              entityType: 'attachment',
              entityId: 'orphan',
              action: 'cleanup_pending',
              detail:
                  '待清理文件 ${reconciled.pendingFiles.length + swept.pendingFiles.length} 个',
              createdAt: AppClock.now(),
            ),
          );
        }
      } catch (error) {
        if (kDebugMode) {
          debugPrint('附件清理失败：${error.runtimeType}');
        }
      }

      return AppReady(
        AppServices(
          database: database,
          context: context,
          arrangements: arrangementRepository,
          messages: arrangementRepository,
          attachments: attachmentRepository,
          attachmentFiles: attachmentService,
          settings: settingsRepository,
          logs: logRepository,
          notificationReceipts: receiptRepository,
          notificationIngest: ingest,
        ),
      );
    } on DatabaseOpenFailure catch (failure) {
      return AppFailed(failure);
    } catch (error) {
      // 兜底：不让"未预料的异常"变成白屏。
      // 这里刻意不打印异常 message——可能有路径或 SQL 片段。
      if (kDebugMode) {
        debugPrint('启动失败：${error.runtimeType}');
      }
      return AppFailed(
        DatabaseOpenFailure(
          DatabaseOpenReason.io,
          '应用启动时遇到问题，本地数据未被修改。请重启应用；'
          '若反复出现，请保留应用数据并反馈问题。',
          technicalDetail: error.runtimeType.toString(),
        ),
      );
    }
  }

  /// 启动并把结果交给 Flutter。
  ///
  /// 成功 → 正常界面；失败 → 数据库错误页（带"重试"，不会自动删库）。
  static Future<void> boot() async {
    final AppStartup startup = await start();
    switch (startup) {
      case AppReady():
        _registerFlushOnPause();
        runApp(const TaskFlowApp());
      case AppFailed(:final failure):
        runApp(DatabaseErrorApp(failure: failure, onRetry: retryAndBoot));
    }
  }

  /// 错误页上的"重试"。
  ///
  /// 成功就换上正常界面并返回 `null`；仍失败则把新的失败原因交回页面。
  static Future<DatabaseOpenFailure?> retryAndBoot() async {
    final AppStartup startup = await start();
    switch (startup) {
      case AppReady():
        _registerFlushOnPause();
        runApp(const TaskFlowApp());
        return null;
      case AppFailed(:final failure):
        return failure;
    }
  }

  static bool _lifecycleObserverRegistered = false;

  /// 应用进入后台/被回收前，把写队列排空。
  ///
  /// write-behind 的唯一软肋是"进程被杀时最后几条写还在队列里"。
  /// 生命周期回调把这个窗口压到最小。
  static void _registerFlushOnPause() {
    if (_lifecycleObserverRegistered) {
      return;
    }
    _lifecycleObserverRegistered = true;
    WidgetsBinding.instance.addObserver(_FlushOnPauseObserver());
  }
}

class _FlushOnPauseObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(ArrangementStore.instance.flush());
    }
    if (state == AppLifecycleState.resumed) {
      // 回到前台时把通知队列收一遍（项目五）：用户很可能刚从微信切回来，
      // 而切走的这段时间里原生侧一直在往队列里写。
      //
      // 这里**不再判权限**：没有权限时队列本来就是空的，多查一次反而
      // 让"切回前台"多一次原生往返。
      unawaited(_pullNotifications());
    }
  }

  Future<void> _pullNotifications() async {
    final NotificationIngest? ingest = NotificationIngest.instance;
    if (ingest == null) {
      return;
    }
    try {
      await ingest.pull();
      AiTakeoverStore.instance.retryPending();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('回到前台收取通知失败：${error.runtimeType}');
      }
    }
  }
}
