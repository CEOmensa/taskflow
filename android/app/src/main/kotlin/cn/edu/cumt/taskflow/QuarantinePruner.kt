package cn.edu.cumt.taskflow

import java.io.File

/**
 * 隔离目录的裁剪：**证据优先于容量**。
 *
 * 这里只碰 `File`，因此可以在 JVM 单测里用真实临时目录跑——包括"旧队列状态
 * 不明"这种故障注入。V2.18.7 把这段逻辑写在 `NotificationSpool` 里，要
 * `Context` 才能跑，于是"判断不了时会不会误删证据"只能靠读代码。
 *
 * 规则见 [SpoolRules.protectsLegacyEvidence]：只有确认旧队列不在，`.legacy`
 * 才参与按容量裁剪；`Present` 与 `Unknown` 一律保护。
 *
 * 保护是有代价的：被保护的文件**照样计入**条数与字节，所以删完能删的还超限
 * 时，[Result.deferred] 为 `true`——这是"没清完"的事实，要如实往上报，
 * 不能报成清理完成。
 */
object QuarantinePruner {

    /** [removed] 是真正删掉的文件数，[deferred] 表示删完仍然超限。 */
    class Result(val removed: Int, val deferred: Boolean)

    fun prune(
        dir: File,
        presence: SpoolRules.LegacyPresence,
        maxEntries: Int = SpoolRules.MAX_QUARANTINE_ENTRIES,
        maxBytes: Long = SpoolRules.MAX_QUARANTINE_BYTES,
    ): Result {
        val files = try {
            dir.listFiles { file: File ->
                file.isFile &&
                    (file.name.endsWith(SpoolRules.ENTRY_SUFFIX) ||
                        file.name.endsWith(LEGACY_SUFFIX))
            }
        } catch (_: Exception) {
            null
        } ?: return Result(0, false)
        if (files.isEmpty()) {
            return Result(0, false)
        }

        val guarded = if (SpoolRules.protectsLegacyEvidence(presence)) {
            files.filter { it.name.endsWith(LEGACY_SUFFIX) }
        } else {
            emptyList()
        }
        val prunable = if (guarded.isEmpty()) {
            files.toList()
        } else {
            files.filterNot { guarded.contains(it) }
        }

        val oldestFirst = prunable.sortedBy { it.lastModified() }
        val plan = SpoolRules.prunePlan(
            sizesOldestFirst = oldestFirst.map { it.length() },
            protectedCount = guarded.size,
            protectedBytes = guarded.sumOf { it.length() },
            maxEntries = maxEntries,
            maxBytes = maxBytes,
        )

        var removed = 0
        for (index in 0 until plan.removeOldest) {
            if (oldestFirst[index].delete()) {
                removed += 1
            }
        }
        return Result(removed, plan.deferred)
    }

    /**
     * 隔离原文的后缀。定义在 [LegacySpoolMigrator] 那边（迁移器要用它找证据），
     * 这里只做引用，避免两处各写一份字符串。
     */
    const val LEGACY_SUFFIX = LegacySpoolMigrator.LEGACY_QUARANTINE_SUFFIX
}
