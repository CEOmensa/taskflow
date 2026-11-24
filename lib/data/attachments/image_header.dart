/// 图片文件头识别与像素尺寸边界检查（项目二，P4a）。
///
/// ## 为什么在存储层校验文件头
///
/// 调用方传进来的 `mimeType` 是**自称**的。一个改名为 `.jpg` 的 PDF
/// 同样会被声称是 `image/jpeg`。等到 P4b 把它交给解码器时才发现，
/// 报出来的是一条难以理解的解码异常，而且中间已经把非法内容加密存进了库。
///
/// 在入库前用文件头做一次格式确认，代价是读 64 KB，收益是：
///
/// - 非图片文件在**落盘之前**就被拒绝，数据库里不会出现垃圾记录；
/// - 能顺手拿到像素尺寸，拦住"解压炸弹"——几 KB 的文件声称
///   30000×30000，解码时要吃掉几个 GB 内存。
///
/// ## 只做必要解析
///
/// 这里不解码图像、不校验 CRC、不判断图片能不能正常显示。那是解码器的职责。
/// 这里只回答两个问题：*它是不是这几种图片之一*、*它的像素尺寸是多少*。
library;

import 'dart:typed_data';

/// 允许的最大单边像素。
const int kMaxImageDimension = 12000;

/// 允许的最大总像素（约 50 MP，高于主流手机相机输出）。
const int kMaxImagePixels = 50 * 1000 * 1000;

/// 嗅探时最多读取的字节数。JPEG 的 SOF 段通常在前几 KB 内。
const int kImageProbeBytes = 64 * 1024;

/// 识别出来的图片格式。
enum ImageFormat { png, jpeg, gif, webp }

/// 文件头探测结果。
class ImageHeader {
  const ImageHeader({required this.format, this.width, this.height});

  final ImageFormat format;

  /// 像素宽度；GIF/WebP 的某些变体解析不到时为 null（不阻断，只是不校验尺寸）。
  final int? width;
  final int? height;

  bool get hasDimensions => width != null && height != null;

  /// 是否超出尺寸边界。
  bool get isTooLarge {
    final int? w = width;
    final int? h = height;
    if (w == null || h == null) {
      return false;
    }
    if (w <= 0 || h <= 0) {
      return true;
    }
    if (w > kMaxImageDimension || h > kMaxImageDimension) {
      return true;
    }
    return w * h > kMaxImagePixels;
  }
}

/// 探测文件头。**返回 null 表示不是可识别的图片格式。**
///
/// [bytes] 只需前 [kImageProbeBytes] 字节；不足时也能处理（会尽量解析）。
ImageHeader? probeImageHeader(Uint8List bytes) {
  if (bytes.length < 12) {
    return null;
  }

  // PNG: 89 50 4E 47 0D 0A 1A 0A，随后 4 字节长度 + "IHDR" + 宽 + 高
  if (_startsWith(bytes, <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    if (bytes.length < 24) {
      return const ImageHeader(format: ImageFormat.png);
    }
    return ImageHeader(
      format: ImageFormat.png,
      width: _readUint32BE(bytes, 16),
      height: _readUint32BE(bytes, 20),
    );
  }

  // JPEG: FF D8 FF，然后逐段找 SOF
  if (_startsWith(bytes, <int>[0xFF, 0xD8, 0xFF])) {
    final _JpegSize? size = _parseJpegSize(bytes);
    return ImageHeader(
      format: ImageFormat.jpeg,
      width: size?.width,
      height: size?.height,
    );
  }

  // GIF: "GIF87a" / "GIF89a"，宽高是小端 16 位
  if (bytes.length >= 10 &&
      bytes[0] == 0x47 && // G
      bytes[1] == 0x49 && // I
      bytes[2] == 0x46 && // F
      bytes[3] == 0x38 && // 8
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    return ImageHeader(
      format: ImageFormat.gif,
      width: bytes[6] | (bytes[7] << 8),
      height: bytes[8] | (bytes[9] << 8),
    );
  }

  // WebP: "RIFF" .... "WEBP"
  if (bytes.length >= 30 &&
      bytes[0] == 0x52 && // R
      bytes[1] == 0x49 && // I
      bytes[2] == 0x46 && // F
      bytes[3] == 0x46 && // F
      bytes[8] == 0x57 && // W
      bytes[9] == 0x45 && // E
      bytes[10] == 0x42 && // B
      bytes[11] == 0x50) {
    return _parseWebp(bytes);
  }

  return null;
}

// -----------------------------------------------------------------------------
// JPEG
// -----------------------------------------------------------------------------

class _JpegSize {
  const _JpegSize(this.width, this.height);
  final int width;
  final int height;
}

/// 扫 JPEG 段找 SOF0/1/2/3/5/6/7/9/10/11/13/14/15，从中取尺寸。
///
/// 跳过填充段（APPn、COM、DQT…）时要按段长度整体跳，不能逐字节扫——
/// 否则段内容里恰好出现的 `FF C0` 会被误当成 SOF。
_JpegSize? _parseJpegSize(Uint8List bytes) {
  int index = 2;
  while (index + 3 < bytes.length) {
    if (bytes[index] != 0xFF) {
      index++;
      continue;
    }

    // 跳过填充的 0xFF
    int marker = bytes[index + 1];
    while (marker == 0xFF && index + 2 < bytes.length) {
      index++;
      marker = bytes[index + 1];
    }

    // 无参数的标记
    if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      index += 2;
      continue;
    }
    // 图像数据开始 / 结束，后面没有 SOF 了
    if (marker == 0xDA || marker == 0xD9) {
      return null;
    }

    if (index + 4 > bytes.length) {
      return null;
    }
    final int length = (bytes[index + 2] << 8) | bytes[index + 3];
    if (length < 2) {
      return null;
    }

    final bool isSof = (marker >= 0xC0 && marker <= 0xC3) ||
        (marker >= 0xC5 && marker <= 0xC7) ||
        (marker >= 0xC9 && marker <= 0xCB) ||
        (marker >= 0xCD && marker <= 0xCF);
    if (isSof) {
      // SOF: 长度(2) + 精度(1) + 高(2) + 宽(2)
      if (index + 9 > bytes.length) {
        return null;
      }
      final int height = (bytes[index + 5] << 8) | bytes[index + 6];
      final int width = (bytes[index + 7] << 8) | bytes[index + 8];
      return _JpegSize(width, height);
    }

    index += 2 + length;
  }
  return null;
}

// -----------------------------------------------------------------------------
// WebP
// -----------------------------------------------------------------------------

ImageHeader _parseWebp(Uint8List bytes) {
  // 12 字节 RIFF 头之后是 chunk: 4 字节 fourCC + 4 字节大小 + 数据
  if (bytes.length < 30) {
    return const ImageHeader(format: ImageFormat.webp);
  }
  final String fourCC = String.fromCharCodes(bytes.sublist(12, 16));

  if (fourCC == 'VP8X') {
    // 1 字节 flags + 3 字节保留，随后 canvas 宽-1、高-1 各 3 字节（小端）
    final int w = (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16)) + 1;
    final int h = (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16)) + 1;
    return ImageHeader(format: ImageFormat.webp, width: w, height: h);
  }
  if (fourCC == 'VP8 ') {
    // 关键帧头：3 字节 frame tag 后是 3 字节起始码 9D 01 2A，然后宽高各 2 字节（14 位有效）
    if (bytes.length < 30) {
      return const ImageHeader(format: ImageFormat.webp);
    }
    if (bytes[23] == 0x9D && bytes[24] == 0x01 && bytes[25] == 0x2A) {
      final int w = ((bytes[26] | (bytes[27] << 8)) & 0x3FFF);
      final int h = ((bytes[28] | (bytes[29] << 8)) & 0x3FFF);
      return ImageHeader(format: ImageFormat.webp, width: w, height: h);
    }
  }
  // VP8L 与未知变体：不解析尺寸，只认格式。
  return const ImageHeader(format: ImageFormat.webp);
}

// -----------------------------------------------------------------------------
// 工具
// -----------------------------------------------------------------------------

bool _startsWith(Uint8List bytes, List<int> prefix) {
  if (bytes.length < prefix.length) {
    return false;
  }
  for (int i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) {
      return false;
    }
  }
  return true;
}

int _readUint32BE(Uint8List bytes, int offset) {
  return (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}
