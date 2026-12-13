// 用真实模型文件验证 GGUF 读取器。
//
// 单元测试用的是合成字节，只能证明"按格式写死的字节能读对"；
// 这个脚本拿真实的 Qwen GGUF 打一遍，才能证明解析器面对真实元数据
// （几十条 KV、十几万条词表数组、各种类型混排）不会走偏。
//
// 用法（不需要先 pub get，package 结构已就绪）：
//   dart run tools/ai_local/gguf_probe.dart [目录或文件...]
//
// 不带参数时默认看 D:\ai-models 下的 .gguf 文件。
import 'dart:io';

import 'package:taskflow/features/ai_local/domain/gguf_metadata.dart';

Future<void> main(List<String> args) async {
  final List<String> targets = <String>[];

  if (args.isEmpty) {
    final Directory dir = Directory(r'D:\ai-models');
    if (!await dir.exists()) {
      stdout.writeln('目录不存在：${dir.path}');
      return;
    }
    await for (final FileSystemEntity e in dir.list()) {
      if (e is File && e.path.toLowerCase().endsWith('.gguf')) {
        targets.add(e.path);
      }
    }
  } else {
    for (final String a in args) {
      final FileSystemEntityType type = await FileSystemEntity.type(a);
      if (type == FileSystemEntityType.directory) {
        await for (final FileSystemEntity e in Directory(a).list()) {
          if (e is File && e.path.toLowerCase().endsWith('.gguf')) {
            targets.add(e.path);
          }
        }
      } else {
        targets.add(a);
      }
    }
  }

  if (targets.isEmpty) {
    stdout.writeln('没有找到 .gguf 文件');
    return;
  }

  int ok = 0;
  int failed = 0;

  for (final String path in targets) {
    final File file = File(path);
    final String name = path.split(RegExp(r'[\\/]')).last;
    final int bytes = await file.length();
    final Stopwatch sw = Stopwatch()..start();
    try {
      final GgufMetadata m = await GgufReader.readFile(file);
      sw.stop();
      ok++;
      stdout.writeln('✓ $name');
      stdout.writeln('    ${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB · '
          '读取 ${sw.elapsedMilliseconds} ms');
      stdout.writeln('    ${m.summary}');
      stdout.writeln('    tensor=${m.tensorCount} kv=${m.metadataCount} '
          'ctx=${m.contextLength ?? "（未读到）"}');
    } on GgufFormatException catch (error) {
      sw.stop();
      failed++;
      stdout.writeln('✗ $name');
      stdout.writeln('    ${error.problem.name}: ${error.detail}');
      stdout.writeln('    用户可见文案：${error.message}');
    } catch (error) {
      sw.stop();
      failed++;
      stdout.writeln('✗ $name  非预期异常：$error');
    }
    stdout.writeln('');
  }

  stdout.writeln('结果：通过 $ok / 失败 $failed / 共 ${targets.length}');
}
