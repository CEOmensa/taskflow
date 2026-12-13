/// 系统通知 → 待处理消息（项目五；V2.18 可靠性专项重写）。
///
/// ## 这一层为什么在 Dart
///
/// 「这条通知是不是重复」「正文取哪一段」「谁说了哪句」「旧消息要不要改」
/// 全是判断，判断就一定会出错，出错就必须能写测试。把它们放在 Kotlin 里，
/// 只能靠真机手点验证；放在 Dart 里，[CapturedNotification] 是普通对象，
/// 任何组合都能在测试里造出来。
///
/// ## 三条不许越界
///
/// 1. **不猜**：群名只认 `MessagingStyle.conversationTitle`，发送人只认
///    每条结构化消息自带的 sender。正文里那句「张三：你好」是文本，不是字段。
/// 2. **不改写**：正文原样保存（含空行、表情、标点），不做规则替换。
///    多个字段合并时**只去掉完全重复的行**，不重排任何一句。
/// 3. **不静默丢**：解析不出正文的算 `skipped`，写库失败的算 `failed`，
///    重复的算 `duplicated`，暂存读不出的算 `corrupt`——每一档都能被界面
///    说出来，也能被下一次收取重试。
///
/// ## V2.18 改了什么
///
/// - 逐条保存结构化消息（正文 / 发送人 / 时间），多发送人不再合并署名；
/// - 正文不再「选一个字段就丢其余」，其他字段独有的行会补在后面；
/// - 同一通知的内容变化不再只记一次数：能就地扩展的就地扩展，
///   不能的就**另存一条**，旧记录一个字都不动；
/// - 暂存改为「写库成功后再确认删除」，中途失败的消息下次还能重试。
library;

import 'dart:convert';

import '../../shared/data/arrangement_store.dart';
import '../../shared/models/arrangement.dart';
import '../../shared/models/inbox_message.dart';
import '../../shared/models/message_line.dart';
import '../models/notification_receipt.dart';
import '../repositories/repositories.dart';
import 'captured_notification.dart';
import 'notification_gateway.dart';
import 'notification_content_policy.dart';
import 'notification_review_repository.dart';
import 'notification_source_catalog.dart';
import 'notification_title.dart';

/// 内容指纹相同的两条通知，在多久之内算"同一条"。
///
/// 十分钟：足够覆盖"应用连发两次同一句话"（微信重复推送、重连补发），
/// 又短到不会把「同一个人下午又说了一遍」吞掉。
///
/// **双侧**生效：key 缺失时按内容指纹判重，key 存在时认回旧消息也要落在
/// 这个窗口里。只判一侧会让系统时间被改动过的记录永远匹配或永远匹配不上。
const Duration kDuplicateContentWindow = Duration(minutes: 10);

/// `copyWith` 里"这个参数没传"的哨兵：可空字段要能显式清空。
const Object _unset = Object();

/// 这条通知**确定**读不懂。
///
/// ## 只有它才能触发「确认删除暂存」
///
/// 收取分两段：
///
/// 1. **解析段**：只读已经拿在手里的字段，不碰任何 I/O。
///    这一段抛 [NotificationParseException]，说明这份内容本身自相矛盾
///    （例如没有来源包名），**再读一遍还是一样**，所以可以确认删除暂存。
/// 2. **处理段**：查回执、写回执、写消息，全都会碰数据库。
///    这一段出任何错（含未知异常）都**不能**确认删除暂存——项留在原地，
///    下次重试。
///
/// 解析段抛出**别的**异常时同样按处理失败处理：我们分不清是数据的问题
/// 还是代码的问题，不能拿「不确定」当「确定」去删数据。
class NotificationParseException implements Exception {
  const NotificationParseException(this.reason);

  /// 判定理由。**不含通知内容**，只写「哪一项不对」。
  final String reason;

  @override
  String toString() => 'NotificationParseException($reason)';
}

/// 一次收取的结果。
///
/// 每一档都要能单独回答「为什么我的消息没多 / 没变」。
class NotificationIngestReport {
  const NotificationIngestReport({
    this.added = 0,
    this.extended = 0,
    this.superseded = 0,
    this.duplicated = 0,
    this.unparsable = 0,
    this.skipped = 0,
    this.held = 0,
    this.failed = 0,
    this.corrupt = 0,
    this.stuck = 0,
    this.readFailed = 0,
    this.unknownFailed = 0,
    this.legacyPending = 0,
    this.legacyError,
    this.legacyHalted = false,
    this.legacyHeldBack = 0,
    this.quarantinePruneDeferred = false,
    this.quarantinePruneFailed = false,
    this.idMissing = 0,
    this.idMismatch = 0,
    this.retryPending = 0,
    this.ackError,
    this.error,
  });

  /// 新进入待处理的消息条数。
  final int added;

  /// 同一通知追加了内容、**就地扩展**了原消息的条数（原文只增不减）。
  final int extended;

  /// 同一通知内容被替换、旧记录保留、**另存为新消息**的条数。
  final int superseded;

  /// 完全重复、跳过的条数。
  final int duplicated;

  /// **明确**无法解析的条数。
  ///
  /// 只有「这份内容本身自相矛盾」（例如没有来源包名）才算这一档：
  /// 再读一遍还是一样，所以可以确认删除暂存项。
  /// 数据库查询、回执读写、消息写入、未知异常**都不算**——
  /// 它们一律进 [failed]，暂存项留在原地等重试。
  final int unparsable;

  /// 解析出来但没有可保存文本的条数。
  final int skipped;

  /// 已保存到待确认或过滤区的通知数。
  final int held;

  /// 写库失败条数。**这些通知不会被丢弃**：暂存项没被确认删除，下次会重试。
  ///
  /// 这一档包括：数据库查询失败、回执读写失败、消息写入失败、未知异常。
  /// 只有「内容本身读不懂」才进 [unparsable]。
  final int failed;

  /// 原生暂存里读不出（密钥不可用 / 密文损坏 / JSON 坏了）的条数。
  ///
  /// 它们已被移到坏项目录，不会反复阻塞收取；内容无法恢复。
  final int corrupt;

  /// 读不出、**也没能移出**暂存目录的条数。
  ///
  /// 与 [corrupt] 分开：这些内容还在暂存里（没被删掉），下一轮会再试。
  /// 隔离失败不能被报成「已处理」或「已放弃」——那两种说法都会让用户
  /// 以为这轮已经收干净了。
  final int stuck;

  /// 文件读不出来（I/O 或权限）的条数。**原文件还在**，恢复后还会再收。
  ///
  /// 与 [corrupt] 分开：那是"确定读不出、已隔离"，这一档是"这次没读到"。
  /// 两者混在一起，用户会以为内容已经没了。
  final int readFailed;

  /// 处理时出现无法归类的异常的条数。
  ///
  /// 按"说不清"处理：**不当作损坏、不确认删除**，原文件留着等下一轮。
  /// 单列出来是因为它不代表内容坏了，也不代表这条通知消失。
  final int unknownFailed;

  /// 旧版本单文件队列里还没搬完的条数。
  ///
  /// 迁移遇到密钥不可用 / 写盘失败 / 暂存已满 / 某行格式当前处理不了会停在
  /// 原地保留旧文件：内容还在，只是这一轮没进来。这一档必须显式报出来。
  ///
  /// **它只是"剩余行数"**，不是"格式不支持的行数"：某一行读不全导致暂停时，
  /// 排在它后面、本身可能完全正常的行也一起停在那里，同样计入这个数。
  /// 所以界面不能说成"这 N 条格式都不支持"。
  final int legacyPending;

  /// 旧队列迁移没走完的原因码；null = 这一轮走得干净。
  ///
  /// 只写固定短语，**不含任何通知内容**。非空时 [legacyPending] 说明还有
  /// 多少条压在旧文件里。
  final String? legacyError;

  /// 旧队列的**后续**迁移已暂停，而且不会自己恢复。
  ///
  /// 为 true 的几种原因：进度被截断 / 无校验的旧格式 / 读不出 / 进度文件丢失 /
  /// 旧文件是否还在判断不了 / **至少一条旧内容的格式当前版本处理不了**。
  ///
  /// ## 三件它**不**表示的事（措辞不能越界）
  ///
  /// - **不是"本轮一条都没搬"**：暂停之前已经搬好、记过进度的行照样在本次
  ///   [added] 等计数里，界面不能把它说成"什么都没收到"；
  /// - **不是"进度损坏"**：那只是其中几种原因，格式不支持与进度无关；
  /// - **不是"所有剩余行都不支持"**：[legacyPending] 是剩余行数，排在那一行
  ///   后面的正常行也会一起停下，同样计在里面。
  ///
  /// 必须与「这一轮没搬完」分开说：后者下一轮接着搬，前者不会。
  /// 界面不能对它承诺"下次会再试"——那是一句保证不了的恢复承诺。
  final bool legacyHalted;

  /// 已经搬进新暂存、但**这一轮没交给上层**的旧队列条数。
  ///
  /// 它们证明不了「迁移进度记过这一条」（进度写不进去 / 进度文件本身不可信），
  /// 一旦写库并确认删除，而旧文件里还有同一行，下一轮就会再搬一遍。
  /// 所以留在暂存里挡住，等进度可写后自动恢复。
  ///
  /// 必须报出来：这批内容**确实在暂存里**、读得出来，只是这一轮不收取。
  /// 不报的话，用户只看到「旧内容原样保留」，不知道有一部分已经换了个地方待着。
  final int legacyHeldBack;

  /// 隔离目录超限、但为保住旧队列恢复证据（`bad/<id>.legacy`）而没有裁到
  /// 上限以内。
  ///
  /// 这是**取舍**：删掉证据会让本来能自动重建的一批变成永久暂停，所以宁可
  /// 让隔离目录大一点。但它同样**不是"清理完成"**——必须说出来，否则用户
  /// 只看到一切正常，实际上私有空间在涨。
  final bool quarantinePruneDeferred;

  /// 隔离目录这次**没能清理**（目录列不出来 / 该删的删不掉）。
  ///
  /// 与 [quarantinePruneDeferred] 分开：那个是主动取舍（为了保证据宁可超限），
  /// 这个是执行失败。说成同一件事，用户会以为"清理是按设计延后的"。
  final bool quarantinePruneFailed;

  /// 密文里没有 `entryId` 的条数：按文件名补上即可，属于可修复的历史形态。
  final int idMissing;

  /// 密文里的 `entryId` 与文件名不符的条数：**文件可能被换过**。
  ///
  /// 这些条目仍按文件名收取（内容是真的），但确认删除时用的是文件名，
  /// 不会牵连另一条文件。旧实现拿内容 ID 去确认，会删掉从没读过的条目。
  final int idMismatch;

  /// 「这轮没拿到确认结果」的条数：**确认状态未知或待核对**。
  ///
  /// 不能读成「这些项都还在暂存里」。原生可能已经删掉一部分才断的通道，
  /// 也可能一条都没动——Dart 这一侧看不到，所以只能如实报"没确认上"。
  ///
  /// 不影响数据正确性：这些项下次会被再读一遍，消息 id 与回执会把它认成
  /// 重复，**不会重复入库**。代价只是暂存多留一轮。
  final int retryPending;

  /// 确认环节的整体失败原因（通道异常、原生返回不合法）。
  ///
  /// 只写固定短语与异常类型，**不含任何通知内容**。非空时 [retryPending]
  /// 表示"这一批没确认上"，实际删没删、删了几条都**无法从这一侧断定**。
  /// 界面上写「确认状态未知」，不写「都还在」也不写「都删了」。
  final String? ackError;

  /// 整体失败原因（网关不可用、drain 抛错等）。
  ///
  /// 非空**不代表**其它各档都是 0：原生在报错之前可能已经把旧队列里的坏条目
  /// 隔离掉了（V2.18.4 补）。所以 [corrupt] / [legacyPending] / [legacyError]
  /// 这些"已经发生的事实"照样要读，[summary] 也会把它们附在错误后面。
  final String? error;

  bool get ok => error == null;

  /// 有实际变化：新建、就地扩展或另存更新。
  bool get changed => added > 0 || extended > 0 || superseded > 0;

  /// 「通知有更新」的总数（就地扩展 + 另存）。
  int get revisions => extended + superseded;

  int get total =>
      added +
      extended +
      superseded +
      duplicated +
      unparsable +
      skipped +
      held +
      failed +
      corrupt +
      stuck +
      readFailed +
      unknownFailed;

  /// 给用户看的一句话（界面直接用它，避免每处各写一套）。
  ///
  /// 错误优先，但**不吞掉这一轮已经发生的事实**：原生可能已经隔离了旧条目、
  /// 迁移也可能已经停住，只报一句"读取失败"会让用户以为什么都没发生。
  String get summary {
    if (error != null) {
      final List<String> facts = _failureFacts();
      if (facts.isEmpty) {
        return error!;
      }
      return '${error!} · ${facts.join(' · ')}';
    }
    // "没有新的系统通知"只在**真的什么都没发生**时才说。身份异常、裁剪失败
    // 这类事实与条数无关：一条新通知都没有时它们同样发生，不能说成"没事"。
    final String? identityFact = _identityFact();
    final String pruneFact = _pruneDeferredFact();
    final String pruneFailedFact = _pruneFailedFact();
    final bool onlyFacts =
        identityFact == null && pruneFact.isEmpty && pruneFailedFact.isEmpty;
    if (total == 0 &&
        ackError == null &&
        legacyPending == 0 &&
        legacyError == null &&
        onlyFacts) {
      return '没有新的系统通知';
    }
    final List<String> parts = <String>[];
    if (added > 0) {
      parts.add('新增 $added 条');
    }
    if (extended > 0) {
      parts.add('$extended 条通知追加了新内容');
    }
    if (superseded > 0) {
      parts.add('$superseded 条通知内容变了，已另存为新消息');
    }
    if (duplicated > 0) {
      parts.add('$duplicated 条重复已跳过');
    }
    if (skipped > 0) {
      parts.add('$skipped 条没有正文');
    }
    if (held > 0) {
      parts.add('$held 条已放入待确认与已过滤通知');
    }
    if (unparsable > 0) {
      parts.add('$unparsable 条无法解析');
    }
    if (corrupt > 0) {
      parts.add('$corrupt 条暂存内容无法读取，已跳过');
    }
    if (stuck > 0) {
      parts.add('$stuck 条暂存内容读不出且未能移出，仍留在暂存里');
    }
    if (readFailed > 0) {
      parts.add('$readFailed 条暂存这次读不出来，已保留，稍后重试');
    }
    if (unknownFailed > 0) {
      parts.add('$unknownFailed 条处理时出现异常，已保留，稍后重试');
    }
    if (identityFact != null) {
      parts.add(identityFact);
    }
    final String? legacyHint = _legacyHint();
    if (legacyHint != null) {
      parts.add(legacyHint);
    }
    if (pruneFact.isNotEmpty) {
      parts.add(pruneFact);
    }
    if (pruneFailedFact.isNotEmpty) {
      parts.add(pruneFailedFact);
    }
    if (failed > 0) {
      parts.add('$failed 条保存失败，已留在暂存里等下次重试');
    }
    if (ackError != null) {
      // 只陈述"没拿到确认结果"。删没删无法断定，所以不写"都还在"。
      parts.add('暂存确认状态未知（$ackError），下次会重新核对，重复的会被认出来');
    } else if (retryPending > 0) {
      parts.add('$retryPending 条暂存没删干净，下次会重新核对，重复的会被认出来');
    }
    if (parts.isEmpty) {
      return '没有新的系统通知';
    }
    return parts.join(' · ');
  }

  /// 整轮报错时仍然要如实说出来的"已经发生的事"。
  ///
  /// 只列**确实发生过**的：隔离成功了几条、几条读不出来、旧队列停在哪。
  /// 一条都没有就返回空表，界面只显示错误本身——不能为了"信息丰富"编一句。
  List<String> _failureFacts() {
    final List<String> facts = <String>[];
    if (corrupt > 0) {
      facts.add('$corrupt 条暂存内容无法读取，已跳过');
    }
    if (stuck > 0) {
      facts.add('$stuck 条暂存内容读不出且未能移出，仍留在暂存里');
    }
    if (readFailed > 0) {
      facts.add('$readFailed 条暂存这次读不出来，已保留，稍后重试');
    }
    if (unknownFailed > 0) {
      facts.add('$unknownFailed 条处理时出现异常，已保留，稍后重试');
    }
    final String? identityFact = _identityFact();
    if (identityFact != null) {
      facts.add(identityFact);
    }
    final String? legacyHint = _legacyHint();
    if (legacyHint != null) {
      facts.add(legacyHint);
    }
    final String pruneFact = _pruneDeferredFact();
    if (pruneFact.isNotEmpty) {
      facts.add(pruneFact);
    }
    final String pruneFailedFact = _pruneFailedFact();
    if (pruneFailedFact.isNotEmpty) {
      facts.add(pruneFailedFact);
    }
    return facts;
  }

  /// 条目编号与文件名对不上时的那句话。
  ///
  /// 两档分开说：缺编号是**可修复的历史形态**（旧格式没有这个字段）；
  /// 对不上则意味着**文件可能被换过**，用户需要知道有这回事。
  /// 两档都按文件名处理——内容是真的，不丢；确认删除只针对读到的那一个文件。
  String? _identityFact() {
    final List<String> items = <String>[];
    if (idMissing > 0) {
      items.add('$idMissing 条暂存条目没有编号，已按文件名补上');
    }
    if (idMismatch > 0) {
      items.add('$idMismatch 条暂存的编号与文件名不一致，已按文件名处理（文件可能被改动过）');
    }
    if (items.isEmpty) {
      return null;
    }
    return items.join('；');
  }

  /// 隔离目录**没能清理**（目录读不出 / 删不掉）时的那句话。
  ///
  /// 与「为了保证据暂不清理」分开：那是取舍，这是失败。两种都不该说成
  /// 「已清理」，但原因不同，用户能做的事也不同。
  String _pruneFailedFact() {
    if (!quarantinePruneFailed) {
      return '';
    }
    return '隔离目录这次没能清理（目录读不出或文件删不掉），仍占用空间，下一轮再试';
  }

  /// 隔离目录没按容量裁到上限以内的那句话。
  ///
  /// 只在真的发生时才出现。措辞必须点明**原因**（旧队列还没搬完、里面的原文
  /// 是恢复证据）和**取舍**（宁可多占空间也不删证据），不能写成"已清理"。
  String _pruneDeferredFact() {
    if (!quarantinePruneDeferred) {
      return '';
    }
    return '隔离目录超过保留上限；其中保留的旧版本原文是恢复依据，'
        '暂时没有按容量清理（可能仍然超限）';
  }

  /// 旧队列迁移这一档该怎么跟用户说。
  ///
  /// ## 为什么必须分开写
  ///
  /// 原来只有一句「还有 N 条没搬完，下次会再试」。但迁移停住的原因里，
  /// 有的是**下次真的会再试**（密钥暂时不可用、暂存满了、写盘失败），
  /// 有的**永远不会自己恢复**（进度记录被截断 / 无校验的旧格式 / 读不出）。
  /// 对后者说"下次会再试"就是一句保证不了的承诺，用户会一直等。
  ///
  /// 所以按原因码分别措辞，并且**只陈述已经发生的事实**。
  ///
  /// 措辞上刻意避免三类保证（V2.18.6）：
  ///
  /// - 不保证"不会重复"——那要看进度是否可信，而这一档恰恰是进度不可信时的
  ///   界面，替它打包票就等于把不确定说成确定；
  /// - 不保证"一定会自动恢复"——停住的那几种不会；
  /// - 不保证"内容可读"——暂存里的密文能不能解开，这一侧根本没验证过。
  String? _legacyHint() {
    final int n = legacyPending;
    final String? base;
    switch (legacyError) {
      case null:
        base = n > 0 ? '旧版本暂存还有 $n 条没搬完，下一轮会接着搬' : null;
      case 'legacy_progress_truncated':
      case 'legacy_progress_unverified':
      case 'legacy_progress_unreadable':
        // 这几种都是"进度证明不了完整或读不出"，这一轮一行都没搬。
        // 不会自己恢复：能做的是等后续版本或人工核对，不能对用户许诺。
        base =
            '旧版本暂存的迁移进度无法验证完整性，已暂停搬迁；'
            '旧内容（$n 条）仍原样保留在原文件里，未被删除、也未被改写';
      case 'legacy_first_run_ambiguous':
        // 进度与「开始过」标记都不在，磁盘上却留着迁移产物。两种历史留下的
        // 文件完全一样，代码不猜：停下、保留，并给出可执行的核对方式。
        base =
            '旧版本暂存的迁移进度和「开始过」标记都不存在，但暂存里留有迁移副本，'
            '无法判断是新升级还是进度丢失，已暂停搬迁；'
            '旧内容（$n 条）仍原样保留在原文件里，未被删除';
      case 'legacy_progress_lost':
        // 进度文件不见了，但旁证表明这一批迁移曾经写过进度。
        // 说不清哪几行已经入库，所以停住；不能承诺"不会重复"。
        base =
            '旧版本暂存的迁移进度文件已不存在，无法核对哪几条已经收过，已暂停搬迁；'
            '旧内容（$n 条）仍原样保留在原文件里，未被删除';
      case 'legacy_presence_unknown':
        // 连"旧文件还在不在"都判断不了（路径读不出 / 被别的东西占住）。
        base =
            '无法确认旧版本暂存文件是否还在（读取异常），已暂停搬迁；'
            '暂存里已有的内容不受影响';
      case 'legacy_rebuild_unproven':
        // 进度坏了，本来想按文件重建；但暂存里那份副本证明不了"完整、且是
        // 这一条"（空文件 / 半份 / 别的条目 / 与隔离原文不符）。
        // 这时删旧文件就会把唯一完好的内容弄丢，所以停下来。
        base =
            '旧版本暂存的迁移进度无法验证完整性，暂存里保存的副本也无法确认'
            '是否完整，已暂停搬迁；旧内容（$n 条）仍原样保留在原文件里';
      case 'legacy_read_failed':
        base = '旧版本暂存文件这次读不出来，本轮没有搬迁任何一条；旧文件未被删除';
      case 'spool_full':
        base = '暂存已满，旧版本还有 $n 条没搬完；腾出空间后的下一轮会接着搬';
      case 'legacy_delete_failed':
        base = '旧版本队列已全部搬完，但旧文件删除失败；内容不受影响，下次只重试删除';
      case 'legacy_quarantine_failed':
        base = '旧版本暂存有 $n 条既搬不出也隔离不了，已原样保留，下一轮再试';
      case 'keystore_unavailable':
        base = '系统密钥暂时不可用，旧版本暂存还有 $n 条没搬完，下一轮再试';
      case 'legacy_retry_later':
        base = '旧版本暂存有 $n 条这次读不出来，已保留，下一轮再试';
      case 'legacy_content_unsupported':
        // 旧版本用系统 JSON 读得出来，当前版本的阅读器读不全（未加引号的键、
        // 尾逗号、尾部还有内容等旧写法）。**不是损坏**：不能隔离，也不能删。
        // 这一档不会因为时间过去而变好，所以不写"下一轮再试"。
        //
        // 三处必须写准（V2.18.9）：
        // 1. **至少一条**，不是"这 n 条都这样"——n 是剩余行数，排在它后面
        //    的正常行也被一起停下，同样计在 n 里；
        // 2. 不说成"进度损坏"：格式不支持与迁移进度无关，那是另一类原因；
        // 3. 不说成"本轮一条都没搬"：暂停之前搬好的行照常收取，本次摘要里
        //    的新增/更新条数就是证据。所以只描述"在它这里停下、后面的没再搬"。
        base =
            '旧版本暂存里至少有一条内容的格式当前版本处理不了（旧版本可以读），'
            '迁移在它这里暂停，排在后面的行这次没有再搬；'
            '剩余 $n 条仍原样保留在原文件里，未删除、未隔离';
      case 'write_failed':
        base = '旧版本暂存还有 $n 条没写进暂存，已保留，下一轮再试';
      default:
        base = '旧版本暂存迁移未完成（$legacyError），还有 $n 条待处理';
    }
    if (base == null) {
      return null;
    }
    final String held = _heldBackFact();
    return held.isEmpty ? base : '$base · $held';
  }

  /// 「已经搬进新队列、但这轮没交上去」的那几条。
  ///
  /// 它们是**事实**：文件确实在暂存里，内容读得出来，只是证明不了迁移进度
  /// 记过这一条。不说的话，用户只看到"旧内容原样保留"，不知道有一部分其实
  /// 已经换了地方待着、为什么迟迟不出现。
  ///
  /// 措辞按「停住」和「可继续」分开：进度永远证明不了的时候，写"稍后会自动
  /// 继续"就是一句保证不了的承诺。
  String _heldBackFact() {
    if (legacyHeldBack <= 0) {
      return '';
    }
    if (legacyHalted) {
      // 停住的原因不止"进度验证不了"（V2.18.9 起还包括某行格式处理不了）。
      // 措辞跟着原因走：不能把"格式不支持"顺口说成"迁移进度损坏"。
      final String reason = legacyError == 'legacy_content_unsupported'
          ? '旧队列迁移已暂停'
          : '迁移进度无法验证';
      return '另有 $legacyHeldBack 条已搬进新队列，因$reason，暂不收取';
    }
    // 进度这一轮是完整可用的，只是这几条还没记上：下一次迁移会补记，
    // 补记成功之后才会交给上层。这里写条件，不写"一定会收取"。
    return '另有 $legacyHeldBack 条已搬进新队列，等迁移把进度补记上之后才会收取';
  }

  NotificationIngestReport copyWith({
    int? corrupt,
    int? stuck,
    int? readFailed,
    int? unknownFailed,
    int? legacyPending,
    Object? legacyError = _unset,
    bool? legacyHalted,
    int? legacyHeldBack,
    bool? quarantinePruneDeferred,
    bool? quarantinePruneFailed,
    int? idMissing,
    int? idMismatch,
    int? unparsable,
    int? retryPending,
    String? ackError,
  }) {
    return NotificationIngestReport(
      added: added,
      extended: extended,
      superseded: superseded,
      duplicated: duplicated,
      unparsable: unparsable ?? this.unparsable,
      skipped: skipped,
      held: held,
      failed: failed,
      corrupt: corrupt ?? this.corrupt,
      stuck: stuck ?? this.stuck,
      readFailed: readFailed ?? this.readFailed,
      unknownFailed: unknownFailed ?? this.unknownFailed,
      legacyPending: legacyPending ?? this.legacyPending,
      legacyError: identical(legacyError, _unset)
          ? this.legacyError
          : legacyError as String?,
      legacyHalted: legacyHalted ?? this.legacyHalted,
      legacyHeldBack: legacyHeldBack ?? this.legacyHeldBack,
      quarantinePruneDeferred:
          quarantinePruneDeferred ?? this.quarantinePruneDeferred,
      quarantinePruneFailed:
          quarantinePruneFailed ?? this.quarantinePruneFailed,
      idMissing: idMissing ?? this.idMissing,
      idMismatch: idMismatch ?? this.idMismatch,
      retryPending: retryPending ?? this.retryPending,
      ackError: ackError ?? this.ackError,
      error: error,
    );
  }
}

/// 一条系统通知解析出来的消息草稿（还没写库）。
class NotificationMessageDraft {
  const NotificationMessageDraft({
    required this.id,
    required this.body,
    required this.summary,
    required this.origin,
    required this.receivedAt,
    required this.fingerprint,
    required this.packageName,
    this.notificationTitle = '',
    this.messageLines = const <MessageLine>[],
    this.extraText = '',
    this.bodyMerged = false,
    this.notificationKey = '',
    this.revision = 0,
    this.summarySource = BrowsingTitleSource.none,
  });

  final String id;
  final String body;

  /// 列表卡片上的短标题（本地生成，**不是**原文，也不是系统标题）。
  final String summary;

  /// [summary] 是哪来的：系统标题 / 正文主题 / 正文开头。
  final BrowsingTitleSource summarySource;

  /// 系统通知的原始标题，原样保留。
  ///
  /// 它常常是发送人或群名，所以**不能**当摘要；但它是系统给的事实，
  /// 详情页把它作为来源信息展示，并说明「未替你判断这是什么」。
  final String notificationTitle;

  /// 系统通知里携带的结构化消息（逐条带发送人与时间）。
  final List<MessageLine> messageLines;

  /// 结构化消息之外、系统另外提供的文本。
  final String extraText;

  /// 正文是否由多个字段合并而成。
  final bool bodyMerged;

  final MessageOrigin origin;
  final DateTime receivedAt;
  final String fingerprint;
  final String packageName;
  final String notificationKey;

  /// 同一通知的第几次内容变化；0 = 第一次收到。
  final int revision;

  /// 换一个 id 与序号（同一通知的后续更新另存时用）。
  NotificationMessageDraft revised({
    required String id,
    required int revision,
  }) {
    return NotificationMessageDraft(
      id: id,
      body: body,
      summary: summary,
      origin: origin,
      receivedAt: receivedAt,
      fingerprint: fingerprint,
      packageName: packageName,
      notificationTitle: notificationTitle,
      messageLines: messageLines,
      extraText: extraText,
      bodyMerged: bodyMerged,
      notificationKey: notificationKey,
      revision: revision,
      summarySource: summarySource,
    );
  }

  /// 转成消息记录。
  ///
  /// `status: review` 是「待用户确认」，不是「AI 提取中」——
  /// 本轮不跑任何识别，收进来就停在待处理。
  InboxMessage toInboxMessage() {
    return InboxMessage(
      id: id,
      origin: origin,
      summary: summary,
      detail: body,
      receivedAt: receivedAt,
      status: MessageStatus.review,
      notificationTitle: notificationTitle,
      messageLines: messageLines,
      notificationExtraText: extraText,
      notificationRevision: revision,
      notificationKey: notificationKey,
      originPackage: packageName,
      bodyMerged: bodyMerged,
    );
  }
}

/// 一条通知的正文组合结果。
///
/// [text] 是落库的 `original_text`；[lines] 是逐条展示用的结构化消息；
/// [extraText] 是结构化消息之外、又不重复的行。
class NotificationBody {
  const NotificationBody({
    required this.text,
    required this.lines,
    required this.extraText,
    required this.merged,
  });

  final String text;
  final List<CapturedMessageLine> lines;
  final String extraText;
  final bool merged;
}

/// 把一条系统通知解析成消息草稿。
///
/// [systemAppLabel] 是系统给的应用名（可能为空）。返回 null 表示这条通知
/// 没有任何可以保存的文本——不是错误，是系统本来就只发了一个空壳。
///
/// 抛出 [NotificationParseException] 表示这份内容**确定**读不懂
/// （见该异常的说明）：只有这种情况才可以确认删除暂存项。
NotificationMessageDraft? draftOf(
  CapturedNotification captured, {
  String? systemAppLabel,
}) {
  // 没有来源包名，这条通知就永远说不清是谁发来的——也就永远对不上
  // 任何一次去重。**这不是猜不猜的问题，是根本没法归属**，
  // 再读一遍还是这样，所以属于「明确不可解析」。
  if (captured.packageName.trim().isEmpty) {
    throw const NotificationParseException('通知没有来源包名');
  }

  final NotificationBody composition = bodyCompositionOf(captured);
  final bool allowEmpty = kAlwaysIncludeNotificationSources.contains(
    captured.packageName,
  );
  if (composition.text.trim().isEmpty && !allowEmpty) {
    return null;
  }

  final String fingerprint = fingerprintOf(captured);
  final _SenderSummary senders = _sendersOf(composition.lines);
  final String? group = _groupOf(captured);
  final String appName = appDisplayNameOf(captured.packageName, systemAppLabel);
  final BrowsingTitle title = browsingTitleOf(
    captured,
    body: composition.text,
    sender: senders.sender,
    groupName: group,
    appLabel: appName,
  );

  return NotificationMessageDraft(
    id: contentMessageIdOf(captured, fingerprint),
    body: composition.text,
    summary: composition.text.trim().isEmpty ? '通知正文不可用' : title.text,
    summarySource: title.source,
    notificationTitle: (captured.title ?? '').trim(),
    messageLines: <MessageLine>[
      for (final CapturedMessageLine line in composition.lines)
        MessageLine(
          text: line.text ?? '',
          sender: _clean(line.sender),
          sentAt: line.timestamp,
        ),
    ],
    extraText: composition.extraText,
    bodyMerged: composition.merged,
    notificationKey: captured.key ?? '',
    origin: MessageOrigin(
      app: messageSourceOf(captured.packageName),
      appName: appName,
      type: _typeOf(group, senders),
      groupName: group,
      sender: senders.sender,
      multipleSenders: senders.multiple,
    ),
    receivedAt: captured.postedAt,
    fingerprint: fingerprint,
    packageName: captured.packageName,
  );
}

/// 正文怎么来：**结构化消息打底，其他字段补独有的行**。
///
/// 旧规则是「在 bigText / text / textLines / messages 里挑字符最多的一段」。
/// 那解决了「`text` 只有最后一条」，但仍然会丢：`textLines` 可能含更早的
/// 历史行，`bigText` 可能带应用自己排的版，谁都不是永远最全。
///
/// 现在的规则：
///
/// 1. 有结构化消息 → 按系统给的顺序逐条拼接，作为主干；
///    没有 → 取字符最多的一段作为主干（并列时 bigText > text > textLines）。
/// 2. 其余字段逐行检查：**完全重复的行丢掉，独有的行原样补在末尾**。
///    比较时忽略空白差异，并剥掉「发送人：」前缀（系统常在摘要里加它）。
///
/// **不改写**：补进来的行一个字不动，也不与主干交错重排——系统没给顺序，
/// 我们就不编一个顺序。
NotificationBody bodyCompositionOf(CapturedNotification captured) {
  final List<CapturedMessageLine> lines = <CapturedMessageLine>[
    for (final CapturedMessageLine line in captured.messages)
      if ((line.text ?? '').trim().isNotEmpty) line,
  ];

  final List<String> candidates = <String>[
    captured.bigText ?? '',
    captured.text ?? '',
    _joinLines(captured.textLines),
  ];

  final Set<String> knownSenders = <String>{
    for (final CapturedMessageLine line in lines)
      if (_clean(line.sender) != null) _clean(line.sender)!,
  };

  String base;
  if (lines.isNotEmpty) {
    final String fromLines = lines
        .map((CapturedMessageLine line) => line.text ?? '')
        .join('\n');
    // 如果某个字段**完整覆盖**了全部结构化行、而且更长，就让它当主干：
    // 它保留了应用自己的分段（空行），比我们按行拼回去更接近原文。
    String covering = '';
    for (final String candidate in candidates) {
      if (candidate.trim().length <= fromLines.trim().length) {
        continue;
      }
      if (!_coversAll(candidate, lines, knownSenders)) {
        continue;
      }
      if (candidate.length > covering.length) {
        covering = candidate;
      }
    }
    base = covering.isEmpty ? fromLines : covering;
  } else {
    String best = '';
    int bestLength = 0;
    for (final String candidate in candidates) {
      final int length = candidate.trim().length;
      if (length > bestLength) {
        best = candidate;
        bestLength = length;
      }
    }
    base = best;
  }

  // 「额外文本」是相对**结构化消息**而言的：凡是能对到某条消息上的行，
  // 都不再重复列一遍。这样详情页「逐条消息 + 额外文本」不会出现同一句两次。
  final Set<String> lineSet = <String>{
    for (final CapturedMessageLine line in lines)
      _canonicalLine(line.text ?? '', knownSenders),
  };
  final Set<String> extraSeen = <String>{...lineSet};
  final List<String> extraLines = <String>[];
  for (final String candidate in candidates) {
    // 没有结构化消息时，主干就是某一个字段本身，不必再把它当成「额外文本」。
    if (lines.isEmpty && candidate == base) {
      continue;
    }
    for (final String rawLine in candidate.split('\n')) {
      if (rawLine.trim().isEmpty) {
        continue;
      }
      final String canonical = _canonicalLine(rawLine, knownSenders);
      if (canonical.isEmpty || _isRedundant(canonical, extraSeen)) {
        continue;
      }
      extraSeen.add(canonical);
      extraLines.add(rawLine);
    }
  }
  final String extraText = extraLines.join('\n');

  // 主干若是某个字段，它本身已经包含那些额外行；只有主干是「按行拼的」
  // 或额外行来自别的字段时才需要追加，避免同一句写两遍。
  final Set<String> baseSet = <String>{
    for (final String line in base.split('\n'))
      _canonicalLine(line, knownSenders),
  };
  final List<String> append = <String>[
    for (final String line in extraLines)
      if (!_isRedundant(_canonicalLine(line, knownSenders), baseSet)) line,
  ];
  final String text = append.isEmpty ? base : '$base\n${append.join('\n')}';

  return NotificationBody(
    text: text,
    lines: lines,
    extraText: extraText,
    merged: extraText.isNotEmpty,
  );
}

/// 候选字段是否覆盖了全部结构化行。
bool _coversAll(
  String candidate,
  List<CapturedMessageLine> lines,
  Set<String> senders,
) {
  final List<String> candidateLines = <String>[
    for (final String line in candidate.split('\n'))
      if (line.trim().isNotEmpty) _canonicalLine(line, senders),
  ];
  for (final CapturedMessageLine line in lines) {
    final String target = _canonicalLine(line.text ?? '', senders);
    if (target.isEmpty) {
      continue;
    }
    final bool covered = candidateLines.any(
      (String candidateLine) =>
          candidateLine == target || candidateLine.contains(target),
    );
    if (!covered) {
      return false;
    }
  }
  return true;
}

/// 这一行是否没有带来新信息。
///
/// 三种情况算重复：完全一样、被已有某行包含（短摘要）、
/// 去掉末尾省略号后被已有行以它开头（截断预览，例如「明天…」）。
bool _isRedundant(String canonical, Set<String> seen) {
  if (seen.contains(canonical)) {
    return true;
  }
  for (final String existing in seen) {
    if (existing.contains(canonical)) {
      return true;
    }
  }
  final String withoutEllipsis = canonical
      .replaceFirst(RegExp(r'(…+|\.{2,}|。{2,})$'), '')
      .trim();
  if (withoutEllipsis.isEmpty || withoutEllipsis == canonical) {
    return false;
  }
  if (seen.contains(withoutEllipsis)) {
    return true;
  }
  for (final String existing in seen) {
    if (existing.startsWith(withoutEllipsis)) {
      return true;
    }
  }
  return false;
}

/// 逐行拼回正文：**保留中间的空行**，只去掉首尾的空行。
String _joinLines(Iterable<String> lines) {
  final List<String> all = lines.toList(growable: false);
  int start = 0;
  int end = all.length;
  while (start < end && all[start].trim().isEmpty) {
    start += 1;
  }
  while (end > start && all[end - 1].trim().isEmpty) {
    end -= 1;
  }
  if (start >= end) {
    return '';
  }
  return all.sublist(start, end).join('\n');
}

/// 只用于「是不是重复行」的比较：折叠空白、剥掉已知发送人前缀。
///
/// 返回值不用于展示——展示永远用原行。
String _canonicalLine(String line, Set<String> senders) {
  String value = line.trim();
  for (final String sender in senders) {
    for (final String sep in const <String>['：', ':']) {
      final String prefix = '$sender$sep';
      if (value.startsWith(prefix)) {
        value = value.substring(prefix.length);
        break;
      }
    }
  }
  return value.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 一条通知里的发送人汇总。
class _SenderSummary {
  const _SenderSummary({this.sender, this.multiple = false});

  /// 唯一发送人。只有「每条带正文的消息都有发送人、且全同」时才敢填。
  final String? sender;

  /// 出现了多位发送人。
  final bool multiple;
}

_SenderSummary _sendersOf(List<CapturedMessageLine> lines) {
  final List<CapturedMessageLine> withText = lines
      .where((CapturedMessageLine line) => (line.text ?? '').trim().isNotEmpty)
      .toList(growable: false);
  if (withText.isEmpty) {
    return const _SenderSummary();
  }
  final Set<String> senders = <String>{};
  bool everyLineHasSender = true;
  for (final CapturedMessageLine line in withText) {
    final String? sender = _clean(line.sender);
    if (sender == null) {
      everyLineHasSender = false;
    } else {
      senders.add(sender);
    }
  }
  if (senders.length >= 2) {
    return const _SenderSummary(multiple: true);
  }
  if (senders.length == 1 && everyLineHasSender) {
    return _SenderSummary(sender: senders.single);
  }
  // 有正文但发送人缺失（哪怕只有一条）：宁可写「未提供」，
  // 也不能把整段内容算到唯一那位发送人头上。
  return const _SenderSummary();
}

/// 群名：只认 `MessagingStyle.conversationTitle`。
String? _groupOf(CapturedNotification captured) {
  return _clean(captured.conversationTitle);
}

/// 群聊 / 私聊 / 未知。
///
/// - 多位发送人 → 群聊（结构上就不可能是私聊）；
/// - 有会话名、没有发送人 → 群聊（群消息摘要常不带发送人）；
/// - 会话名与发送人相同 → 私聊；
/// - 其余 → 未知，界面「有什么显示什么」。
MessageSourceType? _typeOf(String? group, _SenderSummary senders) {
  if (senders.multiple) {
    return MessageSourceType.group;
  }
  if (group == null) {
    return null;
  }
  if (senders.sender == null) {
    return MessageSourceType.group;
  }
  return group == senders.sender
      ? MessageSourceType.direct
      : MessageSourceType.group;
}

String? _clean(String? value) {
  if (value == null) {
    return null;
  }
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

// ---------------------------------------------------------------------------
// 指纹与身份
// ---------------------------------------------------------------------------

/// 内容指纹。
///
/// 参与计算的字段：包名、会话名、发送人、标题、正文、结构化消息行。
/// **会话名与发送人必须在里面**：否则不同群发同一句话会被当成同一条。
String fingerprintOf(CapturedNotification captured) {
  final StringBuffer buffer = StringBuffer()
    ..write(captured.packageName)
    ..write('\u0001')
    ..write(captured.conversationTitle ?? '')
    ..write('\u0001')
    // 指纹沿用 V2.17 的口径（最后一条消息的发送人）。换口径会让升级后
    // 老回执全部对不上，同一条通知被当成新内容再存一遍——去重身份必须稳定。
    ..write(_lastSenderOf(captured) ?? '')
    ..write('\u0001')
    ..write(captured.title ?? '')
    ..write('\u0001')
    ..write(captured.text ?? '')
    ..write('\u0001')
    ..write(captured.bigText ?? '')
    ..write('\u0001')
    ..write(captured.textLines.join('\u0002'))
    ..write('\u0001')
    ..write(
      captured.messages
          .map((CapturedMessageLine m) => m.fingerprintPart)
          .join('\u0002'),
    );
  return _hash64(buffer.toString());
}

/// 只给指纹用：最后一条带发送人的消息。
///
/// **不用于展示**。展示要看每一条自己的发送人，见 [_sendersOf]。
String? _lastSenderOf(CapturedNotification captured) {
  for (int i = captured.messages.length - 1; i >= 0; i--) {
    final String? sender = _clean(captured.messages[i].sender);
    if (sender != null) {
      return sender;
    }
  }
  return null;
}

/// 消息 id（第一条）。
///
/// - 有 `key`：身份 = 包名 + key。同一通知的更新都落在这一条上。
/// - 没有 `key`：身份 = 包名 + 内容指纹 + 发布时间。
///
/// **注意**：这是「这条通知是谁」的稳定身份，用作**回执的主键**。
/// 消息行用的 id 是 [contentMessageIdOf]（带内容指纹）——
/// 两者分开，是为了让「同一标识的新内容」永远不会撞上旧内容的 id。
String messageIdOf(CapturedNotification captured) {
  final String? key = captured.key;
  final String identity = (key != null && key.isNotEmpty)
      ? '${captured.packageName}\u0001key\u0001$key'
      : '${captured.packageName}\u0001fp\u0001${fingerprintOf(captured)}'
            '\u0001${captured.postedAt.millisecondsSinceEpoch}';
  return 'notif-${_hash64(identity)}';
}

/// 消息行用的 id：**通知身份 + 内容指纹**。
///
/// ## 为什么必须带内容指纹
///
/// 旧实现里，有 key 的通知第一条消息用的是 [messageIdOf]（只有包名 + key）。
/// 于是「同 key 的新内容」和「同 key 的旧内容」撞同一个 id：
/// 一旦回执没写成（写失败、库被清、升级前的老数据），
/// 新内容会被 `_insert` 判成「已存在」而**静默吞掉**——用户看到的是
/// 「新内容根本没进来」。
///
/// 带上内容指纹之后：
///
/// - 同一份内容重放 → 同一个 id → 被认成重复，**不会多出一条**；
/// - 同一标识的**新内容** → 不同的 id → 另存一条，**新内容一定可见**。
///
/// 于是「消息行」自己就是「这份内容有没有存过」的真相源，
/// 不再依赖回执表是否完好。
///
/// 没有 key 时额外带上发布时间：否则「上午说过一次、下午又说一次」
/// 会被并成一条。
String contentMessageIdOf(CapturedNotification captured, String fingerprint) {
  final String? key = captured.key;
  final String identity = (key != null && key.isNotEmpty)
      ? '${captured.packageName}\u0001content\u0001$key\u0001$fingerprint'
      : '${captured.packageName}\u0001content\u0001$fingerprint'
            '\u0001${captured.postedAt.millisecondsSinceEpoch}';
  return 'notif-${_hash64(identity)}';
}

/// 同一通知的「后续更新」消息 id。
///
/// 与 [contentMessageIdOf] 是同一个函数：同一段内容无论重放多少次、
/// 走哪条路径（首次入库 / 另存更新），都必须是同一个 id，
/// 否则重试就会多出一条消息。
String revisionMessageIdOf(CapturedNotification captured, String fingerprint) {
  return contentMessageIdOf(captured, fingerprint);
}

/// 64 位稳定哈希（两路 FNV-1a 32 拼接）。
String _hash64(String input) =>
    '${_fnv1a32(input)}${_fnv1a32('#taskflow\u0001$input')}';

String _fnv1a32(String input) {
  int hash = 0x811C9DC5;
  for (final int byte in utf8.encode(input)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

// ---------------------------------------------------------------------------
// 收取与入库
// ---------------------------------------------------------------------------

/// 一次收取里，一条通知落在哪一档。
///
/// **必须放在文件顶层**：Dart 不允许在类体里声明 enum（上一轮草稿的编译
/// 阻断就出在这里，14 条 error 全由它引起）。
enum _IngestKind {
  /// 新的消息。
  added,

  /// 同一通知追加了内容，就地扩展了原消息。
  extended,

  /// 同一通知内容被替换，旧记录保留、另存为新消息。
  superseded,

  /// 完全重复，不产生新记录。
  duplicated,
}

/// 一次收取的内部结果：给用户看的报告 + 可以确认删除的暂存项。
class _IngestOutcome {
  _IngestOutcome({required this.report, required this.ackable});

  final NotificationIngestReport report;
  final List<String> ackable;
}

/// 把暂存队列里的通知收进消息列表。
///
/// 依赖三样东西，都可替换（测试里塞 fake）：
/// - [NotificationListenerGateway]：拿原生暂存队列、确认删除；
/// - [NotificationReceiptRepository]：去重；
/// - [ArrangementStore]：写入（**唯一**可写数据源，不直接碰 SQLite）。
class NotificationIngest {
  NotificationIngest({
    required NotificationListenerGateway gateway,
    required NotificationReceiptRepository receipts,
    ArrangementStore? store,
    DateTime Function()? clock,
    NotificationReviewRepository? reviewRepository,
  }) : _gateway = gateway,
       _receipts = receipts,
       _store = store ?? ArrangementStore.instance,
       _clock = clock ?? DateTime.now,
       _reviewRepository = reviewRepository;

  static NotificationIngest? _instance;

  /// 全局实例。启动时由 [attach] 装配；未装配时返回 null。
  static NotificationIngest? get instance => _instance;

  /// 启动时装配。
  static NotificationIngest attach({
    required NotificationListenerGateway gateway,
    required NotificationReceiptRepository receipts,
    NotificationReviewRepository? reviewRepository,
  }) {
    final NotificationIngest created = NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      reviewRepository: reviewRepository,
    );
    _instance = created;
    return created;
  }

  /// 测试用：摘掉全局实例，别让一个用例的网关影响下一个用例。
  static void detachForTest() {
    _instance = null;
  }

  final NotificationListenerGateway _gateway;
  final NotificationReceiptRepository _receipts;
  final ArrangementStore _store;
  final DateTime Function() _clock;
  final NotificationReviewRepository? _reviewRepository;
  NotificationReviewRepository? get reviewRepository => _reviewRepository;

  /// 取走原生暂存队列并入库；**写库成功后才确认删除暂存项**。
  Future<NotificationIngestReport> pull() async {
    final NotificationDrainResult drained;
    try {
      drained = await _gateway.drain();
    } catch (error) {
      return NotificationIngestReport(error: '读取通知队列失败：${error.runtimeType}');
    }
    if (!drained.ok) {
      // 原生读队列本身失败：**不能**当成"没有新通知"。项还在暂存里，
      // 用户需要知道这一轮什么都没收到是故障，不是清空了。
      //
      // 但**这一轮已经发生的事**要一起留住：旧队列里的坏条目可能已经进了
      // 隔离目录，迁移也可能已经停住。只回一个错误，等于把这些事实抹掉，
      // 用户永远不知道那几条内容已经读不出来了。
      return NotificationIngestReport(
        error: drained.errorMessage ?? '读取通知队列失败',
        corrupt: drained.corrupt,
        stuck: drained.quarantineFailed,
        readFailed: drained.readFailed,
        unknownFailed: drained.unknownFailed,
        legacyPending: drained.legacyPending,
        legacyError: drained.legacyError,
        legacyHalted: drained.legacyHalted,
        legacyHeldBack: drained.legacyHeldBack,
        quarantinePruneDeferred: drained.quarantinePruneDeferred,
        quarantinePruneFailed: drained.quarantinePruneFailed,
        idMissing: drained.idMissing,
        idMismatch: drained.idMismatch,
        unparsable: drained.invalid,
      );
    }
    if (drained.items.isEmpty && drained.invalidEntryIds.isEmpty) {
      // 这一轮没有可处理的内容，但坏项/隔离失败/旧队列的条数照样要报。
      return NotificationIngestReport(
        corrupt: drained.corrupt,
        stuck: drained.quarantineFailed,
        readFailed: drained.readFailed,
        unknownFailed: drained.unknownFailed,
        legacyPending: drained.legacyPending,
        legacyError: drained.legacyError,
        legacyHalted: drained.legacyHalted,
        legacyHeldBack: drained.legacyHeldBack,
        quarantinePruneDeferred: drained.quarantinePruneDeferred,
        quarantinePruneFailed: drained.quarantinePruneFailed,
        idMissing: drained.idMissing,
        idMismatch: drained.idMismatch,
        unparsable: drained.invalid,
      );
    }
    final _IngestOutcome outcome = await _ingest(drained.items);
    return _acknowledge(
      outcome,
      corrupt: drained.corrupt,
      stuck: drained.quarantineFailed,
      readFailed: drained.readFailed,
      unknownFailed: drained.unknownFailed,
      legacyPending: drained.legacyPending,
      legacyError: drained.legacyError,
      legacyHalted: drained.legacyHalted,
      legacyHeldBack: drained.legacyHeldBack,
      quarantinePruneDeferred: drained.quarantinePruneDeferred,
      quarantinePruneFailed: drained.quarantinePruneFailed,
      idMissing: drained.idMissing,
      idMismatch: drained.idMismatch,
      invalid: drained.invalid,
      extraAckable: drained.invalidEntryIds,
    );
  }

  /// 用户主动点「同步当前通知」。**只有用户点了才会走这里**。
  Future<NotificationIngestReport> syncActive() async {
    final NotificationSyncResult result;
    try {
      result = await _gateway.syncActive();
    } catch (error) {
      return NotificationIngestReport(error: '同步当前通知失败：${error.runtimeType}');
    }
    if (!result.ok) {
      return NotificationIngestReport(error: result.errorMessage);
    }
    if (result.items.isEmpty) {
      return NotificationIngestReport(corrupt: result.corrupt);
    }
    final _IngestOutcome outcome = await _ingest(result.items);
    return _acknowledge(outcome, corrupt: result.corrupt);
  }

  /// 把一批已拿到的通知入库。测试直接调它；**不涉及暂存确认**。
  Future<NotificationIngestReport> ingestItems(
    List<CapturedNotification> items,
  ) async {
    final _IngestOutcome outcome = await _ingest(items);
    return outcome.report;
  }

  /// 逐条确认暂存项，并把结果如实写进报告。
  ///
  /// ## 为什么不再只看「删了几条」
  ///
  /// 一个数字回答不了一件事：这次到底清干净没有。原生回 2，可能是两条都删了，
  /// 也可能只是一条删了、另一条本来就不在；回一个比请求数大的值，说明回执
  /// 本身就不可信。所以现在按**逐项结果**对账：
  ///
  /// - `deleted` / `missing` → 这一条处理完了；
  /// - `invalid` / `failed` → 这一条没删掉，下一轮会再读到；
  /// - 回执里有请求名单之外的 ID、或删/缺自相矛盾 → 整体视为不可信，
  ///   按「确认状态未知」处理，并在 [NotificationIngestReport.ackError]
  ///   里说明，**不假装清干净，也不倒推成"一条都没删"**：
  ///   原生是删完之后才回结果的，结果不可信不代表没动手。
  Future<NotificationIngestReport> _acknowledge(
    _IngestOutcome outcome, {
    required int corrupt,
    int stuck = 0,
    int readFailed = 0,
    int unknownFailed = 0,
    int legacyPending = 0,
    String? legacyError,
    bool legacyHalted = false,
    int legacyHeldBack = 0,
    bool quarantinePruneDeferred = false,
    bool quarantinePruneFailed = false,
    int idMissing = 0,
    int idMismatch = 0,
    int invalid = 0,
    List<String> extraAckable = const <String>[],
  }) async {
    NotificationIngestReport report = outcome.report.copyWith(
      corrupt: corrupt,
      stuck: stuck,
      readFailed: readFailed,
      unknownFailed: unknownFailed,
      legacyPending: legacyPending,
      legacyError: legacyError,
      legacyHalted: legacyHalted,
      legacyHeldBack: legacyHeldBack,
      quarantinePruneDeferred: quarantinePruneDeferred,
      quarantinePruneFailed: quarantinePruneFailed,
      idMissing: idMissing,
      idMismatch: idMismatch,
      unparsable: outcome.report.unparsable + invalid,
    );
    final List<String> ackable = <String>[...outcome.ackable, ...extraAckable];
    if (ackable.isEmpty) {
      return report;
    }
    final NotificationAckResult result;
    try {
      result = await _gateway.ack(ackable);
    } catch (_) {
      // 确认失败不是数据丢失：项还在暂存里，下次会再读一遍，
      // 消息 id 与回执会把它认成重复。如实告诉用户，不假装清干净了。
      return report.copyWith(retryPending: ackable.length, ackError: '通道异常');
    }
    final AckReconciliation reconciled = result.reconcile(ackable);
    if (result.error != null) {
      return report.copyWith(
        retryPending: ackable.length,
        ackError: _safeAckReason(result.error!),
      );
    }
    return report.copyWith(
      retryPending: reconciled.unconfirmed,
      ackError: reconciled.consistent ? null : '原生的逐项结果与请求对不上',
    );
  }

  /// 原生错误码转一句给用户看的话。**只认固定短语**，不把原始字符串拼进去，
  /// 避免哪天原生把文件路径或包名塞进错误码。
  static String _safeAckReason(String code) {
    switch (code) {
      case 'ack_unsupported':
        return '当前环境不支持';
      case 'ack_unexpected':
        return '原生返回了无法识别的结果';
      default:
        return '确认操作失败';
    }
  }

  Future<_IngestOutcome> _ingest(List<CapturedNotification> items) async {
    // 应用名一次批量查：逐条查会把包管理器打成筛子。
    final Map<String, String?> labels = await _resolveLabels(items);

    int added = 0;
    int extended = 0;
    int superseded = 0;
    int duplicated = 0;
    int unparsable = 0;
    int skipped = 0;
    int held = 0;
    int failed = 0;
    final List<String> ackable = <String>[];

    for (final CapturedNotification captured in items) {
      // ---- 第一段：解析 ------------------------------------------------------
      // 这一段**不碰任何 I/O**（只读已经拿在手里的字段），所以它抛出的
      // [NotificationParseException] 一定来自内容本身，再读一遍还是一样，
      // 可以确认删除暂存项。其余异常一律按「处理失败」处理。
      NotificationMessageDraft? draft;
      try {
        draft = draftOf(captured, systemAppLabel: labels[captured.packageName]);
      } on NotificationParseException {
        unparsable += 1;
        _markAckable(ackable, captured);
        continue;
      } on FormatException {
        // 数据结构不对（字段类型错位）——同样确定，重读不会变好。
        unparsable += 1;
        _markAckable(ackable, captured);
        continue;
      } catch (_) {
        // 解析阶段的**未知**异常：分不清是数据的问题还是代码的问题，
        // 不能拿「不确定」当「确定」去删暂存。留着，下次重试。
        failed += 1;
        continue;
      }
      if (draft == null) {
        // 系统只给了个空壳：这一条处理完了，确认删掉，不必下次再读。
        skipped += 1;
        _markAckable(ackable, captured);
        continue;
      }

      // ---- 第二段：处理 ------------------------------------------------------
      // 数据库查询、回执读写、消息写入、未知异常都在这里。
      // **任何一种失败都不确认删除暂存**：项留在原地，下次重试。
      try {
        final NotificationDecision decision =
            kAlwaysIncludeNotificationSources.contains(captured.packageName)
            ? const NotificationDecision(
                NotificationDisposition.visible,
                'source.all',
                '该来源的通知全部保留',
              )
            : NotificationContentPolicy.classify(draft.body);
        final NotificationReviewRepository? review = _reviewRepository;
        if (review != null &&
            decision.disposition != NotificationDisposition.visible) {
          final existing = await _matchingReceipt(captured, draft);
          if (existing != null &&
              existing.contentFingerprint == draft.fingerprint) {
            duplicated += 1;
          } else {
            await review.hold(draft.id, captured, decision);
            held += 1;
          }
          _markAckable(ackable, captured);
          continue;
        }
        final _IngestKind kind = await _process(captured, draft);
        switch (kind) {
          case _IngestKind.added:
            added += 1;
            break;
          case _IngestKind.extended:
            extended += 1;
            break;
          case _IngestKind.superseded:
            added += 1;
            superseded += 1;
            break;
          case _IngestKind.duplicated:
            duplicated += 1;
            break;
        }
        // **全部写成功才确认删除**。回执写失败也算失败：
        // 那时消息与回执没有同时落地，暂存项必须留着重试。
        _markAckable(ackable, captured);
      } catch (_) {
        failed += 1;
      }
    }

    return _IngestOutcome(
      report: NotificationIngestReport(
        added: added,
        extended: extended,
        superseded: superseded,
        duplicated: duplicated,
        unparsable: unparsable,
        skipped: skipped,
        held: held,
        failed: failed,
      ),
      ackable: ackable,
    );
  }

  Future<NotificationReceipt?> _matchingReceipt(
    CapturedNotification captured,
    NotificationMessageDraft draft,
  ) async {
    if (captured.key != null && captured.key!.isNotEmpty) {
      return _receipts.findByIdentity(
        captured.packageName,
        notificationKey: captured.key,
      );
    }
    final receipt = await _receipts.findRecentByFingerprint(
      draft.fingerprint,
      since: captured.postedAt.subtract(kDuplicateContentWindow),
    );
    return receipt != null && _withinContentWindow(captured, receipt)
        ? receipt
        : null;
  }

  Future<void> restoreHeld(HeldNotification held) async {
    final NotificationMessageDraft? draft = draftOf(held.captured);
    if (draft == null) throw const FormatException('通知没有正文');
    final result = await _process(held.captured, draft);
    if (result == _IngestKind.duplicated) {
      final receipt = await _matchingReceipt(held.captured, draft);
      final current = receipt?.messageId == null
          ? null
          : _store.byMessageId(receipt!.messageId!);
      if (current == null ||
          current.messageState != MessageState.pending ||
          current.isRecycled) {
        throw StateError('该通知已经处理或删除');
      }
    }
    await _reviewRepository!.remove(held.id);
  }

  /// 处理一条通知（第二段）。返回它落在哪一档。
  ///
  /// **任何异常都往外抛**：调用方据此判定「处理失败」，
  /// 保留暂存项、等下次重试。这里绝不能自己吞异常。
  Future<_IngestKind> _process(
    CapturedNotification captured,
    NotificationMessageDraft draft,
  ) async {
    // 1) 先按通知身份找回执（包名 + 系统 key）。
    final NotificationReceipt? existing = await _receipts.findByIdentity(
      captured.packageName,
      notificationKey: captured.key,
    );
    if (existing != null) {
      if (existing.contentFingerprint == draft.fingerprint) {
        // 完全一样：重复，不产生第二条。
        //
        // ## 已知边界（不要说得比这更多）
        //
        // Android 的 notification key 会被应用复用，所以「同一 key、同一内容」
        // 在新事件里也可能再次出现。本版本**没有**按时间再切一刀：切成两条的
        // 代价是应用每次重发同一条通知都会多出一条消息，那比偶尔少一条更烦人，
        // 而且同样无法证明"这次真的是新的一条"。所以这里选择「视为同一条」，
        // 并在报告与文档里如实说明这条限制，不宣称所有相同内容都被区分开了。
        return _IngestKind.duplicated;
      }

      final Arrangement? stored = existing.messageId == null
          ? null
          : _store.byMessageId(existing.messageId!);
      if (stored != null) {
        // 新旧内容是「包含关系」：新内容没有丢掉任何旧行。
        // 就地扩展不覆盖任何东西——旧文本仍然完整地留在新正文里。
        //
        // **能不能扩展必须在一个串行边界里判**：这里看到的 [stored] 是快照，
        // 排队等写库的这段时间里用户可能已经处理、转清单或删掉这条消息。
        // 所以把判据交给 Store，在它执行 stage 的那一刻重新判一次。
        final NotificationReceipt receipt = _receiptFor(
          draft,
          captured,
          messageId: stored.id,
          revisions: existing.revisions + 1,
          existing: existing,
        );
        final bool updated = await _store.applyMessage(
          draft
              .revised(id: stored.id, revision: stored.notificationRevision)
              .toInboxMessage(),
          // 有数据库时，回执与消息在**同一个事务**里落库。
          receipt: _store.isPersistent ? receipt : null,
          guard: (Arrangement current) => _canExtendInPlace(current, draft),
        );
        if (updated) {
          if (!_store.isPersistent) {
            // 纯内存模式：没有库可写，回执退回单独写。
            await _writeReceipt(receipt);
          }
          return _IngestKind.extended;
        }
        // 返回 false：这条消息已被用户处理 / 转成清单 / 删除，或内容对不上。
        // 不能覆盖它，往下走「另存」那条路。
      }

      // 内容被替换 / 重新组织 / 旧消息已经处理过：**旧记录一个字不动**，
      // 新内容另存一条，用户两边都能看到。
      final NotificationMessageDraft revised = draft.revised(
        id: revisionMessageIdOf(captured, draft.fingerprint),
        revision: existing.revisions + 1,
      );
      final bool inserted = await _insert(
        revised,
        receipt: _receiptFor(
          draft,
          captured,
          messageId: revised.id,
          revisions: existing.revisions + 1,
          existing: existing,
        ),
      );
      // 同一个 id 已经在库里：说明这一段内容之前就存过（重试 / 重放）。
      return inserted ? _IngestKind.superseded : _IngestKind.duplicated;
    }

    // 2) 没有 key（或没查到）：用内容指纹 + 时间窗兜一层。
    //    只在这一档启用时间窗，避免把"隔天又说一遍"吞掉。
    if (captured.key == null || captured.key!.isEmpty) {
      final NotificationReceipt? sameContent = await _receipts
          .findRecentByFingerprint(
            draft.fingerprint,
            since: captured.postedAt.subtract(kDuplicateContentWindow),
          );
      if (sameContent != null && _withinContentWindow(captured, sameContent)) {
        return _IngestKind.duplicated;
      }
    }

    // 3) 旧版本留下的消息（id 口径不同）+ 回执丢了：按「同一通知 + 同一正文」
    //    认出来，补一条回执，不把同一段内容再存一遍。
    final Arrangement? legacy = _findSameNotificationContent(draft, captured);
    if (legacy != null) {
      await _repairReceipt(_receiptFor(draft, captured, messageId: legacy.id));
      return _IngestKind.duplicated;
    }

    // 4) 新建消息。
    final bool inserted = await _insert(
      draft,
      receipt: _receiptFor(draft, captured),
    );
    if (inserted) {
      return _IngestKind.added;
    }
    // id 已存在：这份内容之前就存过（重试 / 重放 / 回执丢了）。
    // **内容没丢，只是去重索引没建好**——补写一条回执。
    await _repairReceipt(_receiptFor(draft, captured));
    return _IngestKind.duplicated;
  }

  /// 无 key 时的时间窗是否真的覆盖这一次。
  ///
  /// 仓储只按 `posted_at >= since` 过滤，没有再管上限；如果库里存着一条
  /// **比这次更晚**的同指纹回执（例如用户改了系统时间），直接判重就会
  /// 把一条新消息吞掉。这里把窗口两侧都卡住。
  static bool _withinContentWindow(
    CapturedNotification captured,
    NotificationReceipt receipt,
  ) {
    final Duration gap = receipt.postedAt.difference(captured.postedAt).abs();
    return gap <= kDuplicateContentWindow;
  }

  /// 找一条「同一通知、同一正文」的旧消息（V2.17 / V2.18 首版留下的 id 口径）。
  ///
  /// ## 为什么需要它
  ///
  /// 本轮把消息 id 从「包名 + key」改成「包名 + key + 内容指纹」。老消息的 id
  /// 按新算法算不出来，所以「消息在库里、回执却丢了」时，新算法会认为这是
  /// 一段没见过的内容，再存一条——用户升级后看到两条一模一样的消息。
  ///
  /// ## 三档判据，每一档都先要求「来源相同」
  ///
  /// 0. **来源应用先过一遍**（V2.18.2 补）：正文相同、时间相近都不足以
  ///    证明是同一条——微信和 QQ 完全可以在同一分钟弹出同样一句话。来源
  ///    不同或无法证明来源，一律不认回。
  /// 1. V2.18 首版及以后：`notification_key` 已落库，比 key。**并且必须落在
  ///    双侧 [kDuplicateContentWindow] 之内**（V2.18.3 补）：key 会被应用复用，
  ///    「同 key + 同正文」隔几小时再出现，很可能是一次真正的新通知；不卡时间
  ///    就会把它当成旧消息吞掉，用户根本看不到。
  /// 2. V2.17 及更早：那一版**没有** `notification_key` 列（v7 才加），
  ///    只能退一步比「接收时间 + 群名 + 发送人」。这三样都是系统当时给的
  ///    事实，且与正文一起逐字相等时，才认为确实是同一条通知；
  ///    不同群发同一句话时群名不同，不会被并掉。
  ///
  /// 任何一条对不上就不合并：宁可多一条可见的重复，也不把不同内容并成
  /// 一条、更不覆盖用户已经改过的正文。
  ///
  /// 只读快照，与后续写入之间没有锁。最坏情况是并发下多出一条可见的重复，
  /// 不会丢内容，也不会覆盖用户操作。
  Arrangement? _findSameNotificationContent(
    NotificationMessageDraft draft,
    CapturedNotification captured,
  ) {
    final String? key = captured.key;
    for (final Arrangement item in _store.messages) {
      if (item.messageId == draft.id) {
        continue;
      }
      if (item.originalText != draft.body) {
        continue;
      }
      if (!_sameSourceApp(item, draft)) {
        continue;
      }
      final bool sameKey =
          key != null &&
          key.isNotEmpty &&
          item.notificationKey == key &&
          // 同 key 也要卡时间窗。key 是应用自己定的，会被复用：
          // 「同 key + 同正文」隔很久再出现时，把它当成旧消息就等于
          // 把一条真正的新通知吞掉——用户看不到，也不会知道。
          _storedWithinWindow(item, captured);
      final bool legacyShape =
          item.notificationKey.isEmpty &&
          item.receivedAt == captured.postedAt &&
          item.origin?.groupName == draft.origin.groupName &&
          item.origin?.sender == draft.origin.sender;
      if (sameKey || legacyShape) {
        return item;
      }
    }
    return null;
  }

  /// 库里那条消息的时间与这次通知的时间差是否在窗口内（**双侧**）。
  ///
  /// 用绝对值：系统时间被用户往前调过时，旧记录可能比这次还"晚"，
  /// 只判 `posted - stored <= 窗口` 会让这种记录永远匹配不上、或者永远匹配得上，
  /// 两种都不对。超出窗口就当作两条不同的事件；没有时间的旧记录也**不算**
  /// 落在窗口内——那是"不知道"，不能当成"就是它"。
  static bool _storedWithinWindow(
    Arrangement item,
    CapturedNotification captured,
  ) {
    final DateTime? storedAt = item.receivedAt;
    if (storedAt == null) {
      return false;
    }
    return storedAt.difference(captured.postedAt).abs() <=
        kDuplicateContentWindow;
  }

  /// 旧消息与新通知是不是**同一个来源应用**。
  ///
  /// ## 判据
  ///
  /// - 老记录有包名（v8 之后落的）：必须**逐字相等**。这是系统实际给的身份。
  /// - 老记录没有包名（v8 之前落的）：退回枚举比一层。枚举能区分
  ///   微信 / QQ / 钉钉这些常见应用；但多个应用都会落到
  ///   [MessageSource.other]，两边的 `other` **不能**当作"同一个应用"。
  /// - 拿不到任何来源：不认。
  ///
  /// 退回枚举这一档是**有损的**：两款都归到 `other` 的应用之间无法区分，
  /// 结果会是「多一条可见的重复」而不是「把别人的消息并进来」。这个取舍
  /// 是有意的——少一条比错一条难发现得多。
  static bool _sameSourceApp(Arrangement item, NotificationMessageDraft draft) {
    if (item.originPackage.isNotEmpty) {
      return item.originPackage == draft.packageName;
    }
    final MessageSource? stored = item.origin?.app;
    final MessageSource? incoming = draft.origin.app;
    if (stored == null || incoming == null) {
      return false;
    }
    if (stored == MessageSource.other || incoming == MessageSource.other) {
      // 枚举装不下的应用：两边都是 `other` 不代表是同一款应用。
      return false;
    }
    return stored == incoming;
  }

  /// 只有来自暂存、且处理结果已经确定的项才需要确认。
  void _markAckable(List<String> ackable, CapturedNotification captured) {
    final String? entryId = captured.entryId;
    if (entryId != null && entryId.isNotEmpty) {
      ackable.add(entryId);
    }
  }

  /// 新内容是否**完全包含**旧内容（可以就地扩展而不丢任何一行）。
  ///
  /// ## 判据：有序子序列 + 逐条严格相等
  ///
  /// 旧正文按行拆开，必须是**新正文按行拆开**的一个**有序子序列**：
  ///
  /// - **顺序**：旧行必须按原顺序出现在新正文里。顺序变了就说明
  ///   系统重排过内容，我们无法证明旧内容被完整保留 → 保守处理；
  /// - **次数**：同一句话出现两次，旧内容里两次，新内容里也得有两次
  ///   （子序列匹配天然满足：每个旧行只能配一个还没用过的新行）；
  /// - **空白与段落**：逐字比较。「你好」与「你好 」「A\nB」与「A\n\nB」
  ///   都不算同一个——排版变了就是内容变了，不能悄悄覆盖；
  /// - **发送人与时间**：旧记录有逐条信息时，新内容必须**也有**逐条信息，
  ///   且每一条的正文、发送人、时间都严格相等。缺发送人/缺时间也算
  ///   「无法证明」（旧数据没记的东西，不能靠新数据补着覆盖）。
  ///
  /// 只要有一条对不上，就返回 false：走「另存一条新消息」那条路，
  /// **旧记录一个字不动**。宁可多一条消息，也不要覆盖用户可能已经读过的原文。
  bool _canExtendInPlace(Arrangement stored, NotificationMessageDraft draft) {
    // 0) 来源必须对得上。回执身份本来已经带包名，这里是第二道闸：
    //    旧数据 / 手工修过的库里，回执可能指向另一款应用的消息。
    if (stored.originPackage.isNotEmpty &&
        stored.originPackage != draft.packageName) {
      return false;
    }

    // 1) 旧消息必须是「用户还没处理过」的那一条。
    if (stored.messageState != MessageState.pending ||
        stored.arrangementState != ArrangementState.none ||
        stored.isRecycled) {
      return false;
    }
    if (stored.originalText.trim().isEmpty) {
      return false;
    }

    // 2) 旧记录有逐条信息 → 新内容也必须有，且逐条严格相等。
    if (stored.messageLines.isNotEmpty) {
      if (draft.messageLines.isEmpty) {
        // 结构化字段缺失：无法证明发送人与时间被保留下来。
        return false;
      }
      if (!_isOrderedSubsequence(
        stored.messageLines,
        draft.messageLines,
        _sameMessageLine,
      )) {
        return false;
      }
    }

    // 3) 正文层面：旧正文必须被新正文**按顺序**完整包含。
    //    这一条同时守住「旧正文里系统额外给的那几行」不会丢。
    final List<String> oldLines = _bodyLines(stored.originalText);
    final List<String> newLines = _bodyLines(draft.body);
    if (oldLines.isEmpty) {
      return false;
    }
    return _isOrderedSubsequence(oldLines, newLines, _sameText);
  }

  /// 旧行是否是新行的一个**有序子序列**。
  ///
  /// 每个旧行只能配一个还没用过的��行 → 重复次数天然被守住。
  static bool _isOrderedSubsequence<T>(
    List<T> older,
    List<T> newer,
    bool Function(T a, T b) same,
  ) {
    int cursor = 0;
    for (final T old in older) {
      bool matched = false;
      while (cursor < newer.length) {
        final T candidate = newer[cursor];
        cursor += 1;
        if (same(old, candidate)) {
          matched = true;
          break;
        }
      }
      if (!matched) {
        return false;
      }
    }
    return true;
  }

  /// 两条消息行是否**严格**相等。
  ///
  /// 发送人只在一侧有的时候**不算相等**：旧记录有发送人、新内容没有，
  /// 覆盖过去就等于把发送人抹了。时间同理。
  static bool _sameMessageLine(MessageLine a, MessageLine b) {
    if (a.text != b.text) {
      return false;
    }
    if (a.hasSender != b.hasSender) {
      return false;
    }
    if (a.hasSender && a.sender != b.sender) {
      return false;
    }
    if (a.hasSentAt != b.hasSentAt) {
      return false;
    }
    if (a.hasSentAt && a.sentAt != b.sentAt) {
      return false;
    }
    return true;
  }

  static bool _sameText(String a, String b) => a == b;

  /// 正文按行拆开。**空行也保留**：段落结构变了就是内容变了。
  static List<String> _bodyLines(String body) {
    if (body.isEmpty) {
      return const <String>[];
    }
    return body.split('\n');
  }

  Future<bool> _insert(
    NotificationMessageDraft draft, {
    NotificationReceipt? receipt,
  }) async {
    if (receipt != null && !_store.isPersistent) {
      // 纯内存模式：没有库可写、也就没有事务可谈。
      // 消息先落，再写回执；写失败会抛出去，暂存项留着，下次重试时
      // 因为消息 id 已经在内存里，会走「补回执」而不是再存一条。
      if (_store.byMessageId(draft.id) != null) {
        return false;
      }
      await _store.insertMessage(
        0,
        draft.toInboxMessage(),
        captureChannel: CaptureChannel.notification,
      );
      await _writeReceipt(receipt);
      return true;
    }
    // 有数据库：**在 Store 的串行 stage 里**判「这条消息是不是已经有了」，
    // 再与回执在同一个事务里写。放在外面先查一次只能当快路，不能当依据：
    // 两次并发 pull 会各自查到「没有」，各插一条。
    return _store.insertNotificationMessage(
      draft.toInboxMessage(),
      receipt: receipt,
    );
  }

  /// 造一条回执。
  ///
  /// 回执的**主键**是通知的稳定身份（[messageIdOf]），不是消息 id：
  /// 同一条通知的多次更新共用一行回执，`revisions` 记它改了几次。
  /// [existing] 是这一条通知之前的回执（没有就是第一次收到），
  /// 它的创建时间要沿用——回执的年龄是「这条通知什么时候第一次到」的证据。
  NotificationReceipt _receiptFor(
    NotificationMessageDraft draft,
    CapturedNotification captured, {
    String? messageId,
    int? revisions,
    NotificationReceipt? existing,
  }) {
    return NotificationReceipt(
      id: messageIdOf(captured),
      packageName: captured.packageName,
      notificationKey: captured.key,
      postedAt: captured.postedAt,
      contentFingerprint: draft.fingerprint,
      messageId: messageId ?? draft.id,
      revisions: revisions ?? existing?.revisions ?? 0,
      createdAt: existing?.createdAt ?? _clock(),
      updatedAt: _clock(),
    );
  }

  /// 单独写一条回执（没有消息要一起写）。
  ///
  /// 只在**纯内存模式**下用得上：有数据库时回执已经随消息在同一个事务里
  /// 写掉了。纯内存模式没有库可写、也就没有事务可谈，回执只能直接写
  /// 回执仓储——这时本来也没有持久化的一致性可谈。
  ///
  /// 写失败一律往外抛：调用方据此判定「处理失败」，
  /// **保留暂存项**、如实上报，不假装收到了。
  Future<void> _writeReceipt(NotificationReceipt receipt) async {
    await _receipts.save(receipt);
  }

  /// 修补丢失的回执（内容在库里、索引没建好）。
  Future<void> _repairReceipt(NotificationReceipt receipt) async {
    await _receipts.save(receipt);
  }

  /// 批量取应用名。拿不到就返回空表，由内置清单兜底。
  Future<Map<String, String?>> _resolveLabels(
    List<CapturedNotification> items,
  ) async {
    final Set<String> packages = items
        .map((CapturedNotification c) => c.packageName)
        .toSet();
    if (packages.isEmpty) {
      return const <String, String?>{};
    }
    try {
      final List<SourceAppInfo> infos = await _gateway.appLabels(
        packages.toList(growable: false),
      );
      return <String, String?>{
        for (final SourceAppInfo info in infos) info.packageName: info.label,
      };
    } catch (_) {
      return const <String, String?>{};
    }
  }
}
