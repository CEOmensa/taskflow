package cn.edu.cumt.taskflow

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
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
 * | 加密对象 | 一个字符串（数据库口令，64 hex） | 任意二进制文件 |
 * | 输出 | Base64 密文，交给 SQLCipher | 独立 `.enc` 文件 |
 *
 * 分开的理由：附件密钥将来要支持轮换和"清除所有附件"，如果和数据库密钥
 * 共用一把，重置附件就得重加密整个数据库。
 *
 * ## 文件格式（cipherVersion = 1）
 *
 * ```
 * 偏移 0   : 1 字节  魔数 0x54 ('T')      —— 认得出这是本应用的密文
 * 偏移 1   : 1 字节  版本 0x01
 * 偏移 2   : 12 字节 IV / nonce           —— 每次加密全新随机
 * 偏移 14  : 密文体 + 16 字节 GCM tag
 * ```
 *
 * 头部自带 nonce，是为了让密文文件"能自证身份"。数据库里也存了一份 nonce，
 * 两者**必须一致**，不一致说明元数据和文件被错配过，按损坏处理而不是硬解。
 *
 * ## 三条硬规矩
 *
 * 1. **整数文件进内存**。图片有明确上限（[MAX_BYTES]），一次读完加密，
 *    比流式处理少一半出错机会；GCM 的 tag 校验也只在整块处理时才有意义。
 * 2. **解密绝不顺手建密钥**。密钥没了就是文件永久打不开，必须明确报错。
 * 3. **错误只回原因码**，不回异常 message——里面可能带文件路径。
 */
object AttachmentCipherBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/attachment-cipher"

    /** 附件专用密钥别名。改别名 = 现有附件全部失效，**不要改**。 */
    private const val KEY_ALIAS = "taskflow.attachment.key.v1"

    private const val KEYSTORE = "AndroidKeyStore"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val IV_BYTES = 12

    private const val MAGIC: Byte = 0x54
    private const val VERSION: Byte = 0x01
    private const val HEADER_BYTES = 2 + IV_BYTES

    /** 单文件上限 20 MB。超限直接拒绝，不进入加密流程。 */
    private const val MAX_BYTES = 20L * 1024 * 1024

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "encryptFile" -> {
                    val src = call.argument<String>("sourcePath")
                    val dst = call.argument<String>("targetPath")
                    if (src.isNullOrEmpty() || dst.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "missing path", null)
                        return
                    }
                    result.success(encryptFile(File(src), File(dst)))
                }
                "decryptToBytes" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "missing path", null)
                        return
                    }
                    result.success(decryptToBytes(File(path)))
                }
                "sha256File" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "missing path", null)
                        return
                    }
                    result.success(sha256Hex(File(path).readBytes()))
                }
                else -> result.notImplemented()
            }
        } catch (error: TooLargeException) {
            result.error("TOO_LARGE", "file exceeds ${MAX_BYTES} bytes", null)
        } catch (error: CorruptBlobException) {
            result.error("CORRUPT", error.reason, null)
        } catch (error: KeyMissingException) {
            result.error("KEY_MISSING", "attachment key missing", null)
        } catch (error: java.io.IOException) {
            result.error("IO", error.javaClass.simpleName, null)
        } catch (error: Exception) {
            // 只回类名：message 可能带路径或 Keystore 内部信息。
            result.error("CIPHER_ERROR", error.javaClass.simpleName, null)
        }
    }

    // -------------------------------------------------------------------------
    // 加解密
    // -------------------------------------------------------------------------

    /**
     * 加密 [source] 到 [target]，返回元数据。
     *
     * 返回值：
     * - `nonce`：Base64 的 12 字节 IV，调用方要原样存进 `attachments.nonce`；
     * - `sha256`：**明文**的 SHA-256（十六进制），用于日后校验解密结果；
     * - `plainSize` / `cipherSize`：明文字节数 / 密文文件字节数。
     *
     * 只要本方法返回成功，[target] 就是一个完整可解的密文文件。
     * 调用方在数据库写入失败时必须自己删掉它（`AttachmentService` 负责）。
     */
    private fun encryptFile(source: File, target: File): Map<String, Any> {
        if (!source.isFile) {
            throw java.io.FileNotFoundException("source missing")
        }
        if (source.length() > MAX_BYTES) {
            throw TooLargeException()
        }

        val plain = source.readBytes()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        if (iv == null || iv.size != IV_BYTES) {
            // 极少数实现的 IV 长度不是 12；头部格式固定为 12，不兼容就直接失败。
            throw IllegalStateException("unexpected iv length")
        }
        val cipherText = cipher.doFinal(plain)

        val header = ByteArray(HEADER_BYTES)
        header[0] = MAGIC
        header[1] = VERSION
        System.arraycopy(iv, 0, header, 2, IV_BYTES)

        // 先写临时文件再改名，避免"写到一半被杀"留下半截密文被当成有效附件。
        val temp = File(target.path + ".part")
        temp.outputStream().use { out ->
            out.write(header)
            out.write(cipherText)
            out.flush()
        }
        if (target.exists() && !target.delete()) {
            temp.delete()
            throw java.io.IOException("cannot replace target")
        }
        if (!temp.renameTo(target)) {
            temp.delete()
            throw java.io.IOException("rename failed")
        }

        return mapOf(
            "nonce" to Base64.encodeToString(iv, Base64.NO_WRAP),
            "sha256" to sha256Hex(plain),
            "plainSize" to plain.size,
            "cipherSize" to target.length()
        )
    }

    /**
     * 解密成字节，交给 Dart 直接渲染。
     *
     * **刻意不落任何临时明文文件**：解密结果只在内存里存在一次，
     * 渲染完由 Dart 侧的 GC 回收。落临时文件会把"加密了"这件事白做。
     *
     * 返回值除 `bytes` 外还带 `nonce` 与 `sha256`：
     * - `nonce` 取自文件头，Dart 侧要和数据库里存的比对——
     *   不一致说明元数据和文件被错配过（比如手工替换了文件），
     *   此时 GCM 仍能解密成功，但内容已经不是那条记录对应的图了；
     * - `sha256` 是**明文**的哈希，和数据库里存的比对，用于发现同类错配。
     *
     * 在 Kotlin 侧算哈希而不是回 Dart 算，是为了守住本项目
     * "零第三方依赖"的约定（Dart 标准库没有 SHA-256）。
     */
    private fun decryptToBytes(source: File): Map<String, Any> {
        if (!source.isFile) {
            throw java.io.FileNotFoundException("cipher file missing")
        }
        if (source.length() > MAX_BYTES + HEADER_BYTES + 16) {
            throw TooLargeException()
        }
        val blob = source.readBytes()
        if (blob.size <= HEADER_BYTES) {
            throw CorruptBlobException("too short")
        }
        if (blob[0] != MAGIC) {
            throw CorruptBlobException("bad magic")
        }
        if (blob[1] != VERSION) {
            throw CorruptBlobException("unsupported version")
        }

        val iv = blob.copyOfRange(2, HEADER_BYTES)
        val cipherText = blob.copyOfRange(HEADER_BYTES, blob.size)

        val cipher = Cipher.getInstance(TRANSFORMATION)
        // doFinal 自带 GCM tag 校验：密文被改过、被截断、密钥不对、头部错配，
        // 都会在这里抛 GeneralSecurityException（典型是 AEADBadTagException）。
        // 必须单独翻译成"损坏"，否则会落到通用异常分支，被 UI 报成
        // "请检查存储空间"——一个纯粹误导用户的提示。
        val plain: ByteArray = try {
            cipher.init(
                Cipher.DECRYPT_MODE,
                getExistingKey(),
                GCMParameterSpec(GCM_TAG_BITS, iv)
            )
            cipher.doFinal(cipherText)
        } catch (error: java.security.GeneralSecurityException) {
            throw CorruptBlobException(error.javaClass.simpleName)
        }

        return mapOf(
            "bytes" to plain,
            "nonce" to Base64.encodeToString(iv, Base64.NO_WRAP),
            "sha256" to sha256Hex(plain)
        )
    }

    // -------------------------------------------------------------------------
    // 密钥
    // -------------------------------------------------------------------------

    private fun getOrCreateKey(): SecretKey {
        keyStore().getEntry(KEY_ALIAS, null)?.let { entry ->
            (entry as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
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
                // 与数据库密钥一致：不要求用户认证。理由见 KeystoreBridge 注释。
                .setUserAuthenticationRequired(false)
                .build()
        )
        return generator.generateKey()
    }

    /** 解密路径只取已有密钥，**绝不新建**。 */
    private fun getExistingKey(): SecretKey {
        val entry = keyStore().getEntry(KEY_ALIAS, null)
        return (entry as? KeyStore.SecretKeyEntry)?.secretKey
            ?: throw KeyMissingException()
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    // -------------------------------------------------------------------------
    // 工具
    // -------------------------------------------------------------------------

    private fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val builder = StringBuilder(digest.size * 2)
        for (byte in digest) {
            builder.append(String.format("%02x", byte))
        }
        return builder.toString()
    }

    private class TooLargeException : RuntimeException()

    private class CorruptBlobException(val reason: String) : RuntimeException(reason)

    private class KeyMissingException : RuntimeException()
}
