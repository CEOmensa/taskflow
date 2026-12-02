package cn.edu.cumt.taskflow

import java.io.File

/**
 * 把 `spool/pending` 里的条目逐条读出来，**不删除**。
 *
 * ## 为什么从 [NotificationSpool] 里拆出来
 *
 * 这段循环原来长在 `drainEntries` 里，而它一碰就是 `Context`、`Keystore`、
 * `android.util.Base64`——在 JVM 单测里跑不起来。于是「先隔离了一条、随后
 * 密钥不可用，前面那条还报不报」这类问题只能靠看代码保证，而 V2.18.5 的
 * 验收意见指出的正是这里的提前返回把已经发生的事实抹掉了。
 *
 * 拆开之后：文件读写、跳过被挡条目、隔离、计数全在这一层，**只用 `File`**；
 * 解密与解析通过 [decoder] 注入。生产传 Keystore 实现，测试传明文实现，
 * 两边跑的是同一条循环。
 *
 * ## 一层层分开的失败（这些不能混）
 *
 * - **密钥不可用**：现在读不了，不是内容坏了。立刻停手，一条都不动。
 * - **确定损坏**（Base64 坏 / 认证失败 / JSON 无效 / 空文件）：内容不可恢复，
 *   移进 `bad/` 保留密文，计数后继续。
 * - **隔离失败**：内容还在原地，计 [Report.quarantineFailed]，不谎称"已跳过"。
 * - **I/O / 未知**：可能只是这次没读到，原文件保留，分别计数。
 *
 * 提前返回时**已经发生的计数原样带走**：隔离了几条、几条读失败，都不能因为
 * 后面遇到密钥不可用就消失。
 */
class SpoolDrainLoop(
    private val pendingDir: File,
    private val badDir: File,
    private val decoder: (text: String, fileId: String) -> Decoded,
) {

    /** 一条条目的读取结果。 */
    sealed class Decoded {
        /**
         * 解密 + 解析成功。
         *
         * [map] 里的 `entryId` 是**密文自称的**那一个，循环会按文件名改写它
         * 并记下差异（见 [bindIdentity]）——身份不能由内容决定。
         */
        class Ok(val map: Map<String, Any?>) : Decoded()

        /** 确定损坏：Base64 / 认证标签 / JSON 任一明确坏掉。可以隔离。 */
        object Corrupt : Decoded()

        /** 密钥暂时取不到：剩下的都不动，报错让下一轮重试。 */
        object KeyUnavailable : Decoded()

        /** 读 / 解密时的 I/O 失败：内容可能完好，原样保留。 */
        object IoError : Decoded()

        /** 说不清：不当作损坏，原样保留。 */
        object Unknown : Decoded()
    }

    /**
     * 一轮读取的结果。
     *
     * [keyUnavailable] 为 true 表示循环**中途**停了：后面的条目这次没读到，
     * 但它们还在暂存里，不是丢失。
     *
     * [idMissing] / [idMismatch] 是**身份异常**的条数（V2.18.9）：
     *
     * - 缺失：密文里的 JSON 没有 `entryId`（旧格式），按文件名补上即可；
     * - 冲突：JSON 里的 `entryId` 与文件名不同，甚至是非法字符串。
     *
     * 两种都**不阻断**收取——内容是真的，丢掉才是损失。但必须报出来：冲突
     * 意味着这份文件可能被换过，而旧实现会把它当成"这条就是 B"，随后确认
     * 删除时删掉 B。
     */
    class Report(
        val items: List<Map<String, Any?>>,
        val corrupt: Int,
        val quarantineFailed: Int,
        val readFailed: Int,
        val unknownFailed: Int,
        val keyUnavailable: Boolean,
        val idMissing: Int = 0,
        val idMismatch: Int = 0,
    )

    /**
     * 跑一轮。
     *
     * [heldBack] 里的条目**直接跳过**，连读都不读：它们是迁移写进暂存、却
     * 证明不了记过进度的副本。交出去就会被写库并确认删除，而旧文件里还留着
     * 同一行——下一轮再搬一遍，用户看到重复消息。只跳过这几条，同一批里
     * 与旧迁移无关的新通知照常处理。
     */
    fun run(heldBack: Set<String> = emptySet()): Report {
        val items = ArrayList<Map<String, Any?>>()
        var corrupt = 0
        var quarantineFailed = 0
        var readFailed = 0
        var unknownFailed = 0
        var idMissing = 0
        var idMismatch = 0

        for (file in entryFiles()) {
            val fileId = file.name.removeSuffix(SpoolRules.ENTRY_SUFFIX)
            if (heldBack.contains(fileId)) {
                continue
            }
            // 1) **读文件**。读不出来是 I/O 问题，不是内容坏了：旧实现把读失败
            //    和 Base64 解析失败一起当成 null，于是一次临时性的文件错误就把
            //    可恢复的通知搬进了隔离目录。
            val text = try {
                file.readText(Charsets.UTF_8).trim()
            } catch (error: Exception) {
                when (SpoolRules.classifyFailure(error)) {
                    SpoolRules.FailureKind.IoError,
                    SpoolRules.FailureKind.KeyUnavailable,
                    -> readFailed += 1

                    else -> unknownFailed += 1
                }
                continue
            }
            // 2) 空文件里没有任何可恢复内容，按格式损坏处理。
            if (text.isEmpty()) {
                if (quarantine(file) == QuarantineResult.Moved) {
                    corrupt += 1
                } else {
                    quarantineFailed += 1
                }
                continue
            }
            when (val decoded = decoder(text, fileId)) {
                is Decoded.Ok -> {
                    // **身份以文件名为准**（V2.18.9）。密文里的 `entryId` 只能
                    // 当一致性检查：它决定的是"这份文件自称是谁"，而我们要交给
                    // 上层确认删除的是"我们实际读了哪个文件"。两者不一致时若
                    // 按内容走，就会删掉另一条从没被读过的文件。
                    val bound = bindIdentity(fileId, decoded.map)
                    if (bound.missing) idMissing += 1
                    if (bound.mismatch) idMismatch += 1
                    items.add(bound.map)
                }

                Decoded.Corrupt -> {
                    if (quarantine(file) == QuarantineResult.Moved) {
                        corrupt += 1
                    } else {
                        quarantineFailed += 1
                    }
                }

                // 中途密钥不可用：剩下的都不动，报错让调用方下次再试。
                // **已经发生的计数照样带走**——这正是 V2.18.5 验收指出的缺口。
                Decoded.KeyUnavailable -> return Report(
                    items = items,
                    corrupt = corrupt,
                    quarantineFailed = quarantineFailed,
                    readFailed = readFailed,
                    unknownFailed = unknownFailed,
                    keyUnavailable = true,
                    idMissing = idMissing,
                    idMismatch = idMismatch,
                )

                // 内容可能完好，**保留原文件**。
                Decoded.IoError -> readFailed += 1
                Decoded.Unknown -> unknownFailed += 1
            }
        }

        return Report(
            items = items,
            corrupt = corrupt,
            quarantineFailed = quarantineFailed,
            readFailed = readFailed,
            unknownFailed = unknownFailed,
            keyUnavailable = false,
            idMissing = idMissing,
            idMismatch = idMismatch,
        )
    }

    /** 一条条目归一化后的身份。 */
    private class Bound(
        val map: Map<String, Any?>,
        val missing: Boolean,
        val mismatch: Boolean,
    )

    /**
     * 把内容里的 `entryId` 换成文件名，并把不一致如实记下来。
     *
     * 为什么不直接丢掉内容：文件里的正文是真的，用户的通知不该因为一个身份
     * 字段对不上就消失。为什么不按内容 ID 确认：那会把确认操作指到另一个
     * 文件上（见类注释的"处理 A 不能删 B"）。
     */
    private fun bindIdentity(fileId: String, map: Map<String, Any?>): Bound {
        val raw = map[SpoolContent.ENTRY_ID]
        val contentId = when (raw) {
            null -> null
            is String -> raw
            else -> raw.toString()
        }
        val missing = contentId.isNullOrBlank()
        val mismatch = !missing && contentId != fileId
        val bound = LinkedHashMap<String, Any?>(map.size + 1)
        bound.putAll(map)
        bound[SpoolContent.ENTRY_ID] = fileId
        return Bound(bound, missing, mismatch)
    }

    /** 暂存里现有的条目，按文件名排序（entryId 前缀是时间，字典序即到达序）。 */
    private fun entryFiles(): List<File> {
        val files = try {
            pendingDir.listFiles { file: File ->
                file.isFile && file.name.endsWith(SpoolRules.ENTRY_SUFFIX)
            }
        } catch (_: Exception) {
            null
        } ?: return emptyList()
        return files.sortedBy { it.name }
    }

    private enum class QuarantineResult {
        /** 已经移出 pending，原文件不在了。 */
        Moved,

        /** 坏目录里已有副本，但原文件删不掉——内容保住了，位置还没腾出来。 */
        CopiedOriginalKept,

        /** 连副本都没写成。原文件必须原样保留。 */
        Failed,
    }

    /**
     * 把一条读不出的条目移进 `bad/`，**保留密文**。
     *
     * 只有原文件真的不在了才算 [QuarantineResult.Moved]：「复制成功但删不掉」
     * 被当成已隔离的话，计数说搬走了，下一轮还会读到同一份、再计一次。
     */
    private fun quarantine(file: File): QuarantineResult {
        return try {
            if (!badDir.isDirectory && !badDir.mkdirs()) {
                return QuarantineResult.Failed
            }
            val target = File(badDir, file.name)
            if (file.renameTo(target)) {
                return QuarantineResult.Moved
            }
            // 跨挂载点或目标已存在时 rename 会失败，退一步复制再删。
            // 上一轮已经复制过（内容长度一致）就不再重复写一遍。
            if (!target.isFile || target.length() != file.length()) {
                file.copyTo(target, overwrite = true)
            }
            if (!target.isFile || target.length() != file.length()) {
                QuarantineResult.Failed
            } else if (file.delete()) {
                QuarantineResult.Moved
            } else {
                QuarantineResult.CopiedOriginalKept
            }
        } catch (_: Exception) {
            QuarantineResult.Failed
        }
    }
}
