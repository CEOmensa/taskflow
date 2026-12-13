import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';

/// 一次写入尝试的结果。
enum TaskCommitStatus {
  /// 真的写进库了。
  created,

  /// 同一个请求之前已经写过。**没有再写第二条**。
  duplicate,

  /// 同一个请求正在写，这次调用被挡回。界面应保持"处理中"而不是报错。
  busy,

  /// 写失败（库异常 / 磁盘满）。库里没有任何新记录。
  failed,
}

class TaskCommitOutcome {
  const TaskCommitOutcome({
    required this.status,
    this.arrangement,
    this.message = '',
    this.reason,
  });

  final TaskCommitStatus status;
  final Arrangement? arrangement;
  final String message;
  final String? reason;

  bool get succeeded => status == TaskCommitStatus.created;

  /// 界面能不能说"已添加"。**只有 [TaskCommitStatus.created] 和
  /// [TaskCommitStatus.duplicate] 可以**——后者数据确实已经在库里了。
  bool get persisted =>
      status == TaskCommitStatus.created || status == TaskCommitStatus.duplicate;

  @override
  String toString() => 'TaskCommitOutcome(${status.name}, id=${arrangement?.id})';
}

/// 真正调用任务创建接口的那一层，负责**幂等**。
///
/// ## 为什么按请求 id 而不是按文本去重
///
/// 用户完全可能真心要两条一样的事（"每天早上交表"说两遍、两门课都叫"交作业"）。
/// 按文本去重会把这些合法请求吞掉；而按 `requestId` 去重才对应真正的
/// "同一次请求被执行了两遍"——例如用户手抖点了两次、或者界面重试。
///
/// ## 覆盖的时序
///
/// | 时序 | 行为 |
/// |---|---|
/// | 同一 requestId 并发两次 | 第二次拿 [TaskCommitStatus.busy]，不写库 |
/// | 写入成功后又来一次 | 拿 [TaskCommitStatus.duplicate]，返回**原记录** |
/// | 写入失败后重试 | 允许，库里没有残留，只会建一条 |
/// | 上一次失败但状态没清 | 失败时不登记 id，所以不会被误判成"已写过" |
///
/// **仍然没覆盖的**：进程被杀后重启。内存里的 requestId 会丢，那时
/// 同一次请求如果被重新发起，会建出第二条。要根治必须把 requestId 落库，
/// 本轮不做（见文档"未验证/已知限制"）。
class TaskCommitService {
  TaskCommitService({
    required Future<Arrangement> Function(String title, DateTime? dueAt, bool dueHasTime)
        createTask,
    Future<Arrangement> Function(String title, DateTime? dueAt, bool dueHasTime)? createExam,
    Future<Arrangement> Function(String title, DateTime? dueAt, bool dueHasTime)? createPersonal,
    bool Function(String id)? stillExists,
  })  : _createTask = createTask,
        _createExam = createExam,
        _createPersonal = createPersonal,
        _stillExists = stillExists;

  /// 绑到中央 Store 的实现。AI 助手用的就是这个。
  factory TaskCommitService.usingStore([ArrangementStore? store]) {
    final ArrangementStore target = store ?? ArrangementStore.instance;
    return TaskCommitService(
      createTask: (String title, DateTime? dueAt, bool dueHasTime) {
        return target.createArrangement(
          type: ArrangementType.task,
          title: title,
          dueAt: dueAt,
          dueHasTime: dueHasTime,
        );
      },
      createExam: (String title, DateTime? dueAt, bool dueHasTime) {
        return target.createArrangement(
          type: ArrangementType.exam,
          title: title,
          dueAt: dueAt,
          dueHasTime: dueHasTime,
        );
      },
      createPersonal: (String title, DateTime? dueAt, bool dueHasTime) {
        return target.createArrangement(
          type: ArrangementType.personal,
          title: title,
          dueAt: dueAt,
          dueHasTime: dueHasTime,
        );
      },
      stillExists: (String id) => target.byId(id) != null,
    );
  }

  final Future<Arrangement> Function(String title, DateTime? dueAt, bool dueHasTime)
      _createTask;
  final Future<Arrangement> Function(String title, DateTime? dueAt, bool dueHasTime)?
      _createExam;
  final Future<Arrangement> Function(String title, DateTime? dueAt, bool dueHasTime)?
      _createPersonal;

  /// 重复请求时用来确认"那条还在不在"。为空表示不做这项检查。
  ///
  /// 需要它的原因：用户完全可能在助手建完之后把那条删了，然后手抖又发一次
  /// 同样的请求。这时正确行为是**不复活**，并且界面不能给一个点进去 404 的卡片。
  final bool Function(String id)? _stillExists;

  /// requestId → 已落库的安排 id。
  final Map<String, String> _committed = <String, String>{};

  /// 最近一次落库的安排，用于"重复请求"时还原返回值。
  final Map<String, Arrangement> _byId = <String, Arrangement>{};

  /// 正在写入的 requestId。
  final Set<String> _inFlight = <String>{};

  /// 本次会话是否已经为这个请求写过。
  bool isCommitted(String requestId) => _committed.containsKey(requestId);

  /// 新建对话 / 重新开始时清空。**只在用户显式开新对话时调用**：
  /// 随便清会让"重试"重新变成"新请求"，把幂等保护拆掉。
  void reset() {
    _committed.clear();
    _byId.clear();
    _inFlight.clear();
  }

  Future<TaskCommitOutcome> commit({
    required String requestId,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    ArrangementType type = ArrangementType.task,
  }) async {
    final String? doneId = _committed[requestId];
    if (doneId != null) {
      final Arrangement? existing = _byId[doneId];
      final bool Function(String id)? stillExists = _stillExists;
      if (stillExists != null && !stillExists(doneId)) {
        // 之前确实写过，但用户已经删了。**不复活**，也不给一张点不开的卡片。
        return TaskCommitOutcome(
          status: TaskCommitStatus.duplicate,
          arrangement: null,
          message: '这条之前加过，现在已经被删掉了',
          reason: 'committed_but_removed',
        );
      }
      if (existing != null) {
        return TaskCommitOutcome(
          status: TaskCommitStatus.duplicate,
          arrangement: existing,
          message: '这条已经加过了',
          reason: 'already_committed',
        );
      }
      // 记录在、对象不在：不可能由正常路径产生，但也不能当成"没写过"
      // 再建一条。宁可说"已经加过"，让用户自己去清单看一眼。
      return TaskCommitOutcome(
        status: TaskCommitStatus.duplicate,
        arrangement: null,
        message: '这条已经加过了',
        reason: 'committed_without_snapshot',
      );
    }

    if (_inFlight.contains(requestId)) {
      return const TaskCommitOutcome(
        status: TaskCommitStatus.busy,
        message: '正在保存，请稍等',
        reason: 'in_flight',
      );
    }

    _inFlight.add(requestId);
    try {
      final create = switch (type) {
        ArrangementType.exam => _createExam,
        ArrangementType.personal => _createPersonal,
        ArrangementType.task => _createTask,
      };
      if (create == null) {
        return const TaskCommitOutcome(
          status: TaskCommitStatus.failed,
          message: '暂时无法保存这种类型的事项',
          reason: 'unsupported_type',
        );
      }
      final Arrangement saved = await create(title, dueAt, dueHasTime);
      // 落库之后才登记：写失败时不会留下一个"已写过"的假记录。
      _committed[requestId] = saved.id;
      _byId[saved.id] = saved;
      return TaskCommitOutcome(
        status: TaskCommitStatus.created,
        arrangement: saved,
        message: '已添加到清单',
      );
    } on LocalWriteException catch (error) {
      return TaskCommitOutcome(
        status: TaskCommitStatus.failed,
        message: error.userMessage,
        reason: 'write_failed',
      );
    } catch (error) {
      // 别的异常也不能吞成成功。原始错误不进用户文案。
      return TaskCommitOutcome(
        status: TaskCommitStatus.failed,
        message: LocalWriteException.message,
        reason: 'unexpected',
      );
    } finally {
      _inFlight.remove(requestId);
    }
  }
}
