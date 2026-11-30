/// [Arrangement] ↔ 数据库行的双向映射（项目二，P0）。
///
/// ## 为什么单独一层
///
/// 领域模型改字段时，只有这一层跟着改；DAO 不认识 `Arrangement`，
/// 业务层不认识列名。需求里的「页面不能直接依赖数据库表结构」
/// 从这里开始兑现。
///
/// ## 解析失败必须报错，不能"猜"
///
/// 三条状态轴（`message_state` / `arrangement_state` / `is_ai_suggested`）
/// 是业务语义的根。读到不认识的值，说明库被外部改过或版本不匹配——
/// 这时候猜一个默认值，等于把「这条消息在回收站」读成「已处理」，
/// 用户会发现删掉的消息自己回来了。所以核心字段解析失败一律抛
/// [DataCorruptionFailure]，由启动层显示明确错误并**保持原库不动**。
///
/// 兼容字段（`legacy_*`）相反：它们只为投影回旧模型时逐字一致，
/// 解析不了就落默认值，不值得为此拒绝启动。
library;

import '../../shared/models/arrangement.dart';
import '../../shared/models/inbox_message.dart';
import '../../shared/models/message_line.dart';
import '../../shared/models/task_item.dart';
import 'database_schema.dart';

/// 数据损坏或结构不符。
///
/// [field] 只写列名，[message] 只写结构性说明，**不带任何用户内容**——
/// 这个异常会被展示给用户、也会进日志。
class DataCorruptionFailure implements Exception {
  const DataCorruptionFailure(this.field, this.message);

  /// 出问题的列名（不带值）。
  final String field;

  /// 结构性说明，例如「状态列不是已知取值」。
  final String message;

  @override
  String toString() => 'DataCorruptionFailure($field): $message';
}

/// 把一个枚举名解析回枚举值。
///
/// [strict] 为 true 时解析失败抛 [DataCorruptionFailure]；
/// 否则返回 [fallback]。
T _enumByName<T extends Enum>(
  List<T> values,
  String? name, {
  required String field,
  T? fallback,
  bool strict = false,
}) {
  if (name == null || name.isEmpty) {
    if (strict) {
      throw DataCorruptionFailure(field, '必填的枚举列为空');
    }
    if (fallback != null) {
      return fallback;
    }
    throw DataCorruptionFailure(field, '缺少枚举值且没有兜底值');
  }
  for (final T value in values) {
    if (value.name == name) {
      return value;
    }
  }
  if (strict) {
    throw DataCorruptionFailure(field, '枚举值不在已知取值范围内');
  }
  if (fallback != null) {
    return fallback;
  }
  throw DataCorruptionFailure(field, '未知枚举值且没有兜底值');
}

/// 可空枚举：空就是空，不认识的**非空**值按 [strict] 处理。
T? _optionalEnumByName<T extends Enum>(
  List<T> values,
  String? name, {
  required String field,
  bool strict = false,
}) {
  if (name == null || name.isEmpty) {
    return null;
  }
  for (final T value in values) {
    if (value.name == name) {
      return value;
    }
  }
  if (strict) {
    throw DataCorruptionFailure(field, '枚举值不在已知取值范围内');
  }
  return null;
}

String? _isoOrNull(DateTime? value) => value?.toIso8601String();

DateTime? _dateOrNull(Object? raw, String field) {
  if (raw == null) {
    return null;
  }
  if (raw is DateTime) {
    return raw;
  }
  final String text = raw.toString();
  if (text.isEmpty) {
    return null;
  }
  final DateTime? parsed = DateTime.tryParse(text);
  if (parsed == null) {
    throw DataCorruptionFailure(field, '时间列不是合法的 ISO-8601 字符串');
  }
  return parsed;
}

String? _textOrNull(Object? raw) {
  if (raw == null) {
    return null;
  }
  final String text = raw.toString().trim();
  return text.isEmpty ? null : text;
}

/// [Arrangement] → 一行。
///
/// [createdAt] 只在插入时使用；更新走 `ON CONFLICT DO UPDATE`，
/// 不会覆盖已存在的 `created_at`。
Map<String, Object?> arrangementToRow(
  Arrangement arrangement, {
  required DateTime now,
  required double sortIndex,
}) {
  final MessageOrigin? origin = arrangement.origin;
  return <String, Object?>{
    'id': arrangement.id,
    'message_id': arrangement.messageId,
    'original_text': arrangement.originalText,
    'message_summary': arrangement.messageSummary,
    'notification_title': arrangement.notificationTitle,
    // 一定写字符串（可能是 '[]'）：NULL 专门留给「V2.17 及以前没有逐条记录」。
    'notification_messages': MessageLine.encodeList(arrangement.messageLines),
    'notification_extra_text': arrangement.notificationExtraText,
    'notification_revision': arrangement.notificationRevision,
    'notification_key': arrangement.notificationKey.isEmpty
        ? null
        : arrangement.notificationKey,
    // 空串写 NULL：这一列只用来判断「这条新通知是不是那条旧消息」，
    // 没有包名就是"无法证明来源"，和空字符串不是一个含义。
    'origin_package': arrangement.originPackage.isEmpty
        ? null
        : arrangement.originPackage,
    'body_merged': arrangement.bodyMerged ? 1 : 0,
    'origin_app': origin?.app?.name,
    'origin_app_name': origin?.appName,
    'origin_type': origin?.type?.name,
    'origin_group_name': origin?.groupName,
    'origin_sender': origin?.sender,
    'origin_present': origin == null ? 0 : 1,
    'capture_channel': arrangement.captureChannel.name,
    'received_at': _isoOrNull(arrangement.receivedAt),
    'message_state': arrangement.messageState.name,
    'arrangement_type': arrangement.arrangementType?.name,
    'arrangement_title': arrangement.arrangementTitle,
    'due_at': _isoOrNull(arrangement.dueAt),
    'due_has_time': arrangement.dueHasTime ? 1 : 0,
    'start_at': _isoOrNull(arrangement.startAt),
    'duration_minutes': arrangement.durationMinutes,
    'is_completed': arrangement.isCompleted ? 1 : 0,
    'arrangement_state': arrangement.arrangementState.name,
    'deleted_at': _isoOrNull(arrangement.deletedAt),
    'recycle_source': arrangement.recycleSource?.name,
    'recycle_policy': arrangement.recycleRetentionPolicy.name,
    'note': arrangement.note,
    'location': arrangement.location,
    'is_ai_suggested': arrangement.isAiSuggested ? 1 : 0,
    'legacy_message_status': arrangement.legacyMessageStatus?.name,
    'legacy_converted_to_task': arrangement.legacyConvertedToTask ? 1 : 0,
    'legacy_priority': arrangement.legacyPriority.name,
    'legacy_category': arrangement.legacyCategory.name,
    'sort_index': sortIndex,
    'created_at': now.toIso8601String(),
    'updated_at': now.toIso8601String(),
  };
}

/// 一行 → [Arrangement]。
///
/// 三条核心轴与类型缺失/非法时抛 [DataCorruptionFailure]。
Arrangement arrangementFromRow(Map<String, Object?> row) {
  final Object? id = row['id'];
  if (id == null || id.toString().trim().isEmpty) {
    throw const DataCorruptionFailure('id', '主键为空');
  }

  // 先解析接收方式与逐条消息：这两样决定「多位发送人」和「历史未记录」，
  // 而来源对象的构造要用到它们。
  final CaptureChannel captureChannel = _optionalEnumByName(
    CaptureChannel.values,
    row['capture_channel'] as String?,
    field: 'capture_channel',
  ) ?? CaptureChannel.manual;
  final Object? rawMessages = row['notification_messages'];
  final bool linesUnknown =
      rawMessages == null && captureChannel == CaptureChannel.notification;
  final List<MessageLine> lines = rawMessages == null
      ? const <MessageLine>[]
      : MessageLine.decodeList(rawMessages.toString());
  // 「多位发送人」从落库的逐条消息里数出来，不额外存一列：
  // 存了就有两个真相，改一处忘一处时会互相矛盾。
  final bool multipleSenders = _distinctSenderCount(lines) >= 2;
  final MessageOrigin? origin =
      _originFromRow(row, multipleSenders: multipleSenders);

  return Arrangement(
    id: id.toString(),
    messageId: _textOrNull(row['message_id']),
    originalText: (row['original_text'] as String?) ?? '',
    messageSummary: (row['message_summary'] as String?) ?? '',
    notificationTitle: (row['notification_title'] as String?) ?? '',
    messageLines: lines,
    notificationExtraText:
        (row['notification_extra_text'] as String?) ?? '',
    notificationRevision: _intOrNull(row['notification_revision']) ?? 0,
    notificationKey: (row['notification_key'] as String?) ?? '',
    originPackage: (row['origin_package'] as String?) ?? '',
    bodyMerged: _intToBool(row['body_merged'], defaultValue: false),
    messageLinesUnknown: linesUnknown,
    origin: origin,
    // 非核心字段：读不出来就按「手动录入」。历史数据确实都没经过通知监听，
    // 所以这个默认值是事实，不是兜底猜测。
    captureChannel: captureChannel,
    receivedAt: _dateOrNull(row['received_at'], 'received_at'),
    messageState: _enumByName(
      MessageState.values,
      row['message_state'] as String?,
      field: 'message_state',
      strict: true,
    ),
    arrangementType: _optionalEnumByName(
      ArrangementType.values,
      row['arrangement_type'] as String?,
      field: 'arrangement_type',
      strict: true,
    ),
    arrangementTitle: row['arrangement_title'] as String?,
    dueAt: _dateOrNull(row['due_at'], 'due_at'),
    dueHasTime: _intToBool(row['due_has_time'], defaultValue: true),
    startAt: _dateOrNull(row['start_at'], 'start_at'),
    durationMinutes: _intOrNull(row['duration_minutes']),
    isCompleted: _intToBool(row['is_completed'], defaultValue: false),
    arrangementState: _enumByName(
      ArrangementState.values,
      row['arrangement_state'] as String?,
      field: 'arrangement_state',
      strict: true,
    ),
    deletedAt: _dateOrNull(row['deleted_at'], 'deleted_at'),
    // 非核心字段：读不出来就当「没有来源」，迁移脚本会补 legacy；
    // 这里不抛错，避免一个外部写入的坏值挡住整个应用启动。
    recycleSource: _optionalEnumByName(
      RecycleSource.values,
      row['recycle_source'] as String?,
      field: 'recycle_source',
    ),
    recycleRetentionPolicy: _optionalEnumByName(
      RecycleRetentionPolicy.values,
      row['recycle_policy'] as String?,
      field: 'recycle_policy',
    ) ?? RecycleRetentionPolicy.unknown,
    note: (row['note'] as String?) ?? '',
    location: (row['location'] as String?) ?? '',
    isAiSuggested: _intToBool(row['is_ai_suggested'], defaultValue: false),
    // ---- 兼容字段：解析不了就落默认值，不阻断启动 ----
    legacyMessageStatus: _optionalEnumByName(
      MessageStatus.values,
      row['legacy_message_status'] as String?,
      field: 'legacy_message_status',
    ),
    legacyConvertedToTask:
        _intToBool(row['legacy_converted_to_task'], defaultValue: false),
    legacyPriority: _enumByName(
      TaskPriority.values,
      row['legacy_priority'] as String?,
      field: 'legacy_priority',
      fallback: TaskPriority.medium,
    ),
    legacyCategory: _enumByName(
      TaskCategory.values,
      row['legacy_category'] as String?,
      field: 'legacy_category',
      fallback: TaskCategory.personal,
    ),
  );
}

MessageOrigin? _originFromRow(
  Map<String, Object?> row, {
  bool multipleSenders = false,
}) {
  final MessageSource? app = _optionalEnumByName(
    MessageSource.values,
    row['origin_app'] as String?,
    field: 'origin_app',
  );
  final MessageSourceType? type = _optionalEnumByName(
    MessageSourceType.values,
    row['origin_type'] as String?,
    field: 'origin_type',
  );
  final String? group = _textOrNull(row['origin_group_name']);
  final String? sender = _textOrNull(row['origin_sender']);
  final String? appName = _textOrNull(row['origin_app_name']);
  final bool present = _intToBool(row['origin_present'], defaultValue: false);

  if (app == null &&
      appName == null &&
      type == null &&
      group == null &&
      sender == null &&
      !multipleSenders) {
    // 全部为空：靠 origin_present 区分「没有来源」和「来源未知」。
    return present ? MessageOrigin.unknown : null;
  }
  return MessageOrigin(
    app: app,
    appName: appName,
    type: type,
    groupName: group,
    sender: sender,
    multipleSenders: multipleSenders,
  );
}

int _distinctSenderCount(List<MessageLine> lines) {
  final Set<String> senders = <String>{};
  for (final MessageLine line in lines) {
    final String? sender = line.sender?.trim();
    if (sender != null && sender.isNotEmpty) {
      senders.add(sender);
    }
  }
  return senders.length;
}

int? _intOrNull(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is int) {
    return raw;
  }
  if (raw is num) {
    return raw.toInt();
  }
  return int.tryParse(raw.toString());
}

bool _intToBool(Object? raw, {required bool defaultValue}) {
  if (raw == null) {
    return defaultValue;
  }
  if (raw is bool) {
    return raw;
  }
  final int? number = _intOrNull(raw);
  if (number != null) {
    return number != 0;
  }
  final String text = raw.toString().toLowerCase();
  if (text == 'true' || text == '1') {
    return true;
  }
  if (text == 'false' || text == '0') {
    return false;
  }
  return defaultValue;
}

/// 供 DAO 拼接 `ON CONFLICT` 子句：除主键与创建时间外的所有列。
///
/// 手写这个列表容易漏列（漏了就等于"这一列改了但没存"），
/// 所以由 [arrangementToRow] 的键推出来，只在编译期用一次。
List<String> get arrangementUpdatableColumns {
  final Map<String, Object?> sample = arrangementToRow(
    const Arrangement(
      id: '_sample_',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.none,
    ),
    now: DateTime(2000),
    sortIndex: 0,
  );
  return sample.keys
      .where((String key) => key != 'id' && key != 'created_at')
      .toList(growable: false);
}

/// 表名，供 DAO 少写一次 import 别名。
const String kArrangementTable = Tables.arrangements;
