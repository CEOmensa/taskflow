import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/atomic_file_replace.dart';

/// 这一组测试存在的唯一理由：**导入新模型失败时，旧模型不能消失**。
/// 真机上的磁盘满是偶发的，不可能靠等它发生来验证，所以把改名操作做成
/// 可注入的，在这里把两条失败路径都走一遍。
void main() {
  late Directory root;
  late File temp;
  late File target;
  late File backup;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('atomic_replace_');
    temp = File('${root.path}${Platform.pathSeparator}model.importing.part');
    target = File('${root.path}${Platform.pathSeparator}model.gguf');
    backup = File('${root.path}${Platform.pathSeparator}model.gguf.bak');
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('首次落地：没有旧文件时直接把临时文件改名过去', () async {
    await temp.writeAsString('new');

    final ReplaceOutcome outcome = await const AtomicFileReplace()
        .replace(temp: temp, target: target, backup: backup);

    expect(outcome.success, isTrue);
    expect(await target.readAsString(), 'new');
    expect(await temp.exists(), isFalse);
    expect(await backup.exists(), isFalse);
  });

  test('替换成功：旧文件变成备份又随成功被清掉，不残留 .bak', () async {
    await target.writeAsString('old');
    await temp.writeAsString('new');

    final ReplaceOutcome outcome = await const AtomicFileReplace()
        .replace(temp: temp, target: target, backup: backup);

    expect(outcome.success, isTrue);
    expect(await target.readAsString(), 'new');
    expect(await backup.exists(), isFalse);
  });

  test('keepBackup=true：成功但备份先留着，等上层确认后再删', () async {
    await target.writeAsString('old');
    await temp.writeAsString('new');
    const AtomicFileReplace strategy = AtomicFileReplace();

    final ReplaceOutcome outcome = await strategy.replace(
      temp: temp,
      target: target,
      backup: backup,
      keepBackup: true,
    );

    expect(outcome.success, isTrue);
    expect(await target.readAsString(), 'new');
    expect(await backup.readAsString(), 'old');

    await strategy.discardBackup(backup);
    expect(await backup.exists(), isFalse);
  });

  test('第二步改名失败：旧模型被放回原位，内容一字不差', () async {
    await target.writeAsString('old-model-bytes');
    await temp.writeAsString('new');
    const AtomicFileReplace strategy = AtomicFileReplace(
      rename: _failingOnPartRename,
    );

    final ReplaceOutcome outcome = await strategy.replace(
      temp: temp,
      target: target,
      backup: backup,
    );

    expect(outcome.success, isFalse);
    expect(outcome.restored, isTrue);
    // 这是整组测试的核心断言：用户原来的模型还在，且内容没变。
    expect(await target.exists(), isTrue);
    expect(await target.readAsString(), 'old-model-bytes');
  });

  test('改名失败且恢复也失败：必须自报"旧模型没救回来"，不能只说失败', () async {
    await target.writeAsString('old-model-bytes');
    await temp.writeAsString('new');
    const AtomicFileReplace strategy = AtomicFileReplace(
      rename: _failingOnEverything,
    );

    final ReplaceOutcome outcome = await strategy.replace(
      temp: temp,
      target: target,
      backup: backup,
    );

    expect(outcome.success, isFalse);
    expect(outcome.restored, isFalse);
    expect('${outcome.error}', contains('恢复旧模型也失败'));
  });

  test('旧文件挪不动：放弃前什么都没改，目标仍在原处', () async {
    await target.writeAsString('old-model-bytes');
    await temp.writeAsString('new');
    const AtomicFileReplace strategy = AtomicFileReplace(
      rename: _failingOnBackupRename,
    );

    final ReplaceOutcome outcome = await strategy.replace(
      temp: temp,
      target: target,
      backup: backup,
    );

    expect(outcome.success, isFalse);
    expect(outcome.restored, isTrue);
    expect(await target.readAsString(), 'old-model-bytes');
    expect(await temp.exists(), isTrue, reason: '临时文件应由上层清理，这里不动它');
  });

  test('restoreBackup 是把备份改回原名，目标先删掉', () async {
    await target.writeAsString('new');
    await backup.writeAsString('old');
    const AtomicFileReplace strategy = AtomicFileReplace();

    final bool restored = await strategy.restoreBackup(backup, target);

    expect(restored, isTrue);
    expect(await target.readAsString(), 'old');
    expect(await backup.exists(), isFalse);
  });
}

/// 模拟"临时文件改名到目标"这一步失败（磁盘满/目标被占用）。
Future<void> _failingOnPartRename(File source, String newPath) async {
  if (source.path.contains('.importing.part') && newPath.endsWith('model.gguf')) {
    throw const FileSystemException('No space left on device');
  }
  await source.rename(newPath);
}

/// 模拟最坏情况：新文件放不进去，旧文件也改不回去。
Future<void> _failingOnEverything(File source, String newPath) async {
  if (newPath.contains('model.gguf.bak')) {
    await source.rename(newPath);
    return;
  }
  if (source.path.contains('.importing.part') || source.path.contains('.bak')) {
    throw const FileSystemException('Input/output error');
  }
  await source.rename(newPath);
}

/// 模拟"旧文件挪不动"（被占用/只读），此时目录还没有被破坏。
Future<void> _failingOnBackupRename(File source, String newPath) async {
  if (newPath.contains('model.gguf.bak')) {
    throw const FileSystemException('Permission denied');
  }
  await source.rename(newPath);
}
