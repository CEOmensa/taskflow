import 'package:flutter/foundation.dart';

import '../../core/utils/app_clock.dart';
import '../../data/models/notification_receipt.dart';
import '../../data/models/persistence_models.dart';
import '../../data/repositories/repositories.dart';
import '../../features/calendar/data/demo_calendar_seed.dart';
import '../../features/inbox/mock/inbox_mock_data.dart';
import '../../features/tasks/mock/tasks_mock_data.dart';
import '../models/arrangement.dart';
import '../models/inbox_message.dart';
import '../models/message_line.dart';
import '../models/task_item.dart';
import 'write_failure.dart';

export 'write_failure.dart';

/// 撤销编辑的结果（V2.9.8）。
///
/// - [done]：基线未被后续改动覆盖，已安全恢复；
/// - [conflict]：编辑保存之后又有别的改动，**没有写任何东西**，不能提示成功；
/// - [missing]：记录已删除或不存在，不复活、不新建。
enum UndoResult { done, conflict, missing }

/// 编辑保存的结果（V2.9.9）。
///
/// - [saved]：面板打开时的基线与写入前的最新状态一致，已经落库；
/// - [conflict]：编辑期间有别的入口改过这条记录，**一个字节都没写**，
///   用户的面板内容也不会被当成新值覆盖进去；
/// - [missing]：记录已删除或不是 active，不新建、不复活。
enum EditSaveResult { saved, conflict, missing }

/// 批量操作的结果（项目三）。
///
/// 批量操作在**一个事务**里完成，不会出现"列表说成功、库里只写了一半"：
/// 提交成功才有 [succeeded] 条真正生效；提交失败整体回滚，[succeeded]=0。
///
/// - [requested]：本次请求处理的 id 数量（含跳过项）；
/// - [succeeded]：实际写入的条数（完成的记录数，或移入回收站的记录数）；
/// - [skipped]：因为"已经是目标状态 / 记录不存在 / 不在有效态"而跳过的条数。
///   跳过不是失败——例如批量完成时某条已经是已完成，保持原样、不重复写入。
///
/// 这个类型只描述**成功提交**的结果。写库失败走 [LocalWriteException]，
/// 不返回一个"部分成功"的对象——那是指令明令禁止的假成功。
class BatchResult {
  const BatchResult({
    required this.succeeded,
    required this.skipped,
    required this.requested,
  });

  final int succeeded;
  final int skipped;
  final int requested;

  @override
  String toString() =>
      'BatchResult(requested: $requested, succeeded: $succeeded, skipped: $skipped)';
}

/// **全应用唯一的可写数据源**（V2.7，决策 56 / 用户 B1 指令第 2 条）。
///
/// ## 为什么要有它
///
/// V2.1–V2.6 有四个地方各存一份"安排"：`DemoTaskStore`（清单）、
/// `DemoCalendarStore`（日历独立事件 + 任务投影）、`DemoInboxStore`（消息）
/// 、以及页面里的临时覆盖表。于是每一版都在修同一类 bug：
/// 「日历上挪到 9:00，清单里还写着 10:00」。
///
/// 现在只有一份 `List<Arrangement>`。清单、概览、日历、消息
/// **全都从它读、全都写回它**，没有第二份列表，也没有第二套通知。
///
/// ## 三条约定
///
/// 1. 消息派生的记录 `messageId != null`；手动安排 `messageId == null`。
///    消息域查询一律以 `messageId != null` 为准，**不能只看 `messageState`**。
/// 2. 同一 `messageId` 同时最多一条 `active` 安排（[convert] 是幂等的）。
/// 3. 所有写入都会 `notifyListeners()`；页面与适配器只能读，不能改字段。
///
/// ## 写入语义：write-through（V2.8 R1 修复，重要）
///
/// **每一个会改变用户数据的写方法都是 `Future`，并且「提交成功」才等于「成功」。**
///
/// 顺序是固定的三步，不能调换：
///
/// ```
/// 1. 在副本上算出「这次操作之后应该是怎样的」   ← 不碰 _items
/// 2. 一个事务里写：记录 + 操作日志 + 排序        ← 失败则整体回滚
/// 3. 提交成功后，才把副本换成 _items 并 notifyListeners
/// ```
///
/// ### 为什么不再用 write-behind
///
/// V2.8 内部验收时在模拟器上复现过一个高危缺陷：write-behind 模式下
/// 内存先改、界面先显示「已完成」，写库排进队列；进程在 250ms 内被
/// `am force-stop`，**界面说成功了，数据却没了**（69 次强杀，20/20 丢失）。
///
/// 那种设计里「成功」的含义是「内存改完了」，不是「数据存住了」。
/// 对本地数据库来说这个区别没有意义——本地写入本来就只需要几毫秒，
/// 省下来的那几毫秒换来的是「用户看到的成功可能是假的」。
///
/// ### 失败时会发生什么
///
/// - `_items` **一个字节都没动**（因为改的是副本），界面自然回到原状态；
/// - 抛 [LocalWriteException]，页面据此显示「本地保存失败」；
/// - **不吞异常**：没有 `catch` 之后静默返回成功的路径。
///
/// ### 业务门禁拒绝 ≠ 写入失败
///
/// 「消息在回收站不能转成清单」这类拒绝返回 `false` / `null`，不抛异常——
/// 那不是故障，是规则。两者必须分开，页面的文案才能不同。
class ArrangementStore extends ChangeNotifier {
  ArrangementStore._();

  static final ArrangementStore instance = ArrangementStore._();

  List<Arrangement>? _items;

  // ---------------------------------------------------------------------------
  // 持久化（项目二，P1；V2.8 R1 改为 write-through）
  // ---------------------------------------------------------------------------

  /// 持久化仓储。为 `null` 时是**纯内存模式**。
  ///
  /// 保留纯内存模式不是为了偷懒，而是为了两件事：
  /// 1. 业务规则测试（几百条）继续跑，不必每条都起一个数据库；
  /// 2. 数据库打不开时，应用仍能进入"只读演示"状态而不是白屏。
  ///
  /// **纯内存模式不是"另一套写入语义"**：它同样遵守「先算、再落、后发布」，
  /// 只是第二步（落库）没有库可落，直接成功。区别只在于它同步完成，
  /// 因为没有任何 I/O 可等。
  ArrangementRepository? _repository;

  /// 写队列。串行的不只是"落库"这一步，而是**整段**「算 → 落 → 发布」。
  ///
  /// 只串行落库是不够的：两次并发写如果各自在本地的副本上计算，
  /// 后提交的那次会带着"还没看到前一次"的快照，把前一次的改动覆盖掉。
  /// 串行整段之后，"读到的 _items" 与 "将要发布的 _items" 之间不会插进别人。
  ///
  /// ## 为什么是 `null` 而不是 `Future<void>.value()`
  ///
  /// Dart 的 `Future` 把自己「完成」时调度的回调投递给**它创建时所在的
  /// Zone**。如果这里直接初始化一个已完成的 Future，而单例又恰好是在
  /// 另一个 Zone 里第一次被访问（`flutter_test` 的 `setUp` 就跑在 FakeAsync
  /// 之外），那么之后在测试体（FakeAsync）里挂上去的 `.then` 会被投回
  /// 旧 Zone——`pump` 只排空假队列，真实 Zone 的微任务要等测试结束才轮到，
  /// 于是 `_pending` 永远是 true、写库永远不落地、界面永远停在"处理中"。
  ///
  /// 改成惰性创建：谁调用 [_serialize] 就在谁的 Zone 里现造一个
  /// 已完成的 Future。生产环境只有一个 Zone，行为完全不变。
  ///
  /// ## 这个缺陷的影响范围（不要夸大）
  ///
  /// **已复现的只有测试环境**：`flutter_test` 的 `setUp` 跑在 FakeAsync 之外，
  /// 与测试体分属不同 Zone，于是微任务被投回真实 Zone，`pump` 排空假队列时
  /// 谁也等不到——症状是"静默挂起"，不是报错。
  ///
  /// 正常运行时全应用共用一个根 Zone，不存在这种跨 Zone 投递，
  /// **没有证据表明普通用户实际遇到过这个卡死**。修它的价值在于：
  /// 把一个能让测试静默挂起的陷阱去掉，并让"写库失败"的界面行为可测；
  /// 不是说线上曾经因此出过故障。
  Future<void>? _tail;

  /// 正在提交中的记录 id（界面据此显示"处理中"并禁止重复点击）。
  final Set<String> _pending = <String>{};

  Object? _lastWriteError;

  /// 最近一次落库失败的原始错误；成功一次就清空。
  ///
  /// 页面**不要**拿它当业务错误弹窗：真正的失败信号是
  /// [LocalWriteException]，`await` 时就会抛出来。
  Object? get lastWriteError => _lastWriteError;

  /// 是否已接入数据库。
  bool get isPersistent => _repository != null;

  /// 这条记录是否正在提交（界面显示处理中 + 禁点）。
  bool isWriting(String id) => _pending.contains(id);

  /// 是否有任何在途写入（测试与调试用）。
  bool get hasPendingWrites => _pending.isNotEmpty;

  /// 接入数据库并从库中加载。
  ///
  /// [seedIfEmpty] 非空且库为空时，把它作为首次安装的演示数据写入。
  /// **只在库为空时写**：用户把数据删光了，下次启动不该又冒出一堆演示任务。
  Future<void> loadFromRepository(
    ArrangementRepository repository, {
    List<Arrangement>? seedIfEmpty,
  }) async {
    _repository = repository;
    final List<Arrangement> loaded = await repository.loadAll();
    if (loaded.isEmpty && seedIfEmpty != null) {
      _items = List<Arrangement>.of(seedIfEmpty);
      await repository.replaceAll(_items!);
    } else {
      _items = List<Arrangement>.of(loaded);
    }
    notifyListeners();
  }

  /// 等待在途写入结束。
  ///
  /// write-through 之后这**不再是数据可靠性的保证**：写方法自己就会等到
  /// 提交完成。它只剩两个用途——生命周期回调里做个兜底（其实无事可等），
  /// 以及测试里等一批 `unawaited` 的界面动作落地。
  Future<void> flush() => _tail ?? Future<void>.value();

  // ---------------------------------------------------------------------------
  // 写入内核
  // ---------------------------------------------------------------------------

  /// 一次写入的"待发布状态"。
  ///
  /// [next] 是提交成功后要换上的完整列表；[commit] 是落库动作，
  /// 为 null 表示没有库可写（纯内存模式）。
  ///
  /// 关键点：**stage 只读 `_items`、只写 [next]**，绝不原地改 `_items`。
  /// 这样失败时不需要"回滚"，因为压根没改过。
  Future<T> _run<T>({
    required String id,
    required _Staged<T> Function() stage,
  }) {
    if (_repository == null) {
      // 没有库可等：同步算完、同步发布，返回已完成的 Future。
      final _Staged<T> staged = stage();
      _publish(staged.next);
      return Future<T>.value(staged.result);
    }

    _pending.add(id);
    // 立刻通知一次：卡片/按钮据此显示"处理中"，并挡住重复点击。
    notifyListeners();

    return _serialize<T>(() async {
      try {
        final _Staged<T> staged = stage();
        final Future<void> Function()? commit = staged.commit;
        if (commit != null) {
          await _commit(commit);
        }
        _publish(staged.next);
        return staged.result;
      } finally {
        if (_pending.remove(id)) {
          notifyListeners();
        }
      }
    });
  }

  /// 串行化：保证"算 → 落 → 发布"整段不被打断。
  Future<T> _serialize<T>(Future<T> Function() action) {
    // 见 [_tail] 的注释：尾巴必须在这里现造，不能是字段初始化时造好的。
    final Future<void> tail = _tail ?? Future<void>.value();
    final Future<T> task = tail.then<T>((_) => action());
    // 队列自身必须吞掉失败，否则一次写失败会把它后面所有写入卡死。
    // 错误仍然通过返回的 [task] 抛给调用方，不会被静默。
    _tail = task.then<void>((_) {}).catchError((Object _) {});
    return task;
  }

  /// 真正落库。失败一律翻译成 [LocalWriteException]，绝不返回"假装成功"。
  Future<void> _commit(Future<void> Function() work) async {
    try {
      await work();
      _lastWriteError = null;
    } catch (error) {
      _lastWriteError = error;
      // 只打印类型：错误信息里可能有 SQL 片段或文件路径。
      debugPrint('TaskFlow 本地写入失败：${error.runtimeType}');
      throw LocalWriteException('write', error);
    }
  }

  void _publish(List<Arrangement> next) {
    _items = next;
    notifyListeners();
  }

  OperationLogEntry _log(String entityId, String action, [String detail = '']) {
    return OperationLogEntry(
      entityType: 'arrangement',
      entityId: entityId,
      action: action,
      detail: detail,
      createdAt: AppClock.now(),
    );
  }

  /// 「保存一条记录 + 写一条操作日志（+ 可选重排）」，**同一个事务**。
  ///
  /// [detail] 只写状态迁移（`pending+none -> processed+active`），
  /// 不写标题、原文、群名。
  ///
  /// [receipt] 是通知去重回执（项目五）。给了它就**在同一个事务里**
  /// 一起写：消息行与回执必须同时成功或同时失败，否则「消息写进去了、
  /// 回执没写进去」会让下一次同标识的新通知被当成重复吞掉。
  Future<void> Function()? _commitSave(
    Arrangement saved,
    String action, {
    String detail = '',
    List<Arrangement>? reorderTo,
    NotificationReceipt? receipt,
  }) {
    // 纯内存模式：没有库可写，返回 null 表示「这一步跳过」。
    // **不能在这里写 `_repository!`**：stage 在判断模式之前就会被调用，
    // 强解引用会让每一笔纯内存写入都崩在构造闭包这一步。
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      return null;
    }
    final OperationLogEntry log = _log(saved.id, action, detail);
    return () => repository.runInTransaction((DataTransaction txn) async {
          await txn.saveArrangement(saved);
          if (receipt != null) {
            await txn.saveNotificationReceipt(receipt);
          }
          await txn.appendLog(log);
          if (reorderTo != null) {
            await txn.reorder(_idsOf(reorderTo));
          }
        });
  }

  /// 「物理删除一条记录 + 写一条操作日志（+ 可选重排）」，同一个事务。
  Future<void> Function()? _commitDelete(
    String id,
    String action, {
    List<Arrangement>? reorderTo,
  }) {
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      return null;
    }
    final OperationLogEntry log = _log(id, action);
    return () => repository.runInTransaction((DataTransaction txn) async {
          await txn.deleteArrangement(id);
          await txn.appendLog(log);
          if (reorderTo != null) {
            await txn.reorder(_idsOf(reorderTo));
          }
        });
  }

  void _ensureSeeded() {
    _items ??= <Arrangement>[];
  }

  List<Arrangement> _copyItems() {
    _ensureSeeded();
    return List<Arrangement>.of(_items!);
  }

  static List<String> _idsOf(List<Arrangement> items) =>
      items.map((Arrangement a) => a.id).toList(growable: false);

  // ---------------------------------------------------------------------------
  // 读
  // ---------------------------------------------------------------------------

  /// 全量记录（只读快照）。
  List<Arrangement> get all {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(_items!);
  }

  /// 全部 active 记录（含未确认的 AI 建议），**不做任何语义过滤**。
  ///
  /// B6 起日历也不再读它：正式区读 [confirmedArrangements]、建议区读
  /// [aiSuggestions]。留着它是为了诊断（「库里到底有几条 active」）与
  /// 计数，页面不该拿它当展示数据源——那样 AI 建议会混进正式区。
  List<Arrangement> get arrangements {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where((Arrangement a) => a.isActive),
    );
  }

  /// **正式安排**：清单、概览、日历要显示的安排。
  ///
  /// = `arrangementState == active` 且**不是未确认的 AI 建议**。
  /// 就这两条，**不包含任何 `messageState` 条件**。
  ///
  /// ## 为什么单独开一个口径（B4 验收第 1 条拍板）
  ///
  /// AI 生成的「学习计划」在用户点确认之前只是**建议**，不是他认下的安排。
  /// 直接摊进清单，等于模型替他决定了「今天要自习两小时」——这是越权，
  /// 而不是帮忙。
  ///
  /// 三类正式安排（考试 / 任务 / 个人安排）都可能来自 AI，但**只有在被
  /// 转成三类之一并确认之后**才算正式：B7 的接管流程要把确认动作落成
  /// 「转成考试 / 任务 / 个人安排」，然后清单、概览、日历同步显示。
  ///
  /// ## 为什么**不能**按 `messageState` 过滤（B5 复核推翻，重要）
  ///
  /// B5 一度在这里加过 `a.messageState != MessageState.recycle`，理由是
  /// 「用户把消息扔进回收站就是不要这条了」。**那个推断是错的**，它把两条
  /// 独立的轴混成了一条，造出一组自相矛盾的状态：
  ///
  /// | 消息 | 安排 | 清单 | 日历 | 概览（错误版） |
  /// |---|---|---|---|---|
  /// | recycle | active | 显示 | 显示 | **不显示** |
  ///
  /// 同一条安排三个页面两种答案。而且它违反了 B2 立下的规则：
  /// **删消息不连带删安排**——用户删的是「那条聊天通知」，不是「我为它
  /// 排好的事」。他可能已经在这件事上花了两个小时，凭什么因为清理了一个
  /// 消息盒子就把计划抹掉。
  ///
  /// 所以口径回到最朴素的 `isActive && !isAiSuggested`：回收站只归档消息，
  /// 不归档安排；要让安排消失，唯一的路是删安排本身。
  /// 证据见 `test/recycle_keeps_arrangement_test.dart`。
  ///
  /// 这个判断只在这里写一次：页面各写一份 `.where(...)` 迟早会漏掉一处，
  /// 于是同一件事在两个页面上「在 / 不在」。
  List<Arrangement> get confirmedArrangements {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where(
        (Arrangement a) => a.isActive && !a.isAiSuggested,
      ),
    );
  }

  /// 未确认的 AI 建议（日历上那些虚线块）。
  ///
  /// 只出现在日历的建议区，不进清单、不进概览；B7 决定怎么确认它们。
  List<Arrangement> get aiSuggestions {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where((Arrangement a) => a.isActive && a.isAiSuggested),
    );
  }

  /// 消息域的全部记录。
  ///
  /// 过滤条件是 `messageId != null`，**不是** `messageState`——
  /// 手动创建的安排 `messageState` 也是 `processed`，按状态过滤会让它们
  /// 混进已处理列表。
  List<Arrangement> get messages {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where((Arrangement a) => a.hasMessage),
    );
  }

  /// 待处理消息（B3 一级列表的数据源）。
  ///
  /// 三个条件缺一不可：是消息、还没处理、也还没有安排。
  /// 第三个条件是防御性的——`pending + active` 在门禁下不可能出现，
  /// 但真出现了也绝不能把它当成「待处理」摆在一级页面上：那等于给用户
  /// 一条「已经进了清单却还在等你处理」的僵尸卡片。
  List<Arrangement> get pendingMessages {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where(
        (Arrangement a) =>
            a.hasMessage &&
            a.messageState == MessageState.pending &&
            a.arrangementState == ArrangementState.none,
      ),
    );
  }

  /// 已处理消息（B3 二级列表的数据源）。
  ///
  /// 三种形态都算已处理：`processed · active`（转为清单）、
  /// `processed · none`（转化为已处理）、`processed · deleted`（安排已删除）。
  /// 回收站里的记录不在此列——它们的 `messageState` 是 `recycle`。
  List<Arrangement> get processedMessages {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where(
        (Arrangement a) =>
            a.hasMessage && a.messageState == MessageState.processed,
      ),
    );
  }

  /// 回收站：按删除时间**从晚到早**（最新的在最上面）。
  List<Arrangement> get recycled {
    _ensureSeeded();
    final List<Arrangement> list = _items!
        .where((Arrangement a) => a.isRecycled)
        .toList();
    list.sort((Arrangement a, Arrangement b) {
      final DateTime ad = a.deletedAt ?? DateTime(1970);
      final DateTime bd = b.deletedAt ?? DateTime(1970);
      return bd.compareTo(ad);
    });
    return List<Arrangement>.unmodifiable(list);
  }

  Arrangement? byId(String id) {
    _ensureSeeded();
    for (final Arrangement a in _items!) {
      if (a.id == id) {
        return a;
      }
    }
    return null;
  }

  Arrangement? byMessageId(String messageId) {
    _ensureSeeded();
    for (final Arrangement a in _items!) {
      if (a.messageId == messageId) {
        return a;
      }
    }
    return null;
  }

  /// 某个消息当前挂着的有效安排（没有则 null）。
  Arrangement? activeOfMessage(String messageId) {
    final Arrangement? a = byMessageId(messageId);
    return (a != null && a.isActive) ? a : null;
  }

  int get activeCount => arrangements.length;

  int get pendingMessageCount => pendingMessages.length;

  int get processedMessageCount => processedMessages.length;

  int get recycledCount => recycled.length;

  // ---------------------------------------------------------------------------
  // 写：通用
  // ---------------------------------------------------------------------------

  /// 插入一条记录（手动安排插到最前，用户刚加的应该第一眼看到）。
  ///
  /// 提交成功才返回；失败抛 [LocalWriteException]，内存保持原样。
  Future<void> add(Arrangement arrangement) {
    _ensureSeeded();
    return _run<void>(
      id: arrangement.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int existing = _indexOfIn(next, arrangement.id);
        if (existing >= 0) {
          // 主键冲突：不制造第二条，改为覆盖——同一 id 只能是同一条记录。
          next[existing] = arrangement;
        } else {
          next.insert(0, arrangement);
        }
        return _Staged<void>(
          next: next,
          result: null,
          commit: _commitSave(arrangement, 'created', reorderTo: next),
        );
      },
    );
  }

  /// 就地替换整条记录（适配器用）。
  Future<bool> replace(Arrangement arrangement) {
    _ensureSeeded();
    if (_indexOf(arrangement.id) < 0) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: arrangement.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, arrangement.id);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        next[index] = arrangement;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(arrangement, 'updated'),
        );
      },
    );
  }

  /// 切换完成状态。**改时间与改完成态是两件事**，互不影响。
  Future<bool> toggle(String id) {
    _ensureSeeded();
    final int found = _indexOf(id);
    if (found < 0 || !_items![found].isActive) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0 || !next[index].isActive) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement updated = next[index].copyWith(
          isCompleted: !next[index].isCompleted,
        );
        next[index] = updated;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            updated,
            updated.isCompleted ? 'completed' : 'reopened',
          ),
        );
      },
    );
  }

  /// 按 id 移除整条记录（取消撤销转化的场景）。
  ///
  /// 如果这条记录挂着有效安排，不物理删除——那是用户建的安排，
  /// 删消息不该连带删计划。此时只剥离消息字段（见 [purgeMessage]）。
  Future<bool> removeRecord(String id) {
    _ensureSeeded();
    if (_indexOf(id) < 0) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement a = next[index];
        if (a.isActive) {
          final Arrangement updated = a.copyWith(
            clearMessage: true,
            messageState: MessageState.processed,
            clearDeletedAt: true,
          );
          next[index] = updated;
          return _Staged<bool>(
            next: next,
            result: true,
            commit: _commitSave(updated, 'message_unlinked', reorderTo: next),
          );
        }
        next.removeAt(index);
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitDelete(a.id, 'deleted', reorderTo: next),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 写：批量（项目三，P3-2）
  // ---------------------------------------------------------------------------

  /// 批量完成：把 [ids] 中**有效且未完成**的安排标记为已完成（三类通用）。
  ///
  /// ## 为什么不循环调 `toggle`
  ///
  /// `toggle` 是"翻转"语义（已完成 → 未完成），且每次调用各自开一个事务、
  /// 各自 `notifyListeners`。批量完成要的是**幂等写入到"已完成"**并且
  /// "要么全成、要么全不成"：
  /// - 已完成的保持已完成，**不重复写入**（指令第三节 3.A）；
  /// - 不存在的 / 不在 active 的记录跳过，不新建、不复活；
  /// - 全部改动在**同一个** [DataTransaction] 里写 N 条 + N 条日志，
  ///   提交成功才发布；失败整体回滚、`_items` 一个字节不动。
  ///
  /// 写入走 [DataTransaction.saveArrangement] 而非仓储的 `saveAll`，因为
  /// 日志必须和记录在**同一个事务**里——`saveAll` 自己不开日志事务。
  ///
  /// 写库失败抛 [LocalWriteException]，调用方据此提示"保存失败"，
  /// 不能提示"已完成 N 项"。
  Future<BatchResult> completeAll(List<String> ids) {
    _ensureSeeded();
    // 去重：同一 id 被选两次只算一次，避免重复写日志。保持首次出现顺序。
    final List<String> targets = <String>[];
    final Set<String> seen = <String>{};
    for (final String id in ids) {
      if (seen.add(id)) {
        targets.add(id);
      }
    }

    return _run<BatchResult>(
      id: '*',
      stage: () {
        final List<Arrangement> next = _copyItems();
        int succeeded = 0;
        int skipped = 0;
        final List<Arrangement> changed = <Arrangement>[];
        for (final String id in targets) {
          final int index = _indexOfIn(next, id);
          if (index < 0 || !next[index].isActive || next[index].isCompleted) {
            skipped++;
            continue;
          }
          final Arrangement updated =
              next[index].copyWith(isCompleted: true);
          next[index] = updated;
          changed.add(updated);
          succeeded++;
        }
        return _Staged<BatchResult>(
          next: next,
          result: BatchResult(
            requested: targets.length,
            succeeded: succeeded,
            skipped: skipped,
          ),
          // 没有实际改动就不写库（选中项全是已完成时）。
          commit: changed.isEmpty
              ? null
              : repositoryBatchSave(changed, 'completed'),
        );
      },
    );
  }

  /// 批量删除：把 [ids] 中**有效**的安排成组移入回收站（三类通用）。
  ///
  /// 复用 [recycleArrangementSnapshot] 的**同一套删除语义**，不新造规则：
  /// - 软删除进回收站；消息派生安排与消息**同一行一起进站**；
  /// - 完成态 / 类型 / 时间 / 原文 / 来源 / 附件原样保留，可原样恢复；
  /// - 不在 active 的记录跳过（幂等，不刷新保留期、不产生第二条）。
  ///
  /// 全部改动在**同一个**事务里写 N 条 + N 条日志 + 一次重排，
  /// 提交成功才发布；失败整体回滚。写库失败抛 [LocalWriteException]。
  ///
  /// 保留期按现有产品口径（项目三确认：清单侧也统一 7 天）——
  /// 由记录自身的 [Arrangement.recycleRetentionDays] 决定，这里不改字段。
  Future<BatchResult> recycleAll(List<String> ids, {DateTime? now}) {
    _ensureSeeded();
    final List<String> targets = <String>[];
    final Set<String> seen = <String>{};
    for (final String id in ids) {
      if (seen.add(id)) {
        targets.add(id);
      }
    }

    return _run<BatchResult>(
      id: '*',
      stage: () {
        final List<Arrangement> next = _copyItems();
        final DateTime at = now ?? AppClock.now();
        int succeeded = 0;
        int skipped = 0;
        final List<Arrangement> changed = <Arrangement>[];
        for (final String id in targets) {
          final int index = _indexOfIn(next, id);
          if (index < 0 || !next[index].isActive) {
            skipped++;
            continue;
          }
          final Arrangement before = next[index];
          final Arrangement recycled = before.copyWith(
            arrangementState: ArrangementState.deleted,
            messageState: MessageState.recycle,
            deletedAt: at,
            recycleSource: RecycleSource.checklist,
            recycleRetentionPolicy: RecycleRetentionPolicy.current7,
          );
          next[index] = recycled;
          changed.add(recycled);
          succeeded++;
        }
        return _Staged<BatchResult>(
          next: next,
          result: BatchResult(
            requested: targets.length,
            succeeded: succeeded,
            skipped: skipped,
          ),
          commit: changed.isEmpty
              ? null
              : repositoryBatchSave(
                    changed,
                    'recycled_from_checklist',
                    reorderTo: next,
                    detailBuilder: (Arrangement a) => a.hasMessage
                        ? 'arrangement + message -> recycle（关联记录）'
                        : 'arrangement -> recycle（手动安排）',
                  ),
        );
      },
    );
  }

  /// 批量写的核心提交动作：N 条记录 + N 条日志（+ 可选重排），**一个事务**。
  ///
  /// 只在 [completeAll] / [recycleAll] 的 stage 闭包里调用；不必是 public API。
  Future<void> Function() repositoryBatchSave(
    List<Arrangement> items,
    String action, {
    List<Arrangement>? reorderTo,
    String Function(Arrangement)? detailBuilder,
  }) {
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      return () async {}; // 纯内存模式：没有库可写。
    }
    final List<OperationLogEntry> logs = <OperationLogEntry>[
      for (final Arrangement a in items)
        _log(a.id, action, detailBuilder?.call(a) ?? ''),
    ];
    return () => repository.runInTransaction((DataTransaction txn) async {
          for (int i = 0; i < items.length; i++) {
            await txn.saveArrangement(items[i]);
            await txn.appendLog(logs[i]);
          }
          if (reorderTo != null) {
            await txn.reorder(_idsOf(reorderTo));
          }
        });
  }

  // ---------------------------------------------------------------------------
  // 写：安排（B4 清单页直连，三类通用）
  // ---------------------------------------------------------------------------

  /// 新建一条**手动安排**：清单页快速添加、详细添加、三类都走这里。
  ///
  /// 与 [addTask] 的分工：
  /// - [addTask] 是 B1 留下的兼容入口，吃 `TaskItem`、带 `messageId` 门禁、
  ///   只能产出任务型安排，给旧页面用；
  /// - 这个入口直接吃 [ArrangementType]，考试与个人安排不必再绕一圈
  ///   「先变成任务、再投影成日历事件」——那条弯路正是 B4 要拆掉的东西。
  ///
  /// 仍然守同一条底线：`messageId == null`，手动安排绝不冒充消息记录。
  ///
  /// **返回之前已经落库**：调用方 `await` 拿到结果时，强杀进程也不会丢。
  Future<Arrangement> createArrangement({
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
    String? location,
    String? id,
  }) async {
    _ensureSeeded();
    final Arrangement arrangement = Arrangement(
      id: id ?? _nextManualId(),
      messageId: null,
      messageState: MessageState.processed,
      arrangementType: type,
      arrangementTitle: title,
      dueAt: dueAt,
      // 没有时刻就没有「精确到分钟」可言，统一置 true，避免投影成「全天 00:00」。
      dueHasTime: dueAt == null ? true : dueHasTime,
      durationMinutes: durationMinutes,
      arrangementState: ArrangementState.active,
      note: note ?? '',
      location: location ?? '',
    );
    await add(arrangement);
    return arrangement;
  }

  /// 编辑一条安排的可改字段：三类通用，**允许改类型**。
  ///
  /// 为什么另开一个方法而不是复用 [updateTask]：
  /// [updateTask] 吃 `TaskItem`，那个模型里没有「类型」这个维度——
  /// 用它改类型，只能先猜「这条是不是任务」再决定走哪条路。
  ///
  /// B6 之前这里还要顺带清第四类「学习计划」的残留字段；类型体系收口后
  /// 那个字段已经删除，这里就是纯粹的改字段。
  Future<bool> updateArrangement(
    String id, {
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) async {
    // 没有基线的旧入口保持原语义：只改表单字段，不做冲突判断。
    final EditSaveResult result = await _updateArrangementFields(
      id,
      type: type,
      title: title,
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      durationMinutes: durationMinutes,
      note: note,
    );
    return result == EditSaveResult.saved;
  }

  /// 带「打开编辑面板那一刻快照」的保存（V2.9.9）。
  ///
  /// 冲突判断和写在同一个 [_run] stage 里：读到的永远是队列里最新已提交
  /// 的记录。只要面板打开期间有别的操作改过这条记录（完成态、消息状态、
  /// 时间、名称……任意一个字段），就拒绝保存并返回 [EditSaveResult.conflict]，
  /// 不允许拿旧表单把较新的业务状态静默覆盖回去。
  ///
  /// 保存成功时，[before] 与写前状态逐字段一致，因此撤销可以继续用
  /// `before / saved` 这对基线，在 [undoEdit] 里安全地整条恢复。
  Future<EditSaveResult> saveArrangementEdit(
    String id, {
    required Arrangement expected,
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) {
    return _updateArrangementFields(
      id,
      expected: expected,
      type: type,
      title: title,
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      durationMinutes: durationMinutes,
      note: note,
    );
  }

  Future<EditSaveResult> _updateArrangementFields(
    String id, {
    Arrangement? expected,
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) {
    _ensureSeeded();
    final int found = _indexOf(id);
    if (found < 0 || !_items![found].isActive) {
      return Future<EditSaveResult>.value(EditSaveResult.missing);
    }
    return _run<EditSaveResult>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0 || !next[index].isActive) {
          return _Staged<EditSaveResult>(
            next: next,
            result: EditSaveResult.missing,
          );
        }
        if (expected != null && !_sameStateForUndo(next[index], expected)) {
          return _Staged<EditSaveResult>(
            next: next,
            result: EditSaveResult.conflict,
          );
        }
        // 从最新记录出发改字段，而不是从面板带来的旧副本出发：
        // 表单没有的字段（完成态 / 消息状态 / 来源等）永远用写前的最新值。
        final Arrangement updated = next[index].copyWith(
          arrangementType: type,
          arrangementTitle: title,
          dueAt: dueAt,
          clearDueAt: dueAt == null,
          dueHasTime: dueAt == null ? true : dueHasTime,
          durationMinutes: durationMinutes,
          clearDuration: durationMinutes == null,
          note: note ?? '',
        );
        next[index] = updated;
        return _Staged<EditSaveResult>(
          next: next,
          result: EditSaveResult.saved,
          commit: _commitSave(updated, 'updated'),
        );
      },
    );
  }

  /// 从清单（含详情、日历）删除一条安排：**成组移入回收站**。
  ///
  /// V2.11 的核心入口。清单、详情、日历三条删除路径都走它，规则只有一套：
  ///
  /// - 三类安排（含手动创建的）一律软删除进回收站，7 天后由 [purgeExpired]
  ///   清理（项目三 D1：清单侧从 30 天统一为 7 天）；不再出现「手动安排
  ///   物理删除、撤销时要重建」的两套语义。
  /// - 消息派生的安排与消息是**同一行记录**，这里一次写入同时把
  ///   `arrangementState` 改成 deleted、`messageState` 改成 recycle，
  ///   因此两侧必然一起成功或一起失败，回收站里也只有一条。
  /// - 完成状态、类型、时间、原文、来源、附件全部原样留在这一行，
  ///   恢复时整条复用，不新建第二条。
  ///
  /// 返回快照与清单下标，供提示条上的「撤销」使用；找不到 / 不是 active
  /// 返回 null。写入失败抛 [LocalWriteException]，内存与库都不变。
  Future<({Arrangement snapshot, int index})?> recycleArrangementSnapshot(
    String id, {
    DateTime? now,
  }) {
    _ensureSeeded();
    return _run<({Arrangement snapshot, int index})?>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0 || !next[index].isActive) {
          return _Staged(next: next, result: null);
        }
        final Arrangement before = next[index];
        final int listIndex =
            next.where((Arrangement a) => a.isActive).toList().indexWhere(
                  (Arrangement a) => a.id == id,
                );
        final Arrangement recycled = before.copyWith(
          // 清单侧删除：安排失效；有消息来源时同一行也把消息挪进回收站。
          arrangementState: ArrangementState.deleted,
          messageState: MessageState.recycle,
          deletedAt: now ?? AppClock.now(),
          recycleSource: RecycleSource.checklist,
          recycleRetentionPolicy: RecycleRetentionPolicy.current7,
        );
        next[index] = recycled;
        return _Staged(
          next: next,
          result: (
            snapshot: before,
            index: listIndex < 0 ? 0 : listIndex,
          ),
          commit: _commitSave(
            recycled,
            'recycled_from_checklist',
            detail: before.hasMessage
                ? 'arrangement + message -> recycle（关联记录）'
                : 'arrangement -> recycle（手动安排）',
            reorderTo: next,
          ),
        );
      },
    );
  }

  /// 旧入口：清单页 / 详情页调用它，内部统一走 [recycleArrangementSnapshot]。
  Future<({Arrangement snapshot, int index})?> removeArrangementSnapshot(
    String id,
  ) =>
      recycleArrangementSnapshot(id);

  /// 撤销一次清单删除：整条快照原样放回。
  ///
  /// 快照里带着删除前的类型、时间、来源、原文、完成态和消息状态，
  /// 所以关联安排与原消息一起恢复，也不会把考试 / 个人安排重建为任务。
  /// 记录已经不存在（被永久删除）时返回 false，不复活、不新建。
  Future<bool> undoRecycledArrangement(
    Arrangement snapshot, {
    int? index,
  }) {
    _ensureSeeded();
    return _run<bool>(
      id: snapshot.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int existing = _indexOfIn(next, snapshot.id);
        if (existing < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement restored = snapshot.copyWith(
          arrangementState: ArrangementState.active,
          clearDeletedAt: true,
          clearRecycleSource: true,
          clearRecyclePolicy: true,
        );
        next[existing] = restored;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(restored, 'recycle_undone'),
        );
      },
    );
  }

  /// 旧入口：清单页 / 详情页的提示条撤销，内部走 [undoRecycledArrangement]。
  Future<bool> restoreRemoved(Arrangement snapshot, {int? index}) =>
      undoRecycledArrangement(snapshot, index: index);

  /// 从回收站恢复一条记录（保留原样，不打开表单、不新建）。
  ///
  /// - 清单侧删除的关联项 / 手动安排：`deleted + recycle` 一起回到
  ///   `active + processed`，类型、时间、完成态、原文、来源、附件全留着；
  /// - 消息页单独删除、仍挂着有效安排的项：只把消息撤回已处理，安排不动；
  /// - 不在回收站的记录返回 false，绝不改字段。
  Future<bool> restoreRecycledArrangement(String id) {
    _ensureSeeded();
    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0 || !next[index].isRecycled) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement restored = next[index].copyWith(
          arrangementState: ArrangementState.active,
          messageState: MessageState.processed,
          clearDeletedAt: true,
          clearRecycleSource: true,
          clearRecyclePolicy: true,
        );
        next[index] = restored;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            restored,
            'restored_from_recycle',
            detail: 'recycle -> active（整条复用）',
          ),
        );
      },
    );
  }

  /// 永久删除回收站里的**一条完整记录**。
  ///
  /// 清单侧的关联项在库里只有一行，所以「安排 + 原消息」必然一起消失；
  /// 手动安排同样可删（按主键查，不再要求 `messageId != null`）。
  /// 附件由 `deleteArrangement` 在同一个事务里写 `orphaned_at` 痕迹，
  /// 启动对账据此回收该文件，不碰其他安排的附件，也不碰手机相册原图。
  Future<bool> purgeRecycledArrangement(String id) {
    _ensureSeeded();
    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0 || !next[index].isRecycled) {
          return _Staged<bool>(next: next, result: false);
        }
        next.removeAt(index);
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitDelete(id, 'purged', reorderTo: next),
        );
      },
    );
  }

  /// 撤销一次**编辑**：只在该次编辑保存后的状态没有被后续操作改动时才恢复。
  ///
  /// ## 为什么要带 [saved] 基线（V2.9.8 验收修复）
  ///
  /// 早期实现只拿「编辑前快照」整条写回。若用户在提示条还在时又标记完成、
  /// 在日历改了时间、再次编辑、让关联消息进了回收站、或删掉了安排，
  /// 点撤销就会把这些**后续改动一起覆盖**：完成态被悄悄改回、时间倒退、
  /// 已删消息被重新挂回、已删安排被复活。这是数据丢失，不是界面小问题。
  ///
  /// 现在调用方必须传入 [saved]——「这次编辑刚保存成功时」的记录快照，
  /// 作为乐观锁基线。判断与写入在同一个 [_run] stage 内完成（与所有其它
  /// 写操作串行，读的是已提交的最新值），不先在页面判断再无保护地写：
  ///
  /// - 记录已不存在 / 不是 active → [UndoResult.missing]，不复活不新建；
  /// - 当前记录与 [saved] **逐字段不一致** → [UndoResult.conflict]，
  ///   一个字节都不写，调用方提示「内容已发生变化，本次编辑无法安全撤销」；
  /// - 完全一致 → 把 [before] 整条写回，类型 / 时间 / 来源 / 完成态 / 备注
  ///   一次还原，返回 [UndoResult.done]。
  ///
  /// 写库失败抛 [LocalWriteException]，内存与库都不出现半成功。
  Future<UndoResult> undoEdit({
    required Arrangement before,
    required Arrangement saved,
  }) {
    _ensureSeeded();
    return _run<UndoResult>(
      id: before.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, before.id);
        if (index < 0 || !next[index].isActive) {
          return _Staged<UndoResult>(next: next, result: UndoResult.missing);
        }
        // 冲突检测与恢复写在同一 stage：读的是 _items 的最新已提交值，
        // 排在队列前面的完成/改时间/再编辑/消息回收站/删除都已生效。
        if (!_sameStateForUndo(next[index], saved)) {
          return _Staged<UndoResult>(next: next, result: UndoResult.conflict);
        }
        final Arrangement restored = before.copyWith(
          arrangementState: ArrangementState.active,
          clearDeletedAt: true,
        );
        next[index] = restored;
        return _Staged<UndoResult>(
          next: next,
          result: UndoResult.done,
          commit: _commitSave(restored, 'edit_undone'),
        );
      },
    );
  }

  /// 撤销基线的逐字段比对（V2.9.8）。
  ///
  /// 覆盖所有会表达「后续业务操作」的字段：完成态、截止时间 / 开始时刻 /
  /// 时长、名称 / 类型 / 备注 / 地点、消息状态 / 原文 / 来源 / 回收时间、
  /// 安排状态。任何一项被改过都算冲突——宁可拒绝一次撤销，也不能覆盖
  /// 用户之后做的事。[id] 是主键，不参与比对（两边必然相等）。
  static bool _sameLines(List<MessageLine> a, List<MessageLine> b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  static bool _sameStateForUndo(Arrangement a, Arrangement b) =>
      a.id == b.id &&
      a.messageId == b.messageId &&
      a.originalText == b.originalText &&
      a.messageSummary == b.messageSummary &&
      a.notificationTitle == b.notificationTitle &&
      _sameLines(a.messageLines, b.messageLines) &&
      a.notificationExtraText == b.notificationExtraText &&
      a.notificationRevision == b.notificationRevision &&
      a.origin == b.origin &&
      a.receivedAt == b.receivedAt &&
      a.messageState == b.messageState &&
      a.arrangementType == b.arrangementType &&
      a.arrangementTitle == b.arrangementTitle &&
      a.dueAt == b.dueAt &&
      a.dueHasTime == b.dueHasTime &&
      a.startAt == b.startAt &&
      a.durationMinutes == b.durationMinutes &&
      a.isCompleted == b.isCompleted &&
      a.arrangementState == b.arrangementState &&
      a.deletedAt == b.deletedAt &&
      a.recycleSource == b.recycleSource &&
      a.note == b.note &&
      a.location == b.location &&
      a.isAiSuggested == b.isAiSuggested &&
      a.legacyMessageStatus == b.legacyMessageStatus &&
      a.legacyConvertedToTask == b.legacyConvertedToTask &&
      a.legacyPriority == b.legacyPriority &&
      a.legacyCategory == b.legacyCategory;

  // ---------------------------------------------------------------------------
  // 写：清单 / 日历（适配器入口）
  // ---------------------------------------------------------------------------

  /// 新增一条任务型安排（快速添加、清单页输入框）。
  ///
  /// [messageId] 非空表示这条安排来自某条消息：此时**复用消息记录的 id**
  /// （安排与消息同一个主键），只把安排侧字段激活，不新建第二条记录。
  ///
  /// 这条兼容入口与 [convert] 受同一套门禁约束（B1 验收要求），
  /// 否则旧页面能绕过 `convert` 直接把已删除/回收站的消息重新激活：
  ///
  /// - `pending · none` → 激活，返回落库结果；
  /// - `* · active` → **原样返回已有安排**，不覆盖标题、类型、日期、时长；
  /// - `recycle` / `* · deleted` / `processed · none` → 返回 `null`，一个字不改；
  /// - `messageId` 找不到对应消息 → 返回 `null`（不伪造一条带 messageId 的记录）。
  ///
  /// 返回 `null` 时调用方必须提示失败并保持原状态，不能自己再补一条。
  /// 手动新增（`messageId == null`）不受影响。
  Future<TaskItem?> addTask(TaskItem task, {String? messageId}) async {
    _ensureSeeded();

    if (messageId != null) {
      final int index = _indexOfMessage(messageId);
      if (index < 0) {
        return null;
      }
      final Arrangement base = _items![index];
      // 已有有效安排：直接返回它，绝不拿新草稿覆盖用户已经确认过的字段。
      if (base.arrangementState == ArrangementState.active) {
        return base.toTask();
      }
      // 只有「待处理、且从未生成过安排」才允许激活。
      final bool convertible = base.messageState == MessageState.pending &&
          base.arrangementState == ArrangementState.none;
      if (!convertible) {
        return null;
      }
      final Arrangement? saved = await _run<Arrangement?>(
        id: messageId,
        stage: () {
          final List<Arrangement> next = _copyItems();
          final int at = _indexOfMessageIn(next, messageId);
          if (at < 0) {
            return _Staged<Arrangement?>(next: next, result: null);
          }
          final Arrangement base2 = next[at];
          final bool ok = base2.messageState == MessageState.pending &&
              base2.arrangementState == ArrangementState.none;
          if (!ok) {
            return _Staged<Arrangement?>(next: next, result: null);
          }
          final Arrangement updated = base2.copyWith(
            messageState: MessageState.processed,
            arrangementType: ArrangementType.task,
            arrangementTitle: task.title,
            dueAt: task.dueAt,
            clearDueAt: task.dueAt == null,
            dueHasTime: task.dueHasTime,
            startAt: task.startAt,
            clearStartAt: task.startAt == null,
            durationMinutes: task.durationMinutes,
            clearDuration: task.durationMinutes == null,
            isCompleted: task.isCompleted,
            arrangementState: ArrangementState.active,
            note: task.note,
            origin: task.origin ?? base2.origin,
            legacyPriority: task.priority,
            legacyCategory: task.category,
            clearDeletedAt: true,
          );
          next[at] = updated;
          return _Staged<Arrangement?>(
            next: next,
            result: updated,
            commit: _commitSave(
              updated,
              'converted',
              detail: 'message -> task（来自消息）',
            ),
          );
        },
      );
      return saved?.toTask();
    }

    final Arrangement arrangement = Arrangement(
      id: task.id,
      messageId: null,
      // 手动安排：没有消息，所以 messageState 只能是「已处理」，
      // 但它不会出现在任何消息查询里（那些查询以 messageId != null 为准）。
      messageState: MessageState.processed,
      arrangementType: ArrangementType.task,
      arrangementTitle: task.title,
      dueAt: task.dueAt,
      dueHasTime: task.dueHasTime,
      startAt: task.startAt,
      durationMinutes: task.durationMinutes,
      isCompleted: task.isCompleted,
      arrangementState: ArrangementState.active,
      note: task.note,
      origin: task.origin,
      legacyPriority: task.priority,
      legacyCategory: task.category,
    );
    await add(arrangement);
    return arrangement.toTask()!;
  }

  /// 编辑一条安排（清单详情页保存）。
  Future<bool> updateTask(TaskItem task) async {
    final EditSaveResult result = await _updateTaskFields(task);
    return result == EditSaveResult.saved;
  }

  /// 带「打开编辑面板那一刻快照」的任务保存（V2.9.9）。
  ///
  /// 与 [saveArrangementEdit] 同一套语义：在串行写入边界比对基线，
  /// 面板打开期间的其它改动一律让保存返回 [EditSaveResult.conflict]，
  /// 不写库、不提示成功、也不给撤销。
  Future<EditSaveResult> saveTaskEdit({
    required TaskItem task,
    required Arrangement expected,
  }) {
    return _updateTaskFields(task, expected: expected);
  }

  Future<EditSaveResult> _updateTaskFields(
    TaskItem task, {
    Arrangement? expected,
  }) {
    _ensureSeeded();
    if (_indexOf(task.id) < 0) {
      return Future<EditSaveResult>.value(EditSaveResult.missing);
    }
    return _run<EditSaveResult>(
      id: task.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, task.id);
        if (index < 0 || !next[index].isActive) {
          return _Staged<EditSaveResult>(
            next: next,
            result: EditSaveResult.missing,
          );
        }
        if (expected != null && !_sameStateForUndo(next[index], expected)) {
          return _Staged<EditSaveResult>(
            next: next,
            result: EditSaveResult.conflict,
          );
        }
        final Arrangement base = next[index];
        // 带基线的编辑入口：面板没有的字段一律取写前最新值，不从打开面板
        // 时的 TaskItem 抄——这是冲突检查之外的第二道保险。没有基线的旧
        // 入口保持原语义，仍按调用方传入的 TaskItem 写（兼容既有调用）。
        final bool checkedEdit = expected != null;
        final Arrangement updated = base.copyWith(
          arrangementTitle: task.title,
          dueAt: task.dueAt,
          clearDueAt: task.dueAt == null,
          dueHasTime: task.dueHasTime,
          startAt: task.startAt,
          clearStartAt: task.startAt == null,
          durationMinutes: task.durationMinutes,
          clearDuration: task.durationMinutes == null,
          isCompleted: checkedEdit ? base.isCompleted : task.isCompleted,
          note: task.note,
          origin: checkedEdit ? base.origin : task.origin,
          legacyPriority:
              checkedEdit ? base.legacyPriority : task.priority,
          legacyCategory:
              checkedEdit ? base.legacyCategory : task.category,
        );
        next[index] = updated;
        return _Staged<EditSaveResult>(
          next: next,
          result: EditSaveResult.saved,
          commit: _commitSave(updated, 'updated'),
        );
      },
    );
  }

  /// 删除安排。
  ///
  /// 有消息来源的安排**不物理删除**，改成 `arrangementState = deleted`：
  /// 原消息要留在已处理列表里，并显示「关联安排已删除」——
  /// 这是用户指令第二节第 5 条的硬要求。
  Future<bool> removeArrangement(String id) {
    _ensureSeeded();
    if (_indexOf(id) < 0) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement a = next[index];
        if (a.hasMessage) {
          final Arrangement updated = a.copyWith(
            arrangementState: ArrangementState.deleted,
            messageState: MessageState.processed,
          );
          next[index] = updated;
          return _Staged<bool>(
            next: next,
            result: true,
            commit: _commitSave(
              updated,
              'deleted',
              detail: 'arrangement: active -> deleted',
              reorderTo: next,
            ),
          );
        }
        next.removeAt(index);
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitDelete(a.id, 'deleted', reorderTo: next),
        );
      },
    );
  }

  /// 撤销删除：按原下标插回（手动安排）或把软删除的重新激活（有消息的）。
  Future<void> restoreArrangement(TaskItem task, int taskIndex) {
    _ensureSeeded();
    return _run<void>(
      id: task.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int existing = _indexOfIn(next, task.id);
        if (existing >= 0) {
          final Arrangement revived = next[existing].copyWith(
            arrangementState: ArrangementState.active,
            isCompleted: task.isCompleted,
          );
          next[existing] = revived;
          return _Staged<void>(
            next: next,
            result: null,
            commit: _commitSave(revived, 'restored'),
          );
        }
        final Arrangement restored = Arrangement(
          id: task.id,
          messageId: null,
          messageState: MessageState.processed,
          arrangementType: ArrangementType.task,
          arrangementTitle: task.title,
          dueAt: task.dueAt,
          dueHasTime: task.dueHasTime,
          startAt: task.startAt,
          durationMinutes: task.durationMinutes,
          isCompleted: task.isCompleted,
          arrangementState: ArrangementState.active,
          note: task.note,
          origin: task.origin,
          legacyPriority: task.priority,
          legacyCategory: task.category,
        );
        next.insert(_centralIndexOfTaskSlotIn(next, taskIndex), restored);
        return _Staged<void>(
          next: next,
          result: null,
          commit: _commitSave(restored, 'restored', reorderTo: next),
        );
      },
    );
  }

  /// 把一条安排挪到当天第 [newStartMinutes] 分钟。
  ///
  /// **已完成的安排照样能挪，且不会因此变回未完成**（V2.7 用户定）：
  /// 「改时间」和「完成没完成」是两条轴，挪一下不撤销已经做完的结果。
  Future<bool> move(String id, int newStartMinutes) {
    _ensureSeeded();
    final int found = _indexOf(id);
    if (found < 0 || !_items![found].isActive) {
      return Future<bool>.value(false);
    }

    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0 || !next[index].isActive) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement a = next[index];
        final int start = newStartMinutes.clamp(0, 1439);

        if (a.arrangementType == ArrangementType.task) {
          final DateTime? anchor = a.startAt ?? a.dueAt;
          if (anchor == null) {
            return _Staged<bool>(next: next, result: false);
          }
          if (a.startAt == null && !a.dueHasTime) {
            // 只到日的任务在日历上是一条「全天」条，没有可拖的时刻。
            return _Staged<bool>(next: next, result: false);
          }
          DateTime at(int minutes) => DateTime(
                anchor.year,
                anchor.month,
                anchor.day,
                minutes ~/ 60,
                minutes % 60,
              );
          final int? duration = a.durationMinutes;
          final Arrangement moved;
          if (a.startAt != null) {
            // 「计划开始 + 截止」是一个整体（项目四）：
            // 只挪 startAt、把 dueAt 留在原处，会让截止落在开始之前，
            // 或者悄悄把用户设的时长改掉——日历块变长变短，清单里的
            // 「截止 8:00」还写着旧值，三端互相矛盾。
            // 所以按位移量把两者一起平移，字段里的预计耗时一个字不改。
            final DateTime startAt = a.startAt!;
            final int delta = start - (startAt.hour * 60 + startAt.minute);
            final DateTime? due = a.dueAt;
            moved = a.copyWith(
              startAt: at(start),
              dueAt: due == null
                  ? null
                  : DateTime(
                      due.year,
                      due.month,
                      due.day,
                      due.hour,
                      due.minute + delta,
                    ),
            );
          } else if (duration == null || duration <= 0) {
            moved = a.copyWith(dueAt: at(start));
          } else {
            moved = a.copyWith(dueAt: at((start + duration).clamp(0, 1439)));
          }
          next[index] = moved;
          return _Staged<bool>(
            next: next,
            result: true,
            commit: _commitSave(moved, 'rescheduled'),
          );
        }

        // 考试 / 个人安排：dueAt 就是块的起点，整体平移，时长不变。
        final DateTime due = a.dueAt!;
        final Arrangement moved = a.copyWith(
          dueAt: DateTime(due.year, due.month, due.day, start ~/ 60, start % 60),
        );
        next[index] = moved;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(moved, 'rescheduled'),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 写：消息域
  // ---------------------------------------------------------------------------

  /// 转为清单安排（幂等 + 严格门禁）。
  ///
  /// **只有 `pending + none` 允许创建正式安排。**判断顺序是硬约束，
  /// 每条都对应用户定下的一条规则，不要为了少写一行而合并：
  ///
  /// | 当前状态 | 返回 | 理由 |
  /// |---|---|---|
  /// | 找不到该 messageId | `null` | 不是消息记录 |
  /// | `recycle · *` | `null` | 回收站只能走 [restoreFromRecycle] |
  /// | `* · active` | 原安排 | 幂等，绝不建第二条、绝不覆盖字段 |
  /// | `* · deleted` | `null` | 安排已删除，只能先进回收站再恢复 |
  /// | `processed · none` | `null` | 已「转化为已处理」，不允许再转 |
  /// | `pending · none` | 新安排 | 唯一合法入口 |
  ///
  /// 早先这里只判断了 `if (a.isActive) return a;`，等于把「安排已删除」
  /// 与「从未生成过」混为一谈——删掉安排后再点一次转化就能复活，
  /// 直接击穿「同一消息不重复生成」这条底线。B1 验收时补上。
  Future<Arrangement?> convert(
    String messageId, {
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
    String? location,
    bool Function(Arrangement current)? guard,
  }) {
    _ensureSeeded();
    final int found = _indexOfMessage(messageId);
    if (found < 0) {
      return Future<Arrangement?>.value(null);
    }
    final Arrangement current = _items![found];
    // ① 回收站里的消息不能直接转：必须先「恢复到清单」。
    if (current.messageState == MessageState.recycle) {
      return Future<Arrangement?>.value(null);
    }
    // ② 已有有效安排：幂等返回原记录，一个字段都不改。
    if (current.arrangementState == ArrangementState.active) {
      return Future<Arrangement?>.value(current);
    }
    // ③ 安排已删除：不允许直接重新转换（原消息只能显示「关联安排已删除」）。
    if (current.arrangementState == ArrangementState.deleted) {
      return Future<Arrangement?>.value(null);
    }
    // ④ 已经「转化为已处理」但没有安排：这条路径不可逆，避免语义反复。
    if (current.messageState == MessageState.processed) {
      return Future<Arrangement?>.value(null);
    }

    // ⑤ 走到这里只剩 `pending + none`。门禁在事务前**再判一次**，
    // 因为排队期间状态可能被前一次写改掉了。
    return _run<Arrangement?>(
      id: messageId,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, messageId);
        if (index < 0) {
          return _Staged<Arrangement?>(next: next, result: null);
        }
        final Arrangement a = next[index];
        final bool stillConvertible =
            a.messageState == MessageState.pending &&
                a.arrangementState == ArrangementState.none;
        if (!stillConvertible || (guard != null && !guard(a))) {
          return _Staged<Arrangement?>(next: next, result: null);
        }
        final Arrangement updated = a.copyWith(
          messageState: MessageState.processed,
          arrangementType: type,
          arrangementTitle: title,
          dueAt: dueAt,
          clearDueAt: dueAt == null,
          dueHasTime: dueHasTime,
          durationMinutes: durationMinutes,
          clearDuration: durationMinutes == null,
          arrangementState: ArrangementState.active,
          clearDeletedAt: true,
          note: note ?? a.note,
          location: location ?? a.location,
          // 消息侧的「已转化」标记要同步打上：这条 API 是一次完整操作
          // （建安排 + 消息进已处理），不像页面那条「先建、延迟改状态」的流程。
          legacyMessageStatus: MessageStatus.converted,
          legacyConvertedToTask: true,
          legacyCategory: type == ArrangementType.task
              ? a.legacyCategory
              : TaskCategory.personal,
        );
        next[index] = updated;
        return _Staged<Arrangement?>(
          next: next,
          result: updated,
          commit: _commitSave(
            updated,
            'converted',
            detail: 'pending+none -> processed+active',
          ),
        );
      },
    );
  }

  /// 转化为已处理：**不创建安排**，只把消息挪进已处理。
  ///
  /// 合法输入只有两种（B1 验收要求）：
  /// - `pending · none` → `processed · none`，返回 `true`；
  /// - `processed · none` → 幂等，不改任何字段，返回 `true`。
  ///
  /// 其余状态一律 `false` 且不落任何修改：
  /// `processed · active`（已转为清单）、`processed · deleted`（安排已删除）、
  /// `recycle · *`（在回收站，只能先恢复）。放行它们会把「已转成清单的消息」
  /// 悄悄降级成「普通已处理」，消息状态与安排状态就对不上了。
  Future<bool> markProcessed(String messageId) {
    _ensureSeeded();
    final int found = _indexOfMessage(messageId);
    if (found < 0) {
      return Future<bool>.value(false);
    }
    final Arrangement a = _items![found];
    final bool bareProcessed = a.messageState == MessageState.processed &&
        a.arrangementState == ArrangementState.none;
    if (bareProcessed) {
      return Future<bool>.value(true);
    }
    if (a.messageState != MessageState.pending ||
        a.arrangementState != ArrangementState.none) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: messageId,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, messageId);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement current = next[index];
        final bool ok = current.messageState == MessageState.pending &&
            current.arrangementState == ArrangementState.none;
        if (!ok) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement archived = current.copyWith(
          messageState: MessageState.processed,
          legacyMessageStatus: MessageStatus.archived,
          legacyConvertedToTask: false,
        );
        next[index] = archived;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            archived,
            'archived',
            detail: 'pending+none -> processed+none',
          ),
        );
      },
    );
  }

  /// 删除消息 → 进回收站。**不动已有安排**（安排仍然 active）。
  ///
  /// 两条门禁（V2.7 B2）：
  /// - **只收消息**。手动创建的安排没有原文、没有来源，进回收站既没有可恢复的
  ///   内容也没有「恢复到清单」的意义，直接返回 `false`。
  /// - 已经在回收站里的再删一次是幂等无操作，不刷新 [deletedAt]——
  ///   否则重复点删除会偷偷把 7 天倒计时续上。
  Future<bool> moveToRecycle(String messageId, {DateTime? now}) {
    _ensureSeeded();
    final int found = _indexOfMessage(messageId);
    if (found < 0) {
      return Future<bool>.value(false);
    }
    final Arrangement a = _items![found];
    if (!a.hasMessage) {
      return Future<bool>.value(false);
    }
    if (a.messageState == MessageState.recycle) {
      return Future<bool>.value(true);
    }
    return _run<bool>(
      id: messageId,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, messageId);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement current = next[index];
        if (current.messageState == MessageState.recycle) {
          return _Staged<bool>(next: next, result: true);
        }
        final Arrangement recycled = current.copyWith(
          messageState: MessageState.recycle,
          deletedAt: now ?? AppClock.now(),
          // 消息页单独删：安排不动，7 天期限。
          recycleSource: RecycleSource.message,
          recycleRetentionPolicy: RecycleRetentionPolicy.current7,
        );
        next[index] = recycled;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            recycled,
            'recycled',
            detail: 'messageState -> recycle',
          ),
        );
      },
    );
  }

  /// 批量删除**待处理消息** → 移入回收站（消息页的批量操作）。
  ///
  /// ## 不能照搬 [recycleAll]，两者的数据语义相反
  ///
  /// | | 清单的 [recycleAll] | 本方法 |
  /// |---|---|---|
  /// | 删的是什么 | **安排** | **消息** |
  /// | 消息派生记录 | 安排与消息**同一行一起**进站 | **只动消息**，关联安排保持原样 |
  /// | 附件 | 随安排进站，可原样恢复 | **不动** |
  ///
  /// 本方法逐条沿用 [moveToRecycle] 的语义（那才是消息单条删除的既有契约）：
  /// - 消息进回收站，保留 7 天，`recycleSource = message`；
  /// - **已经生成了安排的，安排不动**：仍然 active，仍然出现在清单里；
  /// - **附件不动**；
  /// - 手动安排（没有消息）跳过；已经进过回收站的跳过（幂等，
  ///   不刷新保留期、不产生第二条）。
  ///
  /// 全部改动在**同一个**事务里写 N 条 + N 条日志，提交成功才发布；
  /// 失败整体回滚、`_items` 一个字节不动。写库失败抛 [LocalWriteException]，
  /// 调用方据此提示"保存失败"，**不能**提示"已删除 N 条"。
  Future<BatchResult> recycleMessages(List<String> messageIds, {DateTime? now}) {
    _ensureSeeded();
    // 去重：同一条消息被选两次只算一次，避免重复写日志。保持首次出现顺序。
    final List<String> targets = <String>[];
    final Set<String> seen = <String>{};
    for (final String id in messageIds) {
      if (seen.add(id)) {
        targets.add(id);
      }
    }

    return _run<BatchResult>(
      id: '*',
      stage: () {
        final List<Arrangement> next = _copyItems();
        int succeeded = 0;
        int skipped = 0;
        final List<Arrangement> changed = <Arrangement>[];
        for (final String messageId in targets) {
          final int index = _indexOfMessageIn(next, messageId);
          if (index < 0) {
            skipped++;
            continue;
          }
          final Arrangement current = next[index];
          // 只收消息：手动创建的安排没有原文、没有来源，进回收站没有意义。
          if (!current.hasMessage) {
            skipped++;
            continue;
          }
          // 已经在回收站里的再删一次是幂等无操作，不刷新保留期。
          if (current.messageState == MessageState.recycle) {
            skipped++;
            continue;
          }
          final Arrangement recycled = current.copyWith(
            messageState: MessageState.recycle,
            deletedAt: now ?? AppClock.now(),
            recycleSource: RecycleSource.message,
            recycleRetentionPolicy: RecycleRetentionPolicy.current7,
          );
          next[index] = recycled;
          changed.add(recycled);
          succeeded++;
        }
        return _Staged<BatchResult>(
          next: next,
          result: BatchResult(
            requested: targets.length,
            succeeded: succeeded,
            skipped: skipped,
          ),
          // 关联安排不动，所以这里**不**重排清单（不像 recycleAll）。
          commit: changed.isEmpty
              ? null
              : repositoryBatchSave(
                    changed,
                    'recycled_from_message_batch',
                    detailBuilder: (Arrangement a) =>
                        'message -> recycle（批量删除，关联安排不动）',
                  ),
        );
      },
    );
  }

  /// 撤销「删除」：把消息从回收站拿回来，回到删除前的样子。
  ///
  /// 用于删除后那条 3 秒提示条上的「撤销」。恢复的秘密在于
  /// [arrangementState] 从来没被回收站改动过：
  /// - 原来没安排 → 回到 `pending · none`（继续待处理）；
  /// - 原来有安排 → 回到 `processed · active`（已处理 + 安排还在）。
  ///
  /// 这条路径**不建任何安排**，与 [restoreFromRecycle] 是两件事：
  /// 一个是「我刚才误删了，退回去」，一个是「把这条消息重新做成清单安排」。
  Future<bool> undoRecycle(String messageId) {
    _ensureSeeded();
    final int found = _indexOfMessage(messageId);
    if (found < 0) {
      return Future<bool>.value(false);
    }
    if (_items![found].messageState != MessageState.recycle) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: messageId,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, messageId);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement a = next[index];
        if (a.messageState != MessageState.recycle) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement restored = a.copyWith(
          messageState: a.arrangementState == ArrangementState.none
              ? MessageState.pending
              : MessageState.processed,
          clearDeletedAt: true,
          clearRecycleSource: true,
          clearRecyclePolicy: true,
        );
        next[index] = restored;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(restored, 'recycle_undone'),
        );
      },
    );
  }

  /// 从回收站恢复到清单。
  ///
  /// - 原安排只是软删除 → 复用原 id 重新激活；
  /// - 原安排从未生成或已被永久删除 → 用同一条记录（id 不变）新建安排；
  /// - 已有 `active` 安排 → 不重复创建，直接返回它。
  Future<Arrangement?> restoreFromRecycle(
    String messageId, {
    ArrangementType? type,
    String? title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) {
    _ensureSeeded();
    final int found = _indexOfMessage(messageId);
    if (found < 0) {
      return Future<Arrangement?>.value(null);
    }
    final Arrangement current = _items![found];
    final bool alreadyActive = current.isActive;
    // 走到「要新建」那条路时，类型和名称是必需的：缺了就返回 null，
    // 不去猜一个默认类型——猜出来的类型会直接写进数据库。
    if (!alreadyActive && (type == null || title == null)) {
      return Future<Arrangement?>.value(null);
    }
    return _run<Arrangement?>(
      id: messageId,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, messageId);
        if (index < 0) {
          return _Staged<Arrangement?>(next: next, result: null);
        }
        final Arrangement a = next[index];
        if (a.isActive) {
          // 已有有效安排：只把它撤回清单，**一个字段都不覆盖**。
          // 所以这里不读 [type] / [title]——调用方不必为「已有安排」这条路径
          // 编造一个类型出来（B2 验收就是在这一点上抓到「虚构个人安排」）。
          final Arrangement revived = a.copyWith(
            messageState: MessageState.processed,
            clearDeletedAt: true,
          );
          next[index] = revived;
          return _Staged<Arrangement?>(
            next: next,
            result: revived,
            commit: _commitSave(revived, 'restored_from_recycle'),
          );
        }
        if (type == null || title == null) {
          return _Staged<Arrangement?>(next: next, result: null);
        }
        final Arrangement updated = a.copyWith(
          messageState: MessageState.processed,
          arrangementType: type,
          arrangementTitle: title,
          dueAt: dueAt,
          clearDueAt: dueAt == null,
          dueHasTime: dueHasTime,
          durationMinutes: durationMinutes,
          clearDuration: durationMinutes == null,
          arrangementState: ArrangementState.active,
          clearDeletedAt: true,
          note: note ?? a.note,
          // 恢复出来的安排同样算「已转化」：消息回到了已处理列表，
          // 并且重新挂上了有效安排。
          legacyMessageStatus: MessageStatus.converted,
          legacyConvertedToTask: true,
        );
        next[index] = updated;
        return _Staged<Arrangement?>(
          next: next,
          result: updated,
          commit: _commitSave(
            updated,
            'restored_from_recycle',
            detail: 'recycle -> active',
          ),
        );
      },
    );
  }

  /// 永久删除回收站里的记录。
  ///
  /// 如果它还挂着有效安排，只剥离消息字段——**删消息不该连带删计划**。
  Future<bool> purgeMessage(String messageId) {
    _ensureSeeded();
    if (_indexOfMessage(messageId) < 0) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: messageId,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, messageId);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement a = next[index];
        if (a.isActive) {
          // 消息永久删除，但安排还活着：只把消息字段清掉，这条记录变成手动安排。
          final Arrangement unlinked = a.copyWith(
            clearMessage: true,
            messageState: MessageState.processed,
            clearDeletedAt: true,
          );
          next[index] = unlinked;
          return _Staged<bool>(
            next: next,
            result: true,
            commit: _commitSave(
              unlinked,
              'message_purged',
              detail: 'message 已删除，安排保留',
              reorderTo: next,
            ),
          );
        }
        next.removeAt(index);
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitDelete(a.id, 'purged', reorderTo: next),
        );
      },
    );
  }

  /// 清理回收站里超过保留期的记录，返回清理条数。
  ///
  /// 期限按每条记录的 [RecycleRetentionPolicy] 取（见
  /// [Arrangement.recycleRetentionDays]）：新项 7 天，旧清单项沿用 30 天，
  /// 旧消息项 7 天；来源不明的历史项不进清理名单，也不猜期限。
  ///
  /// 两种删除路径不能混：
  /// - 清单侧项整行删除（安排与原消息一起消失，附件留痕迹给对账回收）；
  /// - 消息页侧项沿用原规则：消息没了，若还挂着有效安排则解绑后保留。
  ///
  /// 应用启动时和进入回收站时各调一次；每条独立事务，一条失败不连累其他条。
  Future<int> purgeExpired({DateTime? now, int? retentionDays}) async {
    _ensureSeeded();
    final DateTime at = now ?? AppClock.now();
    final List<String> expired = _items!
        .where((Arrangement a) =>
            a.isRecycled && a.isExpired(at, retentionDays: retentionDays))
        .map((Arrangement a) => a.id)
        .toList();
    for (final String id in expired) {
      final Arrangement? a = byId(id);
      if (a != null && a.purgeAsChecklist) {
        await purgeRecycledArrangement(id);
      } else {
        // 消息页删除的记录 id == messageId，保持既有「删消息不删安排」语义。
        await purgeMessage(id);
      }
    }
    return expired.length;
  }

  /// 适配器用：按消息对象整体覆写消息侧字段。
  ///
  /// 这是兼容层的唯一入口——旧 API 是 `setAt(index, message)`，
  /// 语义是"把这条消息换成新版本"，安排侧不能被顺手抹掉。
  ///
  /// [receipt] 非空时，去重回执与消息**在同一个事务里**写。
  /// 「消息更新了但回执没更新」会让下一次同标识的新通知找不到比对基准，
  /// 旧内容可能被覆盖。
  ///
  /// [guard] 是**提交前**的最后一道判断，在写队列的 stage 里执行：
  /// 调用方用它表达「只有这条消息此刻仍然满足某条件时，才允许改写」。
  /// 判断必须放在这里而不是调用方：从「看了一眼」到「真正写入」之间，
  /// 用户可能已经处理、转清单或删掉这条消息。
  Future<bool> applyMessage(
    InboxMessage message, {
    NotificationReceipt? receipt,
    bool Function(Arrangement current)? guard,
  }) {
    _ensureSeeded();
    final int found = _indexOfMessage(message.id);
    if (found < 0) {
      return Future<bool>.value(false);
    }
    final Arrangement current = _items![found];
    final bool backToPending = !(message.isConverted || message.isArchived);
    // 两条硬约束（事务前先判一次，事务里再判一次）：
    //   1. 回收站记录只能经 [restoreFromRecycle] 或 [purgeMessage] 离开；
    //   2. 还有 `active` 安排时不能退回「没有安排」，那会凭空丢一条清单记录。
    if (backToPending &&
        (current.messageState == MessageState.recycle ||
            current.arrangementState == ArrangementState.active)) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: message.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfMessageIn(next, message.id);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement a = next[index];
        if (guard != null && !guard(a)) {
          // 排队期间状态变了（被处理 / 转了清单 / 进了回收站 / 内容对不上）：
          // 一个字都不改，把判断结果如实交给调用方。
          return _Staged<bool>(next: next, result: false);
        }
        Arrangement updated = a.copyWith(
          originalText: message.detail,
          messageSummary: message.summary,
          notificationTitle: message.notificationTitle,
          messageLines: message.messageLines,
          notificationExtraText: message.notificationExtraText,
          notificationRevision: message.notificationRevision,
          notificationKey: message.notificationKey,
          bodyMerged: message.bodyMerged,
          messageLinesUnknown: message.messageLinesUnknown,
          origin: message.origin,
          receivedAt: message.receivedAt,
          legacyMessageStatus: message.status,
          legacyConvertedToTask: message.convertedToTask,
        );

        if (message.isConverted || message.isArchived) {
          updated = updated.copyWith(messageState: MessageState.processed);
        } else {
          // 退回「待处理」：撤销转化 / 撤销删除走这条。
          //
          // 但这不能是无条件的——否则页面只要塞一个「待处理」的旧快照，
          // 就能把已删除的安排复活、把回收站里的消息拽回待处理。
          if (a.messageState == MessageState.recycle) {
            return _Staged<bool>(next: next, result: false);
          }
          if (a.arrangementState == ArrangementState.active) {
            return _Staged<bool>(next: next, result: false);
          }
          updated = updated.copyWith(
            messageState: MessageState.pending,
            arrangementState: ArrangementState.none,
            clearDeletedAt: true,
          );
        }
        next[index] = updated;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            updated,
            'message_updated',
            receipt: receipt,
          ),
        );
      },
    );
  }

  /// 适配器用：按原下标插回一条消息（撤销删除）。
  Future<void> insertMessage(
    int index,
    InboxMessage message, {
    // 项目五：这条消息是用户手动录的，还是从 Android 系统通知里收的。
    // 默认 manual —— 除通知收取外所有调用方都不用改，也不会被误标。
    CaptureChannel captureChannel = CaptureChannel.manual,
    // 项目五：通知去重回执。给了它就与消息**在同一个事务里**写，
    // 保证「消息写进去了、回执没写进去」这种半截状态不会出现。
    NotificationReceipt? receipt,
  }) {
    _ensureSeeded();
    return _run<void>(
      id: message.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final Arrangement arrangement = _fromMessage(
          message,
          captureChannel: captureChannel,
        );
        next.insert(_centralIndexOfMessageSlotIn(next, index), arrangement);
        return _Staged<void>(
          next: next,
          result: null,
          commit: _commitSave(
            arrangement,
            'message_inserted',
            reorderTo: next,
            receipt: receipt,
          ),
        );
      },
    );
  }

  /// 通知收取专用：插入一条系统通知消息，**同 messageId 已存在就跳过**。
  ///
  /// 与 [insertMessage] 的区别只有一个，但很关键：判重发生在写队列的 stage
  /// 里，与真正的写入是同一个同步片段。放在外面先 `byMessageId` 再插入，
  /// 两次并发 pull（启动时一次、回到前台一次）会各自查到「没有」，
  /// 于是同一段内容被存两条。
  ///
  /// 返回 `false` 表示这条消息已经在库里（重试 / 重放 / 两次并发），
  /// 调用方应当把它当成重复处理，**不要**再写第二条。
  Future<bool> insertNotificationMessage(
    InboxMessage message, {
    NotificationReceipt? receipt,
  }) {
    _ensureSeeded();
    return _run<bool>(
      id: message.id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        if (_indexOfMessageIn(next, message.id) >= 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement arrangement = _fromMessage(
          message,
          captureChannel: CaptureChannel.notification,
        );
        next.insert(_centralIndexOfMessageSlotIn(next, 0), arrangement);
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            arrangement,
            'message_inserted',
            reorderTo: next,
            receipt: receipt,
          ),
        );
      },
    );
  }

  /// 适配器用：删除一条消息记录。
  Future<bool> removeMessage(String messageId) => purgeMessage(messageId);

  // ---------------------------------------------------------------------------
  // 写：AI 建议
  // ---------------------------------------------------------------------------

  /// 确认一条 AI 建议：虚线变实线，正式进入清单 / 概览 / 日历。
  ///
  /// B6 起**不再叫 `confirmStudyPlan`**：建议不是第四种类型，它就是一条
  /// 「还没被认下」的考试 / 任务 / 个人安排。确认动作只发生两件事：
  ///
  /// 1. `isAiSuggested = false`（建议 → 正式）；
  /// 2. 允许顺便改类型（[asType]）——AI 猜成「任务」，用户觉得其实是考试，
  ///    确认的那一刻就该能改，而不是先确认再编辑两步走。
  ///
  /// 确认之后它自动出现在三处，因为三处读的是同一份
  /// [confirmedArrangements]。
  Future<bool> confirmSuggestion(String id, {ArrangementType? asType}) {
    _ensureSeeded();
    final int found = _indexOf(id);
    if (found < 0) {
      return Future<bool>.value(false);
    }
    final Arrangement a = _items![found];
    if (!a.isActive || !a.isAiSuggested) {
      return Future<bool>.value(false);
    }
    // 没有类型就没法落进三类里的哪一类——不猜，原样不动。
    if (asType == null && a.arrangementType == null) {
      return Future<bool>.value(false);
    }
    return _run<bool>(
      id: id,
      stage: () {
        final List<Arrangement> next = _copyItems();
        final int index = _indexOfIn(next, id);
        if (index < 0) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement current = next[index];
        if (!current.isActive || !current.isAiSuggested) {
          return _Staged<bool>(next: next, result: false);
        }
        if (asType == null && current.arrangementType == null) {
          return _Staged<bool>(next: next, result: false);
        }
        final Arrangement confirmed = current.copyWith(
          isAiSuggested: false,
          arrangementType: asType ?? current.arrangementType,
        );
        next[index] = confirmed;
        return _Staged<bool>(
          next: next,
          result: true,
          commit: _commitSave(
            confirmed,
            'suggestion_confirmed',
            detail: 'isAiSuggested -> false',
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 重置
  // ---------------------------------------------------------------------------

  /// 恢复初始种子（「我的 → 数据管理 → 清理演示数据」）。
  Future<void> resetToSeed() {
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      _items = null;
      notifyListeners();
      return Future<void>.value();
    }
    // 接库时立刻重新播种并整表覆写：先置 null 再等下次读取，
    // 会让"清理"和"落库"之间出现一段库还是旧数据的窗口。
    final List<Arrangement> seed = _seed(AppClock.now());
    return _run<void>(
      id: '*',
      stage: () => _Staged<void>(
        next: seed,
        result: null,
        commit: () => repository.replaceAll(seed),
      ),
    );
  }

  /// 恢复测试使用的示例数据。
  ///
  /// 调用方有两个：三个兼容适配器的 `resetForTest()`，以及单元测试。
  /// 不加 `@visibleForTesting`：适配器在 lib 里调用它，加了反而会报
  /// 「只能在测试里用」的警告，而这条警告会掩盖真正的问题。
  void resetForTest() {
    _items = _seed(AppClock.now());
    _pending.clear();
    // 尾巴也要丢：上一个测试留下的 Future 属于它那个 Zone，
    // 留给下个测试会变成一条永远跑不完的队列（见 [_tail] 的注释）。
    _tail = null;
  }

  /// 断开持久化并回到纯内存模式。只给测试用。
  ///
  /// 生产代码里没有"退出数据库"这个动作：库一开就是到进程结束。
  @visibleForTesting
  void detachRepositoryForTest() {
    _repository = null;
    _items = null;
    _pending.clear();
    _lastWriteError = null;
    _tail = null;
  }

  // ---------------------------------------------------------------------------
  // 内部：索引与播种
  // ---------------------------------------------------------------------------

  int _indexOf(String id) => _indexOfIn(_items!, id);

  static int _indexOfIn(List<Arrangement> items, String id) {
    for (int i = 0; i < items.length; i++) {
      if (items[i].id == id) {
        return i;
      }
    }
    return -1;
  }

  int _indexOfMessage(String messageId) =>
      _indexOfMessageIn(_items!, messageId);

  static int _indexOfMessageIn(List<Arrangement> items, String messageId) {
    for (int i = 0; i < items.length; i++) {
      if (items[i].messageId == messageId) {
        return i;
      }
    }
    return -1;
  }

  /// 消息投影里的第 [messageIndex] 个位置，对应中央列表的哪个下标。
  static int _centralIndexOfMessageSlotIn(
    List<Arrangement> items,
    int messageIndex,
  ) {
    final List<int> indices = <int>[];
    for (int i = 0; i < items.length; i++) {
      if (items[i].hasMessage) {
        indices.add(i);
      }
    }
    if (messageIndex < indices.length) {
      return indices[messageIndex];
    }
    return indices.isEmpty ? 0 : indices.last + 1;
  }

  /// 生成一个不冲突的手动安排 id。
  ///
  /// 只用微秒时间戳不够：同一微秒里连建两条（批量导入、测试里的固定时钟）
  /// 会撞主键，而 [add] 在撞主键时是**覆盖**——第二条会悄悄吃掉第一条。
  String _nextManualId() {
    final String base = 'manual-${AppClock.now().microsecondsSinceEpoch}';
    if (_indexOf(base) < 0) {
      return base;
    }
    int suffix = 2;
    while (_indexOf('$base-$suffix') >= 0) {
      suffix++;
    }
    return '$base-$suffix';
  }

  /// 任务投影里的第 [taskIndex] 个位置，对应中央列表的哪个下标。
  static int _centralIndexOfTaskSlotIn(
    List<Arrangement> items,
    int taskIndex,
  ) {
    final List<int> indices = <int>[];
    for (int i = 0; i < items.length; i++) {
      final Arrangement a = items[i];
      if (a.isActive && a.arrangementType == ArrangementType.task) {
        indices.add(i);
      }
    }
    if (taskIndex < indices.length) {
      return indices[taskIndex];
    }
    return indices.isEmpty ? 0 : indices.last + 1;
  }

  Arrangement _fromMessage(
    InboxMessage message, {
    CaptureChannel captureChannel = CaptureChannel.manual,
  }) {
    return Arrangement(
      id: message.id,
      messageId: message.id,
      originalText: message.detail,
      messageSummary: message.summary,
      notificationTitle: message.notificationTitle,
      messageLines: message.messageLines,
      notificationExtraText: message.notificationExtraText,
      notificationRevision: message.notificationRevision,
      notificationKey: message.notificationKey,
      // 来源包名是「这条通知是谁」的一部分，必须一起落库：不落的话
      // 下一轮收取就分不清「同一应用再发一次」和「另一个应用发了同样的话」。
      originPackage: message.originPackage,
      bodyMerged: message.bodyMerged,
      messageLinesUnknown: message.messageLinesUnknown,
      origin: message.origin,
      captureChannel: captureChannel,
      receivedAt: message.receivedAt,
      messageState: message.isPending
          ? MessageState.pending
          : MessageState.processed,
      // 种子数据里那条「标了已转化但任务不存在」的消息（msg-003），
      // 只能落成「安排已删除」——这正是要求里「关联安排已删除」的那一档。
      arrangementState:
          message.isConverted ? ArrangementState.deleted : ArrangementState.none,
      legacyMessageStatus: message.status,
      legacyConvertedToTask: message.convertedToTask,
    );
  }

  /// 首次安装写入数据库的演示数据。
  ///
  /// 与纯内存模式用的是**同一个** [_seed]，所以"新装后的第一屏"和
  /// "项目一时的样子"完全一致——验收时看到的不是另一套数据。
  static List<Arrangement> buildInitialSeed({DateTime? now}) =>
      _seed(now ?? AppClock.now());

  /// 三份旧演示数据 → 一份中央列表。
  ///
  /// 顺序：消息 → 任务 → 日历独立事件。顺序不是随手定的：
  /// - 消息在前，`DemoInboxStore.items` 投影出来的顺序与旧种子一致；
  /// - 任务按种子顺序，清单页分组前的外观不变；
  /// - 日历独立事件最后，反正日历视图会重新排序。
  ///
  /// **不做的事**：不按 `origin` 反查消息去建立关联（消息 002 和任务 001
  /// 来源相同，但那只是"同一件事被两边演示到"，不是真的转化过——
  /// 硬连起来等于伪造用户操作）。
  static List<Arrangement> _seed(DateTime now) {
    final List<Arrangement> items = <Arrangement>[];

    for (final InboxMessage message in InboxMockData.items(now)) {
      items.add(ArrangementStore.instance._fromMessage(message));
    }

    for (final TaskItem task in TasksMockData.items(now)) {
      items.add(
        Arrangement(
          id: task.id,
          messageId: null,
          messageState: MessageState.processed,
          arrangementType: ArrangementType.task,
          arrangementTitle: task.title,
          dueAt: task.dueAt,
          dueHasTime: task.dueHasTime,
          startAt: task.startAt,
          durationMinutes: task.durationMinutes,
          isCompleted: task.isCompleted,
          arrangementState: ArrangementState.active,
          note: task.note,
          origin: task.origin,
          legacyPriority: task.priority,
          legacyCategory: task.category,
        ),
      );
    }

    for (final Arrangement seeded in CalendarSeedData.items(now)) {
      items.add(seeded);
    }

    return items;
  }
}

/// 一次写入的"待发布状态"。
///
/// [next] 是提交成功后要换上的完整列表；[commit] 是落库动作，
/// 为 null 表示没有库可写（纯内存模式）。
class _Staged<T> {
  const _Staged({required this.next, required this.result, this.commit});

  final List<Arrangement> next;
  final T result;
  final Future<void> Function()? commit;
}
