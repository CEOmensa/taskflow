import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 项目五：原生侧的**配置与安全边界**。
///
/// 这一组读文件、不进 Android 运行时，守的是四类"写错了不报错、真机上才
/// 出事"的东西：
///
/// 1. 通知监听服务的 Manifest 声明（少一个属性 = 系统永远不绑定）；
/// 2. 权限清单（多一个 INTERNET 就毁掉「完全离线」这个产品前提）；
/// 3. 日志里不许出现通知正文、群名、发送人；
/// 4. 通知服务不许直接碰 SQLite（数据必须经 Dart 侧的 ArrangementStore）。
void main() {
  const String manifestPath = 'android/app/src/main/AndroidManifest.xml';
  const String kotlinDir = 'android/app/src/main/kotlin/cn/edu/cumt/taskflow';

  final String manifest = File(manifestPath).readAsStringSync();

  group('通知监听服务注册', () {
    test('声明了服务组件，且不允许外部应用绑定', () {
      expect(
        manifest,
        contains('android:name=".TaskFlowNotificationListenerService"'),
        reason: '服务没在 Manifest 里注册，系统永远不会创建它',
      );
      expect(
        manifest,
        contains(
          'android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"',
        ),
        reason: '缺这条权限声明，任何应用都能绑定这个服务',
      );
      expect(
        manifest,
        contains('android:exported="false"'),
        reason: 'Android 12 起必须显式声明 exported，否则安装失败',
      );
    });

    test('intent-filter 的 action 一字不差', () {
      // 这个字符串是系统识别监听服务的唯一依据；写错不报错，只是永远不回调。
      expect(
        manifest,
        contains(
          '<action android:name="android.service.notification.NotificationListenerService" />',
        ),
      );
    });

    test('没有申请 INTERNET —— 离线是产品前提，不是优化项', () {
      final RegExp internet = RegExp(
        r'<uses-permission[^>]*android\.permission\.INTERNET',
      );
      expect(
        internet.hasMatch(manifest),
        isFalse,
        reason: '一旦声明 INTERNET，通知正文就有可能被传出去，'
            '而整个产品的隐私承诺建立在"没有联网权限"上',
      );
    });

    test('不把 POST_NOTIFICATIONS 当成读取权限', () {
      // 注意：注释里可以出现这个词（那是在解释为什么不用它），
      // 所以这里查的是**真正的权限声明**。
      final RegExp declared = RegExp(
        r'<uses-permission[^>]*android\.permission\.POST_NOTIFICATIONS',
      );
      expect(
        declared.hasMatch(manifest),
        isFalse,
        reason: '那是"允不允许我自己弹通知"，与"能不能读别人的通知"无关；'
            '本应用不发通知，申请它只会让用户误以为给了读取权限',
      );
    });

    test('候选来源在 <queries> 里显式声明，不申请 QUERY_ALL_PACKAGES', () {
      expect(manifest.contains('com.tencent.mm'), isTrue);
      expect(manifest.contains('com.alibaba.android.rimet'), isTrue);
      expect(manifest.contains('com.chaoxing.mobile'), isTrue);
      final RegExp declared = RegExp(
        r'<uses-permission[^>]*QUERY_ALL_PACKAGES',
      );
      expect(
        declared.hasMatch(manifest),
        isFalse,
        reason: '一个记事应用没有理由知道用户装了什么',
      );
    });
  });

  group('服务实现', () {
    final File service = File(
      '$kotlinDir/TaskFlowNotificationListenerService.kt',
    );
    final String serviceSource = service.readAsStringSync();

    test('四个生命周期回调都覆盖了', () {
      for (final String method in <String>[
        'onNotificationPosted',
        'onNotificationRemoved',
        'onListenerConnected',
        'onListenerDisconnected',
      ]) {
        expect(
          serviceSource,
          contains('override fun $method'),
          reason: '缺 $method：系统回调时拿不到状态变化',
        );
      }
    });

    test('onNotificationRemoved 只做空实现，不删任何消息', () {
      // 用户划掉通知栏，不代表他要删 TaskFlow 里的记录。
      final int start = serviceSource.indexOf('override fun onNotificationRemoved');
      expect(start, greaterThan(0));
      final int end = serviceSource.indexOf('}', serviceSource.indexOf('{', start));
      final String body = serviceSource.substring(start, end + 1);
      expect(body.contains('delete'), isFalse);
      expect(body.contains('remove'), isFalse);
    });

    test('服务不直接操作数据库', () {
      final List<File> kotlinFiles = Directory(kotlinDir)
          .listSync()
          .whereType<File>()
          .where((File f) => f.path.endsWith('.kt'))
          .toList(growable: false);
      expect(kotlinFiles, isNotEmpty);

      for (final File file in kotlinFiles) {
        final String source = file.readAsStringSync();
        final String name = file.uri.pathSegments.last;
        // 原生层写库会绕开 ArrangementStore，等于第二份数据源。
        expect(
          source.contains('SQLiteDatabase'),
          isFalse,
          reason: '$name 里出现了 SQLiteDatabase：通知必须经 Dart 侧入库',
        );
        expect(
          source.contains('android.database'),
          isFalse,
          reason: '$name 引入了 android.database',
        );
      }
    });

    test('不在日志里打印通知正文、群名、发送人', () {
      // 只允许打印异常类名与固定短语。凡是把内容变量塞进日志的，一律拦下。
      final RegExp logCall = RegExp(r'Log\.[dviwe]\s*\(([^;]*?)\)\s*;', dotAll: true);
      final RegExp sensitive = RegExp(
        r'\b(title|text|body|sender|groupName|conversationTitle|originalText|packageName)\b',
      );

      final List<String> offenders = <String>[];
      for (final File file in Directory(kotlinDir)
          .listSync()
          .whereType<File>()
          .where((File f) => f.path.endsWith('.kt'))) {
        final String source = file.readAsStringSync();
        for (final RegExpMatch match in logCall.allMatches(source)) {
          final String args = match.group(1) ?? '';
          if (sensitive.hasMatch(args)) {
            offenders.add('${file.uri.pathSegments.last}: ${args.trim()}');
          }
        }
        expect(
          source.contains('println('),
          isFalse,
          reason: '${file.uri.pathSegments.last} 里有 println：'
              '标准输出同样会进 logcat',
        );
      }

      expect(
        offenders,
        isEmpty,
        reason: 'logcat 会被其它应用/调试工具读到，通知正文属于用户隐私',
      );
    });

    test('暂存队列是加密的：不出现明文写入路径', () {
      final String spool =
          File('$kotlinDir/NotificationSpool.kt').readAsStringSync();
      // 写文件前必须先过 seal()，且密钥来自 Keystore。
      expect(spool.contains('seal('), isTrue);
      expect(spool.contains('AndroidKeyStore'), isTrue);
      expect(
        spool.contains('writeText(') && !spool.contains('seal('),
        isFalse,
        reason: '不允许把 JSON 直接明文写进文件',
      );
    });
  });

  group('通道方法', () {
    final String bridge =
        File('$kotlinDir/NotificationBridge.kt').readAsStringSync();

    test('七个方法名与 Dart 侧一致', () {
      for (final String method in <String>[
        'getStatus',
        'openSettings',
        'getSources',
        'setSources',
        'appLabels',
        'drain',
        'syncActive',
      ]) {
        expect(
          bridge,
          contains('"$method"'),
          reason: 'Dart 侧会调 $method，原生没实现就会 MissingPlugin',
        );
      }
    });

    test('getActiveNotifications 只出现在主动同步那一条路径', () {
      // 整份源码里只允许出现一次。多处引用等于给了"后台轮询"可乘之机，
      // 而需求明确禁止后台扫描通知栏。
      final int hits = RegExp('activeNotifications').allMatches(bridge).length;
      expect(
        hits,
        1,
        reason: 'getActiveNotifications 只该在「同步当前通知」里被调用一次',
      );

      // 那一次必须落在 handleSyncActive 的函数体里。
      // 不能靠"两次出现的字符距离"来判断：注释写长一点就误报了。
      final String syncBody = _functionBody(bridge, 'fun handleSyncActive');
      expect(
        syncBody.contains('activeNotifications'),
        isTrue,
        reason: 'activeNotifications 必须写在 handleSyncActive 里面，'
            '而不是别的方法里',
      );
      expect(
        _functionBody(bridge, 'private fun status(').contains('activeNotifications'),
        isFalse,
        reason: '查状态时绝不能顺手扫一遍通知栏',
      );
      expect(bridge.contains('"syncActive" ->'), isTrue);
    });

    test('用 enabled_notification_listeners 判断授权，不用 POST_NOTIFICATIONS', () {
      expect(bridge.contains('enabled_notification_listeners'), isTrue);
      // 只看代码，不看注释：文件头那段"三个不准"里就写着这个词，
      // 那是在解释为什么**不**用它，属于正当出现。
      expect(
        _codeOnly(bridge).contains('POST_NOTIFICATIONS'),
        isFalse,
        reason: '它是"允不允许我自己弹通知"，不是"能不能读别人的通知"',
      );
      expect(_codeOnly(bridge).contains('checkSelfPermission'), isFalse,
          reason: '通知使用权不是运行时权限，没有这个方法可用');
    });
  });
}

/// 取 Kotlin 函数的函数体（含大括号），靠大括号配对而不是字符距离。
String _functionBody(String source, String signature) {
  final int start = source.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: '源码里找不到 $signature');
  final int open = source.indexOf('{', start);
  expect(open, greaterThan(start), reason: '$signature 没有函数体');
  int depth = 0;
  for (int i = open; i < source.length; i++) {
    final String ch = source[i];
    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) {
        return source.substring(open, i + 1);
      }
    }
  }
  fail('$signature 的大括号没有闭合');
}

/// 去掉 Kotlin 注释，只留真正的代码。
///
/// 用于"这个词不许出现在实现里、但允许出现在解释里"的断言。
String _codeOnly(String source) {
  final StringBuffer out = StringBuffer();
  bool inBlockComment = false;
  for (final String line in source.split('\n')) {
    final String trimmed = line.trimLeft();
    if (inBlockComment) {
      if (trimmed.contains('*/')) {
        inBlockComment = false;
      }
      continue;
    }
    if (trimmed.startsWith('/*')) {
      // /** ... */ 也走这一支。
      if (!trimmed.contains('*/')) {
        inBlockComment = true;
      }
      continue;
    }
    if (trimmed.startsWith('//')) {
      continue;
    }
    out.writeln(line);
  }
  return out.toString();
}
