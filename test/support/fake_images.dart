/// 测试用的最小图片字节。
///
/// 只构造**文件头**，不含真实像素数据：存储层只读头部判断格式与像素尺寸，
/// 从不解码图像，所以这些字节足够，而且比塞一张真图更快、更可控。
///
/// 每个构造器都注明了自己依据的格式规范位置，改的话照着规范对齐。
library;

import 'dart:typed_data';

/// 最小 PNG：签名 + IHDR（宽高可指定）+ 少量填充。
Uint8List fakePng({int width = 32, int height = 32, int padding = 256}) {
  final BytesBuilder b = BytesBuilder();
  // 8 字节签名
  b.add(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  // IHDR: 长度 13 + "IHDR" + 宽(4) + 高(4) + 位深/颜色/压缩/滤波/隔行(5)
  b.add(<int>[0x00, 0x00, 0x00, 0x0D]);
  b.add('IHDR'.codeUnits);
  b.add(_uint32BE(width));
  b.add(_uint32BE(height));
  b.add(<int>[0x08, 0x06, 0x00, 0x00, 0x00]);
  b.add(Uint8List(padding));
  return b.toBytes();
}

/// 最小 JPEG：SOI + APP0 + SOF0。
///
/// 解析器要靠段长度整体跳过 APP0，所以这里的长度字段必须**准确**，
/// 否则测试会变成为错误的实现背书。
Uint8List fakeJpeg({required int width, required int height}) {
  final BytesBuilder b = BytesBuilder();
  b.add(<int>[0xFF, 0xD8]); // SOI
  // APP0，长度 16（含自身 2 字节），payload 14 字节
  b.add(<int>[0xFF, 0xE0, 0x00, 0x10]);
  b.add(Uint8List(14));
  // SOF0，长度 17（含自身 2 字节）
  b.add(<int>[0xFF, 0xC0, 0x00, 0x11, 0x08]);
  b.add(<int>[(height >> 8) & 0xFF, height & 0xFF]);
  b.add(<int>[(width >> 8) & 0xFF, width & 0xFF]);
  b.add(Uint8List(9)); // 3 分量 × 3 字节
  return b.toBytes();
}

/// 最小 GIF：GIF89a + 逻辑屏幕宽高（小端 16 位）。
Uint8List fakeGif({required int width, required int height}) {
  final BytesBuilder b = BytesBuilder();
  b.add('GIF89a'.codeUnits);
  b.add(<int>[width & 0xFF, (width >> 8) & 0xFF]);
  b.add(<int>[height & 0xFF, (height >> 8) & 0xFF]);
  b.add(Uint8List(32)); // 全局色表等
  return b.toBytes();
}

/// 最小 WebP（VP8X 变体）：RIFF + VP8X + 画布宽高（各 3 字节，存的是 值-1）。
Uint8List fakeWebpVp8x({required int width, required int height}) {
  final BytesBuilder b = BytesBuilder();
  b.add('RIFF'.codeUnits);
  b.add(_uint32LE(64)); // 文件大小占位
  b.add('WEBP'.codeUnits);
  b.add('VP8X'.codeUnits);
  b.add(_uint32LE(10)); // chunk 大小
  b.add(<int>[0x00, 0x00, 0x00, 0x00]); // flags + 3 字节保留
  b.add(_uint24LE(width - 1));
  b.add(_uint24LE(height - 1));
  b.add(Uint8List(16));
  return b.toBytes();
}

List<int> _uint32BE(int value) => <int>[
      (value >> 24) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 8) & 0xFF,
      value & 0xFF,
    ];

List<int> _uint32LE(int value) => <int>[
      value & 0xFF,
      (value >> 8) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 24) & 0xFF,
    ];

List<int> _uint24LE(int value) => <int>[
      value & 0xFF,
      (value >> 8) & 0xFF,
      (value >> 16) & 0xFF,
    ];
