/// 通知来源清单与包名映射（项目五）。
///
/// ## 这份清单不是「白名单」
///
/// 白名单在原生侧（`SharedPreferences`），因为**通知到达时 Dart 可能不在场**，
/// 必须由原生按包名当场判断收不收。这里只是设置页给人看的那份候选列表：
/// 用户可以勾哪些、勾了以后叫什么名字。
///
/// ## 绝不申请 `QUERY_ALL_PACKAGES`
///
/// 手机装了什么是用户的隐私，一个记事应用没有理由知道。所以候选来源是
/// **固定清单**（Manifest 的 `<queries>` 里逐个声明过，系统才允许查询），
/// 用户可以额外手动填包名——想收什么由用户说，不由应用去翻。
library;

import '../../shared/models/message_origin.dart';

/// 一个可选的来源应用。
class NotificationSourceOption {
  const NotificationSourceOption({
    required this.packageName,
    required this.label,
    required this.source,
  });

  final String packageName;

  /// 内置的中文名。系统给的 `appLabel` 可能更准（例如国际版），
  /// 但内置表保证在包可见性受限时也有名字可显示。
  final String label;

  /// 映射到的来源枚举（决定卡片图标与配色）。
  final MessageSource source;
}

/// 常见来源。
///
/// 包名取自各应用官方 Android 客户端。**只列真正常见的几个**：
/// 清单越长，用户越难找到自己要的那个，而且每一条都要在 Manifest 里声明。
const List<NotificationSourceOption> kKnownNotificationSources =
    <NotificationSourceOption>[
      NotificationSourceOption(
        packageName: 'com.tencent.mm',
        label: '微信',
        source: MessageSource.wechat,
      ),
      NotificationSourceOption(
        packageName: 'com.tencent.mobileqq',
        label: 'QQ',
        source: MessageSource.qq,
      ),
      NotificationSourceOption(
        packageName: 'com.tencent.tim',
        label: 'TIM',
        source: MessageSource.qq,
      ),
      NotificationSourceOption(
        packageName: 'com.tencent.wework',
        label: '企业微信',
        source: MessageSource.wecom,
      ),
      NotificationSourceOption(
        packageName: 'com.alibaba.android.rimet',
        label: '钉钉',
        source: MessageSource.dingtalk,
      ),
      NotificationSourceOption(
        packageName: 'com.ss.android.lark',
        label: '飞书',
        source: MessageSource.feishu,
      ),
      NotificationSourceOption(
        packageName: 'com.chaoxing.mobile',
        label: '学习通',
        source: MessageSource.chaoxing,
      ),
      NotificationSourceOption(
        packageName: 'com.wisedu.cpdaily',
        label: '今日校园',
        source: MessageSource.campus,
      ),
      // 短信。系统短信应用的包名各厂商不同，这里只放 AOSP 那个；
      // 用户可以在设置页手动添加自己机型上的包名。
      NotificationSourceOption(
        packageName: 'com.android.mms',
        label: '短信',
        source: MessageSource.sms,
      ),
    ];

/// 这些来源由用户要求保留全部系统通知，不按正文内容过滤。
const Set<String> kAlwaysIncludeNotificationSources = <String>{
  'com.chaoxing.mobile',
  'com.wisedu.cpdaily',
};

/// 包名 → 来源枚举。认不出的归 [MessageSource.other]。
///
/// 归到 `other` 不等于「显示成其他应用」：真正的应用名会写进
/// `MessageOrigin.appName`，界面上显示的是那个名字。
MessageSource messageSourceOf(String packageName) {
  for (final NotificationSourceOption option in kKnownNotificationSources) {
    if (option.packageName == packageName) {
      return option.source;
    }
  }
  return MessageSource.other;
}

/// 包名 → 内置中文名。认不出返回 null（此时用系统 label，再不行用包名）。
String? knownLabelOf(String packageName) {
  for (final NotificationSourceOption option in kKnownNotificationSources) {
    if (option.packageName == packageName) {
      return option.label;
    }
  }
  return null;
}

/// 收决定应用显示名的顺序。
///
/// 1. 内置中文名（最稳定，不受包可见性影响）；
/// 2. 系统给的 `appLabel`（能反映实际安装的版本，例如 "WeChat"）；
/// 3. 包名本身（诚实：至少用户知道是哪个应用，不是「未知」）。
///
/// **永远不回退到「其他应用」**——那是把已知信息丢掉换一个更含糊的词。
String appDisplayNameOf(String packageName, String? systemLabel) {
  final String? known = knownLabelOf(packageName);
  if (known != null) {
    return known;
  }
  final String? label = systemLabel?.trim();
  if (label != null && label.isNotEmpty) {
    return label;
  }
  return packageName;
}
