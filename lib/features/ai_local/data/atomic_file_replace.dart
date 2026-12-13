import 'dart:io';

/// 一次原子替换的结果。
class ReplaceOutcome {
  const ReplaceOutcome.ok()
      : success = true,
        restored = true,
        error = null;

  const ReplaceOutcome.failedRestored(this.error)
      : success = false,
        restored = true;

  const ReplaceOutcome.failedLost(this.error)
      : success = false,
        restored = false;

  final bool success;

  /// 失败时旧文件是否已经恢复原位。
  ///
  /// 为 false 表示**旧模型真的没了**，必须明确告诉用户重新导入——
  /// 不能只说一句"替换失败"，那会让人以为原来的还能用。
  final bool restored;

  final Object? error;
}

typedef RenameFn = Future<void> Function(File source, String newPath);

/// 用"先挪走、再放入、成功后才删备份"的方式替换文件。
///
/// ## 为什么不是"先删旧的再改名"
///
/// 旧实现是 `delete(target)` 然后 `rename(temp, target)`。如果改名那一步失败
/// （磁盘满、权限、目标被占用），用户原有的、本来能用的模型就**凭空消失**了，
/// 只剩一句"导入失败"。导入一个新模型不该以毁掉旧模型为代价。
///
/// 这里改成：旧的先改名成 `.bak`（同目录内改名是原子的，不复制数据），
/// 新的放进去，成功后才删备份；任何一步失败就把 `.bak` 改回去。
class AtomicFileReplace {
  const AtomicFileReplace({this.rename});

  /// 测试注入点：替换改名实现以便模拟"第二步失败"。
  /// 生产代码不传，走 [File.rename]。
  final RenameFn? rename;

  Future<ReplaceOutcome> replace({
    required File temp,
    required File target,
    required File backup,
    bool keepBackup = false,
  }) async {
    final RenameFn rn = rename ?? (File f, String p) => f.rename(p);

    // 上一次失败可能留下一个 .bak。它已经不是"当前模型"了，清掉。
    // 清不掉不算致命错误——下一步的 rename 会覆盖它或失败并如实报错。
    if (await backup.exists()) {
      try {
        await backup.delete();
      } on FileSystemException {
        // 忽略：下面按实际情况处理
      }
    }

    final bool hadOld = await target.exists();
    if (hadOld) {
      try {
        await rn(target, backup.path);
      } on FileSystemException catch (error) {
        // 旧文件动不了：此时**什么都没有改变**，可以安全地放弃。
        return ReplaceOutcome.failedRestored(error);
      }
    }

    try {
      await rn(temp, target.path);
    } on FileSystemException catch (error) {
      if (!hadOld) {
        // 本来就没有旧模型，谈不上"丢失"。
        return ReplaceOutcome.failedRestored(error);
      }
      try {
        await rn(backup, target.path);
        return ReplaceOutcome.failedRestored(error);
      } on FileSystemException catch (restoreError) {
        // 新旧都没了/都乱了：这是最坏情况，必须让上层知道。
        return ReplaceOutcome.failedLost('$error；恢复旧模型也失败：$restoreError');
      }
    }

    if (hadOld && !keepBackup) {
      await discardBackup(backup);
    }
    return const ReplaceOutcome.ok();
  }

  /// 确认新文件已经"真正生效"（比如记录也写成功了）之后，删掉备份。
  Future<void> discardBackup(File backup) async {
    try {
      if (await backup.exists()) {
        await backup.delete();
      }
    } on FileSystemException {
      // 备份删不掉只是留下一个多余文件，不影响正确性。
      // 下次导入开头会再清一次。
    }
  }

  /// 把备份改回原位（记录写失败时用）。
  Future<bool> restoreBackup(File backup, File target) async {
    final RenameFn rn = rename ?? (File f, String p) => f.rename(p);
    try {
      if (!await backup.exists()) {
        return false;
      }
      try {
        await target.delete();
      } on FileSystemException {
        // 目标删不掉就直接改名覆盖，改不动会在下面抛
      }
      await rn(backup, target.path);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
