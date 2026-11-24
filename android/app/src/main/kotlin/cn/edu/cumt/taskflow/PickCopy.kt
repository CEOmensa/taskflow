package cn.edu.cumt.taskflow

import java.io.File
import java.io.IOException
import java.io.InputStream

/**
 * 选图时落临时明文的硬上限：**按实际读到的字节数**算，20 MiB。
 *
 * 刻意不去查 `OpenableColumns.SIZE`：那个数由提供方给，可能缺失、可能是 0、
 * 也可能和实际内容不符。真正写进缓存的字节数只有我们自己数的最准。
 * 和 `AttachmentService` 的 20 MB 校验口径一致（同为 20 × 1024 × 1024）。
 */
const val PICK_MAX_BYTES: Long = 20L * 1024L * 1024L

/** 复制过程中发现实际内容超过 [PICK_MAX_BYTES]。 */
class PickTooLargeException : IOException("picked image exceeds 20 MiB")

/**
 * 把系统选中的那一份拷进应用私有缓存，返回实际复制的字节数。
 *
 * 三条铁律：
 *
 * 1. **按实际读取计数**：不看提供方报告的大小，所以"未知大小"或"报错的大小"
 *    都不会让限制失效；超限在写第 `maxBytes + 1` 个字节之前就停。
 * 2. **异常即清残片**：读写失败、超限、任何 Throwable，都立刻尽力删掉
 *    [target]。这只可能是本次在 `cacheDir/p4b-pick/` 下创建的临时文件；
 *    [input] 是只读流，**用户的原图永远不会被这里删掉**。
 * 3. **删不掉也不吞异常**：删除失败照原样抛出去，残片留给下次启动的
 *    `sweepCache` 兜底（它是保护期 1 小时，不是滞留上限）。
 *
 * [deleteTemp] 只在测试里替换，用来验证"删除失败后仍抛出原异常"。
 */
internal fun copyPickedImage(
    input: InputStream,
    target: File,
    maxBytes: Long = PICK_MAX_BYTES,
    deleteTemp: (File) -> Boolean = { it.delete() },
): Long {
    var copied = 0L
    val buffer = ByteArray(64 * 1024)
    try {
        target.outputStream().use { out ->
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read == 0) continue
                // 先判后写：超出部分一个字节都不落盘。减法形式避免 long 溢出。
                if (copied > maxBytes - read) {
                    throw PickTooLargeException()
                }
                out.write(buffer, 0, read)
                copied += read
            }
        }
    } catch (error: Throwable) {
        runCatching { if (target.exists()) deleteTemp(target) }
        throw error
    }
    return copied
}
