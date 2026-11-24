package cn.edu.cumt.taskflow

import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.security.UnrecoverableKeyException
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 图片附件的文件级加密（项目二，P4a）。
 *
 * ## 和 [KeystoreBridge] 的关系
 *
 * 两者都是 AES-256-GCM、都由 Android Keystore 托管密钥，但**互不复用**：
 *
 * | | 数据库 | 附件 |
 * |---|---|---|
 * | 别名 | `taskflow.db.key.v1` | `taskflow.attachment.key.v1` |
 * | 加密对象 | 一个字符串（数据库口令） | 任意二进制文件 |
 *
 * 分开的理由：附件密钥将来要支持轮换和"清除所有附件"。
 *
 * ## 文件格式（cipherVersion = 1）
 *
 * ```
 * 偏移 0   : 1 字节  魔数 0x54 ('T')
 * 偏移 1   : 1 字节  版本 0x01
 * 偏移 2   : 12 字节 IV / nonce
 * 偏移 14  : 密文体 + 16 字节 GCM tag
 * ```
 *
 * ## 线程模型（重要）
 *
 * MethodChannel 的回调默认跑在 **Android 主线程**。20 MB 文件的 AES-GCM
 * 加解密 + 两次磁盘读写放在主线程会直接卡帧。因此除 `hasKey` / `keyStatus`
 * 这类纯查询外，全部丢到后台执行器，结果再 post 回主线程——
 * `MethodChannel.Result` 只能在主线程回调。
 *
 * 用**单线程**而不是线程池：加解密共用一把 Keystore 密钥，串行执行避免
 * 多个 Cipher 并发初始化时的 Keystore 内部竞争，也天然限制了内存峰值
 * （一个 20 MB 文件峰值约 40 MB，并发两个就是 80 MB）。
 *
 * ## 密钥生命周期（本轮修补的核心）
 *
 * 密钥**只在"确认这是首次使用"时才允许创建**。判断权在 Dart 侧
 * （它才知道有没有历史附件记录），这里通过 `allowCreateKey` 参数接收。
 *
 * 为什么不能在原生层自己判断"没有就建一把"：一旦密钥丢了（系统重置、
 * 清除凭据、换机恢复备份），自动新建会让**新图片正常、旧图片全部解不开**，
 * 而旧图片报出来的还是"认证标签失败"，看起来像文件损坏。用户会以为是
 * 某张图片坏了，实际是他所有的历史附件永久失效了。
 */
object AttachmentCipherBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/attachment-cipher"

    /** 附件专用密钥别名。改别名 = 现有附件全部失效，**不要改**。 */
    private const val KEY_ALIAS = "taskflow.attachment.key.v1"

    private const val KEYSTORE = "AndroidKeyStore"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val IV_BYTES = 12

    /** 性能日志标签。只记字节数与耗时，**不记路径、不记密钥**。 */
    private const val TAG_PERF = "AttachmentPerf"

    private const val MAGIC: Byte = 0x54
    private const val VERSION: Byte = 0x01
    private const val HEADER_BYTES = 2 + IV_BYTES

    /** GCM 认证标签字节数，用于从密文长度反推明文长度。 */
    private const val TAG_BYTES = 16

    /** 单文件上限 20 MB。超限在读取之前就拒绝，不会把文件读进内存。 */
    private const val MAX_BYTES = 20L * 1024 * 1024

    /**
     * 流式处理的块大小。
     *
     * **不要改回"整个文件 readBytes + doFinal"**：那样 20 MB 的文件在同一时刻
     * 需要 20 MB 明文 + 20 MB 密文 + 若干份 `copyOfRange` 副本，接近 60–80 MB。
     * 实测在 Dalvik 堆上限 68 MB 的机器上会触发连续 GC（`Suspending all threads`
     * 几十次），而 ART 的 GC 是 **stop-the-world**——它会把 Flutter 的 UI 线程
     * 一起停住，表现为整段界面冻结、连「正在保存」的转圈都不转。19 MB 图片实测
     * 冻结约 110 秒。分块之后内存峰值只与块大小有关。
     */
    private const val CHUNK_BYTES = 256 * 1024

    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "attachment-cipher").apply { isDaemon = true }
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // 纯查询：Keystore getEntry 是毫秒级，留在主线程没问题。
            "hasKey" -> result.success(hasKey())
            "keyStatus" -> result.success(keyStatus())

            "encryptFile" -> {
                val src = call.argument<String>("sourcePath")
                val dst = call.argument<String>("targetPath")
                // 缺省 false：宁可失败，也不要偷偷建一把新密钥。
                val allowCreate = call.argument<Boolean>("allowCreateKey") ?: false
                if (src.isNullOrEmpty() || dst.isNullOrEmpty()) {
                    result.error("BAD_ARGS", "missing path", null)
                    return
                }
                val source = File(src)
                val target = File(dst)
                runAsync(result) { encryptFile(source, target, allowCreate) }
            }

            "decryptToBytes" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.error("BAD_ARGS", "missing path", null)
                    return
                }
                val file = File(path)
                runAsync(result) { decryptToBytes(file) }
            }

            "sha256File" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.error("BAD_ARGS", "missing path", null)
                    return
                }
                val file = File(path)
                runAsync(result) { sha256OfFile(file) }
            }

            else -> result.notImplemented()
        }
    }

    /** 在后台线程跑 [block]，结果回主线程。异常按类型翻译成错误码。 */
    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (error: TooLargeException) {
                fail(result, "TOO_LARGE", "file exceeds $MAX_BYTES bytes")
            } catch (error: KeyMissingException) {
                fail(result, "KEY_MISSING", "attachment key absent")
            } catch (error: KeyInvalidException) {
                fail(result, "KEY_INVALID", error.reason)
            } catch (error: AuthTagFailedException) {
                fail(result, "AUTH_TAG_FAILED", "gcm tag mismatch")
            } catch (error: CorruptBlobException) {
                fail(result, "CORRUPT", error.reason)
            } catch (error: java.io.IOException) {
                fail(result, "IO", error.javaClass.simpleName)
            } catch (error: Exception) {
                // 只回类名：message 可能带路径或 Keystore 内部信息。
                fail(result, "CIPHER_ERROR", error.javaClass.simpleName)
            }
        }
    }

    private fun fail(result: MethodChannel.Result, code: String, detail: String) {
        mainHandler.post { result.error(code, detail, null) }
    }

    // -------------------------------------------------------------------------
    // 加解密
    // -------------------------------------------------------------------------

    /**
     * 加密 [source] 到 [target]。
     *
     * [allowCreateKey] 为 false 时，密钥不存在就**直接失败**，绝不新建。
     *
     * 全程流式：读一块 → 喂给 Cipher / MessageDigest → 写一块。
     * 密文格式与"整块 doFinal"完全一致（GCM 本质是流密码，分块 update
     * 与一次性 doFinal 的输出字节相同），所以已存在的密文仍然可读。
     */
    private fun encryptFile(source: File, target: File, allowCreateKey: Boolean): Map<String, Any> {
        if (!source.isFile) {
            throw java.io.FileNotFoundException("source missing")
        }
        if (source.length() > MAX_BYTES) {
            throw TooLargeException()
        }

        val started = System.currentTimeMillis()
        val key = if (allowCreateKey) getOrCreateKey() else requireKey()

        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        if (iv == null || iv.size != IV_BYTES) {
            throw IllegalStateException("unexpected iv length")
        }

        val header = ByteArray(HEADER_BYTES)
        header[0] = MAGIC
        header[1] = VERSION
        System.arraycopy(iv, 0, header, 2, IV_BYTES)

        val digest = MessageDigest.getInstance("SHA-256")
        var plainSize = 0L

        // 先写临时文件再改名：避免"写到一半被杀"留下半截密文被当成有效附件。
        val temp = File(target.path + ".part")
        try {
            temp.outputStream().use { out ->
                out.write(header)
                source.inputStream().use { input ->
                    val buffer = ByteArray(CHUNK_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        digest.update(buffer, 0, read)
                        plainSize += read
                        val chunk = cipher.update(buffer, 0, read)
                        if (chunk != null && chunk.isNotEmpty()) out.write(chunk)
                    }
                }
                val tail = cipher.doFinal()
                if (tail != null && tail.isNotEmpty()) out.write(tail)
                out.flush()
            }
        } catch (error: javax.crypto.ShortBufferException) {
            temp.delete()
            throw java.io.IOException("buffer too small")
        } catch (error: java.security.GeneralSecurityException) {
            temp.delete()
            throw java.io.IOException(error.javaClass.simpleName)
        } catch (error: java.io.IOException) {
            temp.delete()
            throw error
        }

        if (target.exists() && !target.delete()) {
            temp.delete()
            throw java.io.IOException("cannot replace target")
        }
        if (!temp.renameTo(target)) {
            temp.delete()
            throw java.io.IOException("rename failed")
        }

        Log.d(
            TAG_PERF,
            "encrypt plain=${plainSize}B cost=${System.currentTimeMillis() - started}ms"
        )

        return mapOf(
            "nonce" to Base64.encodeToString(iv, Base64.NO_WRAP),
            "sha256" to hexOf(digest.digest()),
            "plainSize" to plainSize.toInt(),
            "cipherSize" to target.length()
        )
    }

    /**
     * 解密成字节，交给 Dart 直接渲染。
     *
     * **不落任何临时明文文件**：解密结果只在内存里存在一次。
     *
     * 明文长度由密文长度反推（`总长 - 头部 - tag`），因此可以直接按精确大小
     * 分配输出数组，再用 `cipher.update(in, off, len, out, outOff)` 就地写入，
     * 不再产生 `readBytes` / `copyOfRange` 那种额外副本。
     */
    private fun decryptToBytes(source: File): Map<String, Any> {
        if (!source.isFile) {
            throw java.io.FileNotFoundException("cipher file missing")
        }
        if (source.length() > MAX_BYTES + HEADER_BYTES + TAG_BYTES) {
            throw TooLargeException()
        }
        val fileLength = source.length()
        if (fileLength <= HEADER_BYTES + TAG_BYTES) {
            throw CorruptBlobException("too short")
        }

        val started = System.currentTimeMillis()
        val expectedPlain = (fileLength - HEADER_BYTES - TAG_BYTES).toInt()
        if (expectedPlain <= 0) {
            throw CorruptBlobException("too short")
        }

        val header = ByteArray(HEADER_BYTES)
        val plain = ByteArray(expectedPlain)
        var written = 0
        var consumed = 0

        source.inputStream().use { input ->
            var filled = 0
            while (filled < HEADER_BYTES) {
                val read = input.read(header, filled, HEADER_BYTES - filled)
                if (read <= 0) throw CorruptBlobException("truncated header")
                filled += read
            }
            if (header[0] != MAGIC) throw CorruptBlobException("bad magic")
            if (header[1] != VERSION) throw CorruptBlobException("unsupported version")

            val iv = header.copyOfRange(2, HEADER_BYTES)
            val key = requireKey()
            val cipher = Cipher.getInstance(TRANSFORMATION)
            try {
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
                val buffer = ByteArray(CHUNK_BYTES)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    consumed += read
                    if (consumed > expectedPlain + TAG_BYTES) {
                        throw CorruptBlobException("length mismatch")
                    }
                    // 输出走进 plain 的当前位置。不同 provider 的 update 行为不同：
                    // 有的边读边出，有的把整段缓冲到 doFinal 才出——两种都在这里兼容。
                    written += cipher.update(buffer, 0, read, plain, written)
                }
                written += cipher.doFinal(plain, written)
            } catch (error: AEADBadTagException) {
                // 内容被改过，或这段密文不是这把密钥加的。**不等于文件坏了**。
                throw AuthTagFailedException()
            } catch (error: KeyPermanentlyInvalidatedException) {
                throw KeyInvalidException("permanently invalidated")
            } catch (error: UnrecoverableKeyException) {
                throw KeyInvalidException("unrecoverable")
            } catch (error: javax.crypto.ShortBufferException) {
                throw CorruptBlobException("short buffer")
            } catch (error: java.security.GeneralSecurityException) {
                // IV 长度不对、算法参数非法等：属于密文头部/环境问题，
                // 既不是"密钥失效"，也不是"内容被改"。单独归为结构损坏。
                throw CorruptBlobException(error.javaClass.simpleName)
            }
        }

        if (written != plain.size) {
            throw CorruptBlobException("length mismatch")
        }
        Log.d(
            TAG_PERF,
            "decrypt plain=${written}B cost=${System.currentTimeMillis() - started}ms"
        )

        return mapOf(
            "bytes" to plain,
            "nonce" to Base64.encodeToString(header.copyOfRange(2, HEADER_BYTES), Base64.NO_WRAP),
            "sha256" to hexOf(MessageDigest.getInstance("SHA-256").digest(plain))
        )
    }

    // -------------------------------------------------------------------------
    // 密钥
    // -------------------------------------------------------------------------

    private fun getOrCreateKey(): SecretKey {
        // 条目存在但取不出密钥，属于**永久失效**，绝不能顺手造一把新的：
        // 造了之后旧密文全部解不开，而错误还会以"认证标签失败"的形式出现。
        val existing = try {
            keyStore().getEntry(KEY_ALIAS, null)
        } catch (error: UnrecoverableKeyException) {
            throw KeyInvalidException("unrecoverable")
        }
        if (existing != null) {
            return (existing as? KeyStore.SecretKeyEntry)?.secretKey
                ?: throw KeyInvalidException("entry not usable")
        }

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                // 不要求用户认证。注意：本模拟器环境大概率走软件实现，
                // 不能据此断言物理手机会用 TEE / StrongBox（见 docs）。
                .setUserAuthenticationRequired(false)
                .build()
        )
        return generator.generateKey()
    }

    /** 只取已有密钥，**绝不新建**。 */
    private fun requireKey(): SecretKey {
        val entry = try {
            keyStore().getEntry(KEY_ALIAS, null)
        } catch (error: UnrecoverableKeyException) {
            throw KeyInvalidException("unrecoverable")
        }
        if (entry == null) {
            throw KeyMissingException()
        }
        // 条目在但不是可用的 SecretKeyEntry = 永久失效，不是"缺失"。
        return (entry as? KeyStore.SecretKeyEntry)?.secretKey
            ?: throw KeyInvalidException("entry not usable")
    }

    private fun hasKey(): Boolean = keyStatus() == "available"

    /**
     * 密钥状态，给 Dart 侧判断"能不能建新密钥"用。
     *
     * - `absent`：Keystore 里没有这个别名（可能首次使用，也可能被清掉了）
     * - `available`：能取出来
     * - `invalid`：条目在但取不出密钥材料（永久失效）
     */
    private fun keyStatus(): String {
        return try {
            when (keyStore().getEntry(KEY_ALIAS, null)) {
                is KeyStore.SecretKeyEntry -> "available"
                null -> "absent"
                else -> "invalid"
            }
        } catch (error: UnrecoverableKeyException) {
            "invalid"
        } catch (error: Exception) {
            // Keystore 本身不可用也按 absent 报；Dart 侧会再结合
            // "有没有历史附件"来决定是否允许创建，不会单凭这个值就建密钥。
            "absent"
        }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    // -------------------------------------------------------------------------
    // 工具
    // -------------------------------------------------------------------------

    /// 流式算文件哈希：不把文件整体读进内存（同样是为了避开 GC 风暴）。
    private fun sha256OfFile(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(CHUNK_BYTES)
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
            }
        }
        return hexOf(digest.digest())
    }

    private fun hexOf(digest: ByteArray): String {
        val builder = StringBuilder(digest.size * 2)
        for (byte in digest) {
            builder.append(String.format("%02x", byte))
        }
        return builder.toString()
    }

    private class TooLargeException : RuntimeException()

    private class CorruptBlobException(val reason: String) : RuntimeException(reason)

    private class AuthTagFailedException : RuntimeException()

    private class KeyMissingException : RuntimeException()

    private class KeyInvalidException(val reason: String) : RuntimeException(reason)
}
