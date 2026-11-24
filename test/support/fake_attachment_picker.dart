/// 测试用的选图实现（P4b）。
///
/// 三种行为各对应一条真实路径：
/// - 返回一张图 → 添加成功；
/// - 返回 `null` → 用户在系统界面按了返回（**不是错误**）；
/// - 抛 [AttachmentPickerException] → 系统侧读图失败。
library;

import 'dart:async';

import 'package:taskflow/data/attachments/attachment_picker.dart';

class FakeAttachmentPicker implements AttachmentPicker {
  FakeAttachmentPicker({this.result, this.error});

  /// 下一次 `pickImage()` 的返回。`null` 表示用户取消。
  PickedImage? result;

  /// 非空时 `pickImage()` 抛这个异常。
  AttachmentPickerException? error;

  /// 让 `pickImage()` 挂起不返回，用来测"正在保存"时的按钮状态与连点。
  Completer<PickedImage?>? pending;

  int pickCalls = 0;
  int sweepCalls = 0;

  @override
  Future<PickedImage?> pickImage() async {
    pickCalls++;
    if (pending != null) {
      return pending!.future;
    }
    final AttachmentPickerException? e = error;
    if (e != null) {
      throw e;
    }
    return result;
  }

  @override
  Future<int> sweepCache() async {
    sweepCalls++;
    return 0;
  }
}
