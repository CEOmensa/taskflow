import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/attachments/image_header.dart';

import 'support/fake_images.dart';

/// 图片文件头识别的单元测试（项目二，P4a）。
///
/// 这一层存在的意义是**在入库前**拦住两类东西：
/// 1. 自称是图片、实际不是的文件（MIME 是调用方自报的，不可信）；
/// 2. 像素尺寸异常、解码时会吃爆内存的"解压炸弹"。
void main() {
  group('格式识别', () {
    test('PNG：认出格式并读出宽高', () {
      final ImageHeader? header = probeImageHeader(fakePng(width: 640, height: 480));
      expect(header, isNotNull);
      expect(header!.format, ImageFormat.png);
      expect(header.width, 640);
      expect(header.height, 480);
      expect(header.isTooLarge, isFalse);
    });

    test('JPEG：按段长度跳过 APP0 后读出 SOF 里的宽高', () {
      final ImageHeader? header =
          probeImageHeader(fakeJpeg(width: 1920, height: 1080));
      expect(header, isNotNull);
      expect(header!.format, ImageFormat.jpeg);
      expect(header.width, 1920);
      expect(header.height, 1080);
    });

    test('JPEG：SOF 段之前的填充里出现 FF C0 也不会误判', () {
      // APP1 段里塞一段看起来像 SOF 的字节，长度字段是准确的，
      // 解析器必须整体跳过，而不是逐字节扫。
      final BytesBuilder b = BytesBuilder();
      b.add(<int>[0xFF, 0xD8]);
      b.add(<int>[0xFF, 0xE1, 0x00, 0x14]); // APP1，长度 20 → payload 18
      b.add(<int>[0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x64, 0x00, 0x64]);
      b.add(Uint8List(9));
      b.add(<int>[0xFF, 0xC0, 0x00, 0x11, 0x08]);
      b.add(<int>[0x02, 0x58, 0x03, 0x20]); // 高 600，宽 800
      b.add(Uint8List(9));

      final ImageHeader? header = probeImageHeader(b.toBytes());
      expect(header, isNotNull);
      expect(header!.format, ImageFormat.jpeg);
      expect(header.width, 800, reason: '读到的应该是真 SOF，不是 APP1 里的假字节');
      expect(header.height, 600);
    });

    test('GIF：小端宽高', () {
      final ImageHeader? header =
          probeImageHeader(fakeGif(width: 100, height: 50));
      expect(header, isNotNull);
      expect(header!.format, ImageFormat.gif);
      expect(header.width, 100);
      expect(header.height, 50);
    });

    test('WebP（VP8X）：画布宽高是"值-1"', () {
      final ImageHeader? header =
          probeImageHeader(fakeWebpVp8x(width: 800, height: 600));
      expect(header, isNotNull);
      expect(header!.format, ImageFormat.webp);
      expect(header.width, 800);
      expect(header.height, 600);
    });
  });

  group('拒绝非图片', () {
    test('纯文本 → null', () {
      expect(probeImageHeader(Uint8List.fromList('hello world!!'.codeUnits)),
          isNull);
    });

    test('PDF → null', () {
      expect(probeImageHeader(Uint8List.fromList('%PDF-1.7\n'.codeUnits)), isNull);
    });

    test('太短 → null', () {
      expect(probeImageHeader(Uint8List.fromList(<int>[0x89, 0x50])), isNull);
    });

    test('空字节 → null', () {
      expect(probeImageHeader(Uint8List(0)), isNull);
    });
  });

  group('尺寸边界', () {
    test('单边超 12000 → tooLarge', () {
      final ImageHeader? header = probeImageHeader(fakePng(width: 13000, height: 10));
      expect(header!.isTooLarge, isTrue);
    });

    test('两边都不大但总像素超 50MP → tooLarge', () {
      final ImageHeader? header =
          probeImageHeader(fakePng(width: 10000, height: 6000));
      expect(header!.isTooLarge, isTrue);
    });

    test('宽或高为 0 → 视为异常', () {
      final ImageHeader? header = probeImageHeader(fakePng(width: 0, height: 100));
      expect(header!.isTooLarge, isTrue);
    });

    test('正常手机照片尺寸（4000×3000 = 12MP）通过', () {
      final ImageHeader? header =
          probeImageHeader(fakeJpeg(width: 4000, height: 3000));
      expect(header!.isTooLarge, isFalse);
    });
  });
}
