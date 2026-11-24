import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/attachments/attachment_picker.dart';

/// 选图错误码 → 用户提示。
///
/// 原生层的上限与异常清理由 `android/app/src/test/.../PickCopyTest.kt` 验证；
/// 这里只钉住 Dart 这一侧拿到的错误码不会显示成笼统的"读取失败"。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel(
    PlatformAttachmentPicker.kAttachmentPickerChannel,
  );
  final TestDefaultBinaryMessengerBinding binding =
      TestDefaultBinaryMessengerBinding.instance;

  Future<Object?> invokeWith(String? errorCode) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall call) async {
        if (errorCode == null) {
          return <String, Object?>{
            'path': '/data/user/0/x/cache/p4b-pick/pick-1.jpg',
            'name': 'photo.jpg',
            'mime': 'image/jpeg',
            'bytes': 1024,
          };
        }
        throw PlatformException(code: errorCode);
      },
    );
    try {
      return await PlatformAttachmentPicker(channel: channel).pickImage();
    } finally {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  }

  test('too_large 显示明确的超限提示，不是笼统的读取失败', () async {
    try {
      await invokeWith('too_large');
      fail('应该抛 AttachmentPickerException');
    } on AttachmentPickerException catch (error) {
      expect(error.message, '图片超过 20 MB，请压缩后再添加。');
      expect(error.message, isNot(contains('读取这张图片失败')));
    }
  });

  test('copy_failed 仍显示读取失败提示', () async {
    try {
      await invokeWith('copy_failed');
      fail('应该抛 AttachmentPickerException');
    } on AttachmentPickerException catch (error) {
      expect(error.message, '读取这张图片失败，请换一张试试。');
    }
  });

  test('取消选图返回 null，不当成错误', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall call) async => null,
    );
    try {
      expect(
        await PlatformAttachmentPicker(channel: channel).pickImage(),
        isNull,
      );
    } finally {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });
}
