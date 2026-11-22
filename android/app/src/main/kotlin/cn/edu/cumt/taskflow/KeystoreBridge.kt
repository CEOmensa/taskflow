package cn.edu.cumt.taskflow

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 用 Android Keystore 包裹数据库密钥（项目二，P3）。
 *
 * ## 它只做三件事
 *
 * - `wrap`：把 Dart 侧生成的随机数据库密钥，用 Keystore 里的 AES-256 密钥加密，
 *   返回 `Base64(IV + 密文 + 认证标签)`；
 * - `unwrap`：拆出 IV，解密回原始密钥；
 * - `hasKey`：诊断用，看看 Keystore 里还在不在。
 *
 * ## 两条不能违反的规则
 *
 * 1. **`unwrap` 绝不自动创建新密钥**。密钥丢了就是丢了，造一个新的只会
 *    解不开旧密文，还会把"密钥缺失"伪装成"密码错误"，让排查方向完全跑偏。
 *    只有 `wrap` 这条"首次安装"的路径允许 `getOrCreateKey`。
 * 2. **返回给 Dart 的错误里不带密钥材料、不带密文**，只给异常类名。
 *
 * ## 为什么密钥不可导出
 *
 * `AndroidKeyStore` 里的密钥由系统（TEE/StrongBox 或软件实现）托管，
 * 应用只能请求"用它加解密"，`getEncoded()` 返回 null。即使 APK 被反编译、
 * 手机被 root，攻击者也拿不到这把包裹密钥——只能在本机、以本应用身份调用。
 */
object KeystoreBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/keystore"

    /** Keystore 条目别名。改别名等于丢弃所有旧库，**不要改**。 */
    private const val KEY_ALIAS = "taskflow.db.key.v1"

    private const val KEYSTORE = "AndroidKeyStore"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val IV_BYTES = 12

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "wrap" -> {
                    val plain = call.argument<String>("plain")
                    if (plain.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "plain is empty", null)
                        return
                    }
                    result.success(wrap(plain))
                }
                "unwrap" -> {
                    val blob = call.argument<String>("blob")
                    if (blob.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "blob is empty", null)
                        return
                    }
                    result.success(unwrap(blob))
                }
                "hasKey" -> result.success(hasKey())
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            // 只回类名：异常 message 里可能带 Keystore 内部信息。
            result.error("KEYSTORE_ERROR", error.javaClass.simpleName, null)
        }
    }

    private fun wrap(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val cipherText = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))

        val blob = ByteArray(iv.size + cipherText.size)
        System.arraycopy(iv, 0, blob, 0, iv.size)
        System.arraycopy(cipherText, 0, blob, iv.size, cipherText.size)
        return Base64.encodeToString(blob, Base64.NO_WRAP)
    }

    private fun unwrap(blobBase64: String): String {
        val blob = Base64.decode(blobBase64, Base64.NO_WRAP)
        if (blob.size <= IV_BYTES) {
            throw IllegalArgumentException("blob too short")
        }
        val iv = blob.copyOfRange(0, IV_BYTES)
        val cipherText = blob.copyOfRange(IV_BYTES, blob.size)

        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, getExistingKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
        return String(cipher.doFinal(cipherText), Charsets.UTF_8)
    }

    /** 首次安装：没有就生成一把 AES-256-GCM 密钥。 */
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
                // 不要求用户认证：数据库要在应用启动时就打开，
                // 要求指纹会让"打开应用"变成"先按指纹再等库"。
                // 设备已加密 + 应用沙箱 + 密钥不可导出，已经覆盖主要威胁模型。
                .setUserAuthenticationRequired(false)
                .build()
        )
        return generator.generateKey()
    }

    /** 解包时只取已有密钥，**绝不创建**。 */
    private fun getExistingKey(): SecretKey {
        val entry = keyStore().getEntry(KEY_ALIAS, null)
        return (entry as? KeyStore.SecretKeyEntry)?.secretKey
            ?: throw IllegalStateException("keystore key missing")
    }

    private fun hasKey(): Boolean {
        return try {
            keyStore().getEntry(KEY_ALIAS, null) is KeyStore.SecretKeyEntry
        } catch (error: Exception) {
            false
        }
    }

    private fun keyStore(): KeyStore {
        return KeyStore.getInstance(KEYSTORE).apply { load(null) }
    }
}
