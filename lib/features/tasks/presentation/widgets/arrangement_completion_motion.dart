import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../shared/data/arrangement_store.dart';
import '../../../../shared/models/arrangement.dart';

/// 完成动效的三段时长（B5 抽成共享常量）。
///
/// V2.10 概览合并后清单是唯一调用方，但时长仍集中在这里定义：
/// 勾选手感是跨页面共享的契约，日后日历或别的入口要做同款动效时不必再抄一遍。
///
/// 1. [kCompletionHold]：勾选圆环弹一下、卡片原地换成已完成样式，
///    让人看清自己点中了哪一条（含删除线 + 「已完成」标签）；
/// 2. [kCompletionCollapse]：高度压到 0 + 淡出，后面的卡片往上补位；
/// 3. [kCompletionEntrance]：在「已完成」分组里展开淡入，避免凭空出现。
const Duration kCompletionHold = Duration(milliseconds: 600);
const Duration kCompletionCollapse = Duration(milliseconds: 240);
const Duration kCompletionEntrance = Duration(milliseconds: 200);

/// 动效播完之后给用户的一句话 + 一个「撤销」入口。
///
/// 由页面决定怎么呈现（SnackBar），共享层只负责说「该说什么、撤销做什么」。
typedef CompletionFeedback = void Function(String message, VoidCallback? onUndo);

/// 一张「原地停留」的卡片。
///
/// 为什么需要它：勾选会立刻改数据源，而分组是从数据源算出来的，于是卡片
/// 会在**同一帧**里跳到「已完成」——用户根本来不及看见自己点中了。
/// 这里把刚勾选的卡片暂时留在原分组（数据已改，渲染位置还留在原处），
/// 等停留时间过去、收起动画播完，才让它落进新分组。
///
/// 泛型 [G] 是「分组键」：清单用六组枚举、概览用五组枚举，
/// 两个页面各自定义，动效层不关心具体有哪几组。
class CompletionGhost<G> {
  CompletionGhost({
    required this.item,
    required this.group,
    required this.index,
    required this.nextId,
    required this.collapse,
  });

  /// 切换**之后**的快照（已带完成标记），用来画原位的已完成样式。
  final Arrangement item;

  /// 切换**之前**所在的分组，卡片必须回这一组停留。
  final G group;

  /// 切换前在该分组里的下标，仅用于同组多张卡排序。
  final int index;

  /// 切换前跟在它后面的那张卡的 id，null 表示它是该组最后一张。
  final String? nextId;

  final AnimationController collapse;

  /// 停留计时器；已开始收起时为 null（此时不再接受「反悔」）。
  Timer? timer;
}

/// 三类安排通用的完成动效控制器（B5 起清单页与概览页共用）。
///
/// ## 它负责什么
///
/// - 「原地停留 → 收起 → 展开淡入」的时序与曲线；
/// - 停留期内的「再点一次 = 反悔」；
/// - 数据被别处改动时清理对不上的停留卡片（[reconcile]）；
/// - 把停留卡片按原位置插回分组（[insertGhosts]）。
///
/// ## 它不负责什么
///
/// 分组规则、组头文案、排序——那些是各页面自己的事（清单六组、概览五组）。
/// 共享层只共享「点完之后那段动画怎么演」，不共享「列表怎么分」。
///
/// ## 用法
///
/// ```dart
/// final motion = ArrangementCompletionMotion<_MyGroup>(
///   vsync: this,
///   store: ArrangementStore.instance,
///   onFeedback: _showSnack,
/// );
/// motion.addListener(() => setState(() {}));
///
/// // build 里
/// final groups = _splitGroups(...);
/// motion.insertGhosts(groups);
/// ... motion.wrap(ArrangementCard(...), arrangement.id)
/// ```
class ArrangementCompletionMotion<G> extends ChangeNotifier {
  ArrangementCompletionMotion({
    required this.vsync,
    required this.store,
    required this.onFeedback,
    this.onStorageError,
  });

  final TickerProvider vsync;
  final ArrangementStore store;

  /// 提示条回调：文案 + 撤销动作（null 表示不需要撤销）。
  final CompletionFeedback onFeedback;

  /// 本地保存失败时的回调（页面负责弹「本地保存失败」）。
  ///
  /// 为 null 时至少会在调试日志里留下痕迹；**不会**假装成功。
  final VoidCallback? onStorageError;

  final Map<String, CompletionGhost<G>> _ghosts = <String, CompletionGhost<G>>{};
  final Map<String, AnimationController> _entering =
      <String, AnimationController>{};

  /// 正在提交中的 id（同一张卡片不接受第二次点击）。
  final Set<String> _inFlight = <String>{};

  /// 正在原地停留的卡片（key = 安排 id），供页面插回原分组。
  Map<String, CompletionGhost<G>> get ghosts =>
      Map<String, CompletionGhost<G>>.unmodifiable(_ghosts);

  bool contains(String id) => _ghosts.containsKey(id);

  bool get isEmpty => _ghosts.isEmpty;

  /// 勾选 / 取消勾选一条安排。
  ///
  /// [group] / [index] / [nextId] 描述它**切换前**的位置，由页面用同一套
  /// 分组函数算出来。三者缺一，卡片就只能「原地跳一下然后消失」。
  ///
  /// [reduceMotion] 为 true（系统开了「减少动画」）时跳过位移动效，
  /// 但完成状态与文字反馈一样不少——无障碍不是「功能打折」。
  ///
  /// ## 时序（V2.8 R1 修复后，不能调换）
  ///
  /// ```
  /// 点击 → 卡片显示「处理中」→ await 落库
  ///      → 成功：停留动效 + 「已标记完成」
  ///      → 失败：卡片回原样 + 「本地保存失败」（不播动画、不说成功）
  /// ```
  ///
  /// 修复前是「先播动画、先提示完成，再排队写库」，进程被杀时界面在说假话。
  Future<void> toggle(
    Arrangement arrangement, {
    required G group,
    required int index,
    required String? nextId,
    required bool reduceMotion,
  }) async {
    if (_inFlight.contains(arrangement.id)) {
      return;
    }
    final CompletionGhost<G>? held = _ghosts[arrangement.id];
    if (held != null) {
      // 停留期内再点一次 = 反悔，等同撤销；收起动画已经开始就忽略，
      // 避免半张卡片突然弹回来。
      if (held.timer != null) {
        await _cancelHeld(arrangement.id, revert: true);
      }
      return;
    }

    final bool toCompleted = !arrangement.isCompleted;

    _inFlight.add(arrangement.id);
    final bool ok;
    try {
      ok = await store.toggle(arrangement.id);
    } on LocalWriteException {
      onStorageError?.call();
      return;
    } finally {
      _inFlight.remove(arrangement.id);
    }

    if (!ok) {
      // 这期间被别处删掉了：不播完成动画，也不说「已完成」。
      onFeedback('这条安排已经不在了', null);
      return;
    }

    if (reduceMotion) {
      onFeedback(
        toCompleted ? '已标记完成' : '已恢复为待完成',
        () => undo(arrangement),
      );
      return;
    }

    final AnimationController collapse = AnimationController(
      vsync: vsync,
      duration: kCompletionCollapse,
    );
    final CompletionGhost<G> entry = CompletionGhost<G>(
      // 用**切换后**的快照画卡片：停留期间它必须已经显示删除线与「已完成」。
      item: arrangement.copyWith(isCompleted: toCompleted),
      group: group,
      index: index,
      nextId: nextId,
      collapse: collapse,
    );

    _ghosts[arrangement.id] = entry;
    notifyListeners();
    onFeedback(
      toCompleted ? '已标记完成' : '已恢复为待完成',
      () => undo(arrangement),
    );

    entry.timer = Timer(kCompletionHold, () {
      if (identical(_ghosts[arrangement.id], entry) == false) {
        return;
      }
      // 停留结束：从这里开始才允许「反悔」失效，收起是不可逆的一小段。
      entry.timer = null;
      entry.collapse.forward().whenComplete(() {
        if (identical(_ghosts[arrangement.id], entry) == false) {
          return;
        }
        // 收起完成 → 交给新分组，并给它一段展开动画。
        final AnimationController entrance = AnimationController(
          vsync: vsync,
          duration: kCompletionEntrance,
        );
        _ghosts.remove(arrangement.id);
        _entering[arrangement.id] = entrance;
        notifyListeners();
        entrance.forward().whenComplete(() {
          if (_entering[arrangement.id] != entrance) {
            return;
          }
          _entering.remove(arrangement.id);
          notifyListeners();
          _disposeAfterFrame(entrance);
        });
        _disposeAfterFrame(collapse);
      });
    });
  }

  /// 撤销：把停留中的卡片直接取消，或把已经落进「已完成」的安排翻回去。
  ///
  /// 两条路径都只翻 `isCompleted`，不碰类型、来源、原文、日期与耗时——
  /// 撤销「完成」不该顺手改掉别的东西。
  ///
  /// 撤销同样要落库：提示语只在提交成功后出现。
  Future<void> undo(Arrangement arrangement) async {
    if (_ghosts.containsKey(arrangement.id)) {
      await _cancelHeld(arrangement.id, revert: true);
      return;
    }
    try {
      final bool ok = await store.toggle(arrangement.id);
      if (!ok) {
        onFeedback('这条安排已经不在了', null);
        return;
      }
    } on LocalWriteException {
      onStorageError?.call();
      return;
    }
    onFeedback('已撤销 · 回到原来的分组', null);
  }

  /// 数据源被别处改动（详情页勾选、删除、撤销）时，把对不上的停留卡片丢掉。
  ///
  /// 不清理会怎样：详情页把已经勾过的安排改回未完成，列表里那张停留卡
  /// 还停在「已完成」样式上，几百毫秒后才收起来——中间这段时间界面在说假话。
  void reconcile() {
    if (_ghosts.isEmpty) {
      return;
    }
    final List<String> stale = <String>[];
    _ghosts.forEach((String id, CompletionGhost<G> entry) {
      final Arrangement? current = store.byId(id);
      if (current == null ||
          !current.isActive ||
          current.isCompleted != entry.item.isCompleted) {
        stale.add(id);
      }
    });
    if (stale.isEmpty) {
      return;
    }
    for (final String id in stale) {
      final CompletionGhost<G>? entry = _ghosts.remove(id);
      if (entry == null) {
        continue;
      }
      entry.timer?.cancel();
      _disposeAfterFrame(entry.collapse);
    }
    notifyListeners();
  }

  /// 把停留中的卡片按切换前的落点插回各自分组。
  ///
  /// 用「原来跟在它后面的那张卡」定位，而不是用下标：期间若有别的卡片
  /// 收起或被删掉，下标早就偏了。
  void insertGhosts(Map<G, List<Arrangement>> groups) {
    if (_ghosts.isEmpty) {
      return;
    }
    final List<CompletionGhost<G>> ordered = _ghosts.values.toList()
      ..sort((CompletionGhost<G> a, CompletionGhost<G> b) =>
          a.index.compareTo(b.index));
    for (final CompletionGhost<G> ghost in ordered) {
      final List<Arrangement>? bucket = groups[ghost.group];
      if (bucket == null) {
        continue;
      }
      final int at = ghost.nextId == null
          ? bucket.length
          : bucket.indexWhere((Arrangement a) => a.id == ghost.nextId);
      bucket.insert(at < 0 ? bucket.length : at, ghost.item);
    }
  }

  /// 给卡片套上收起 / 展开的包装（没有动效时原样返回）。
  Widget wrap(Widget card, String id) {
    final CompletionGhost<G>? held = _ghosts[id];
    if (held != null) {
      // 收起：高度 1→0 与淡出同步，下面的卡片因此是一点点往上补位，
      // 而不是等动画结束才整体跳一下。
      return SizeTransition(
        sizeFactor: Tween<double>(begin: 1, end: 0).animate(
          CurvedAnimation(parent: held.collapse, curve: Curves.easeInOutCubic),
        ),
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0).animate(held.collapse),
          child: card,
        ),
      );
    }
    final AnimationController? entering = _entering[id];
    if (entering != null) {
      // 落进新分组：展开 + 淡入，避免凭空出现把下面的内容顶一下。
      return SizeTransition(
        sizeFactor:
            CurvedAnimation(parent: entering, curve: Curves.easeOutCubic),
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: entering, child: card),
      );
    }
    return card;
  }

  /// 取消一张停留卡片。[revert] 为 true 时同时把完成状态翻回去。
  ///
  /// 翻回去同样要落库：只有提交成功才说「已恢复为待完成」。
  Future<void> _cancelHeld(String id, {required bool revert}) async {
    final CompletionGhost<G>? entry = _ghosts.remove(id);
    if (entry == null) {
      return;
    }
    entry.timer?.cancel();
    notifyListeners();
    _disposeAfterFrame(entry.collapse);
    if (!revert) {
      return;
    }
    try {
      final bool ok = await store.toggle(id);
      if (!ok) {
        onFeedback('这条安排已经不在了', null);
        return;
      }
    } on LocalWriteException {
      onStorageError?.call();
      return;
    }
    onFeedback('已恢复为待完成', null);
  }

  /// 控制器可能还被树上的 [SizeTransition] 引用着，等这一帧画完再释放。
  void _disposeAfterFrame(AnimationController controller) {
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  @override
  void dispose() {
    for (final CompletionGhost<G> entry in _ghosts.values) {
      entry.timer?.cancel();
      entry.collapse.dispose();
    }
    _ghosts.clear();
    _inFlight.clear();
    for (final AnimationController controller in _entering.values) {
      controller.dispose();
    }
    _entering.clear();
    super.dispose();
  }
}
