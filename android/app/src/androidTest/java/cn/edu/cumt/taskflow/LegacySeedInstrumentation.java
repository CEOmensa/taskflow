package cn.edu.cumt.taskflow;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.os.Bundle;
import android.util.Log;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;

/**
 * 真机旧队列构造器。
 *
 * <p><b>⚠️ 只允许在专门的测试设备上用，并且只用于合成场景。</b>
 * <ul>
 *   <li>本工具会**改写应用数据**：重写旧队列文件 {@code spool.bin}、新增/覆盖暂存副本
 *       {@code pending/mig_*.nentry}。运行前必须已把整个
 *       {@code files/notification_spool/} 备份到宿主机。</li>
 *   <li>带**真实用户数据**的设备上**不要**运行：它会把真实内容替换成合成的测试内容，
 *       复原时也只保证字节一致，不保证内容对得上。</li>
 *   <li>它造出来的旧行是**合成内容**，不是历史真实通知。设备上的结论因此只覆盖
 *       "用当前 Keystore 密钥构造的密文"这一类场景。</li>
 * </ul>
 *
 * <p><b>为什么需要它</b>：暂存与旧队列的密文用的是 AndroidKeyStore 里那把
 * AES-256-GCM 密钥（别名 {@code taskflow.notification.spool.v1}），这把密钥
 * <b>不可导出</b>，宿主机拿不到——设备上那两个 {@code mig_*} 副本就是上一轮
 * 手工塞的<b>明文字节</b>，不是真密文。所以"能被当前 Keystore 解密的旧行"
 * 没法从宿主机造出来。
 *
 * <p>仪器化测试跑在<b>应用自己的进程</b>里（同 UID），因此能直接用这把密钥加密，
 * 造出<b>真密文</b>的旧行与副本，用来在真机上验证两条迁移分支。
 *
 * <table>
 *   <caption>两种模式</caption>
 *   <tr><th>模式</th><th>旧行明文</th><th>副本明文</th><th>期望结果</th></tr>
 *   <tr><td>unsupported</td><td>JSON 尾部还有内容</td><td>去掉尾部的同一份 JSON</td>
 *       <td>{@code legacy_content_unsupported}，暂停；不隔离、不删旧队列</td></tr>
 *   <tr><td>highprec</td><td>大整数 + 高精度小数</td><td>同一份内容但已被舍入</td>
 *       <td>{@code legacy_rebuild_unproven}，暂停；旧队列与副本逐字保留</td></tr>
 * </table>
 *
 * <p><b>安全约束</b>：
 * <ul>
 *   <li>模式必须<b>显式</b>指定（模式文件里写 {@code unsupported} / {@code highprec} /
 *       {@code diag}）。<b>不认识的模式、空文件、缺文件一律失败，不猜、不默认写入。</b></li>
 *   <li>写入模式还需要确认标记文件（内容逐字等于 {@code REWRITES-APP-DATA}），
 *       提醒这一次运行会改写应用数据。</li>
 *   <li>旧行<b>只加不改</b>：写入前要求 {@code spool.bin} 的后两行仍逐字是
 *       {@code L1} / {@code L2}（保留场景的原样），不满足就中止、什么都不写；</li>
 *   <li>合成行<b>永远放在第 0 行</b>，让迁移在第一行就停下，后面的保留行碰不到；</li>
 *   <li>副本按生产命名规则写：{@code mig_<fnv1a32>_00000.nentry}。</li>
 * </ul>
 *
 * <p><b>失败与复原</b>：失败会以 {@code status=FAILED} + 非 0 退出码报出来，
 * 且失败时不会有任何写入（所有校验都在写之前）。但**中途失败不保证自动恢复**——
 * 如果上一次构造已经写过文件、这一次中途失败，设备上可能残留上一次的合成内容。
 * 复原一律走宿主机备份覆盖 + SHA-256 校验，步骤见
 * {@code android/app/src/androidTest/README.md}。
 *
 * <p><b>怎么跑</b>（模式与确认标记都放在**目标应用**的私有目录，
 * 路径一律由 {@code getTargetContext().getFilesDir()} 得出，**不要在命令行里
 * 手写 /data/data/<包名>**——写死包名正是"装的是 devtest、写的却是正式包"
 * 这类事故的来源。下文的 {@code $DIR} 请按实际目标包现取：
 * {@code DIR=$("$ADB" shell "run-as $PKG pwd")/files"}）：
 * <pre>
 * adb shell "echo -n unsupported  &gt; $DIR/legacy_seed_mode"
 * adb shell "echo -n REWRITES-APP-DATA &gt; $DIR/legacy_seed_ack"
 * adb shell am instrument -w \
 *   $PKG.test/cn.edu.cumt.taskflow.LegacySeedInstrumentation
 * </pre>
 *
 * <p><b>禁止对隔离包 {@code cn.edu.cumt.taskflow.devtest} 使用。</b>
 * 它依赖正式包旧队列里保留的 {@code L1}/{@code L2} 行，对 devtest 跑没有意义；
 * 更糟的是照着老文档抄 `/data/data/<包名>` 的人一旦抄错，就会把模式文件写进
 * 另一个包。所以本工具在写任何文件之前会核对目标包名，不是正式包直接中止
 * （见 {@link #PRODUCTION_PACKAGE}）。
 */
public class LegacySeedInstrumentation extends Instrumentation {

    private static final String TAG = "LegacySeed";
    private static final String ALIAS = "taskflow.notification.spool.v1";

    /**
     * 本工具**唯一**允许的目标包。
     *
     * <p>它构造的是正式包旧队列的形态（`spool.bin` 尾部必须逐字是 {@code L1} /
     * {@code L2}），对隔离包 {@code cn.edu.cumt.taskflow.devtest} 跑既没意义，
     * 又会把"可以用它对 devtest 造数据"这个误解坐实——那正是最危险的一条路：
     * 文档里的 {@code /data/data/<包名>} 一旦抄错，模式文件就落进了别的包。
     *
     * <p>所以这里做一道**在写任何文件之前**的硬闸：目标包不等于本常量就中止。
     * 对正式包的行为与以前完全一致（包名相同 → 放行 → 原有校验照旧）。
     */
    public static final String PRODUCTION_PACKAGE = "cn.edu.cumt.taskflow";

    /** 模式文件名（放在应用私有目录，宿主机以 root 写入）。 */
    public static final String MODE_FILE = "legacy_seed_mode";
    /**
     * 确认标记文件名。
     *
     * <p>写入会**改写应用数据**（旧队列文件 + 暂存副本），所以必须显式放行：
     * 光有模式文件不够，还得有这个文件，内容逐字等于 {@link #ACK_TEXT}。
     * 少一个就失败退出、什么都不写。
     */
    public static final String ACK_FILE = "legacy_seed_ack";
    /** 确认标记内容。 */
    public static final String ACK_TEXT = "REWRITES-APP-DATA";
    /** 模式：旧行明文尾部多一段内容 → 读不全。 */
    public static final String MODE_UNSUPPORTED = "unsupported";
    /** 模式：大整数 + 高精度小数，副本是已被舍入的版本。 */
    public static final String MODE_HIGHPREC = "highprec";
    /** 模式：只做诊断，不写任何文件。 */
    public static final String MODE_DIAG = "diag";
    /** 结果文件名：每次运行都写（成功与失败都写），宿主机读它判定成败。 */
    public static final String RESULT_FILE = "legacy_seed_result.txt";
    private static final String SPOOL_DIR = "notification_spool";
    private static final String LEGACY_NAME = "spool.bin";
    private static final String ENTRY_SUFFIX = ".nentry";

    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override
    public void onStart() {
        Bundle out = new Bundle();
        String status;
        String detail;
        try {
            Context context = getTargetContext();
            String mode = readMode(context);
            detail = run(context, mode);
            status = "OK";
            out.putString("report", detail);
            Log.i(TAG, "status=OK\n" + detail);
        } catch (Throwable t) {
            // 失败**不崩进程**：崩了只剩一句 "Process crashed"，反而看不清原因。
            // 这里把状态、原因、处置建议都写进结果与日志。
            status = "FAILED";
            detail = t.getClass().getName() + ": " + t.getMessage();
            out.putString("status", status);
            out.putString("error", detail);
            out.putString(
                "hint",
                "构造失败，设备上的应用数据可能已被改动（若此前跑过构造）。"
                    + "请用备份复原并核对 SHA-256，详见 android/app/src/androidTest/README.md。");
            Log.e(TAG, "status=FAILED | " + detail);
        }
        // 结果文件是**判定成败的依据**：`am instrument` 的退出码在这台镜像上
        // 成功与失败都是 0，光看退出码判不出来。
        writeResultFile(status, detail);
        finish(status.equals("OK") ? Activity.RESULT_OK : Activity.RESULT_CANCELED, out);
    }

    /** 把结果写进设备上的一个文件，供宿主机读取判定。 */
    private void writeResultFile(String status, String detail) {
        try {
            File file = new File(getTargetContext().getFilesDir(), RESULT_FILE);
            String body = "status=" + status + "\n"
                + "time=" + System.currentTimeMillis() + "\n"
                + detail + "\n";
            Files.write(file.toPath(), body.getBytes(StandardCharsets.UTF_8));
        } catch (Exception e) {
            Log.e(TAG, "结果文件写不出来：" + e.getClass().getSimpleName());
        }
    }

    /**
     * 目标包必须是正式包，否则**什么都不写**就中止。
     *
     * <p>为什么用 {@code context.getPackageName()} 而不是比较文件路径：
     * 路径本来就是从目标上下文算出来的（{@code getFilesDir()}），比路径等于
     * 自证；会比不出任何东西。真正会错的是"这个人以为自己在操作 A 包，
     * 实际装的是 B 包"，那只有包名能发现。
     *
     * <p>注意：本类的 Java 包名恒为 {@code cn.edu.cumt.taskflow}（applicationId
     * 后缀不改包名），所以这里比的是**运行时 applicationId**，devtest 构建下
     * 会得到 {@code cn.edu.cumt.taskflow.devtest} 并被拒。
     */
    private void requireProductionTarget(Context context) {
        String pkg = context.getPackageName();
        if (PRODUCTION_PACKAGE.equals(pkg)) {
            return;
        }
        throw new IllegalStateException(
            "目标包是 " + pkg + "，不是 " + PRODUCTION_PACKAGE + "：本工具只允许对正式包运行。"
                + "它依赖正式包旧队列里的 L1/L2 保留行，对隔离包跑没有意义；"
                + "而且极易被「照抄文档」的人写错目录。已中止，未写任何数据文件"
                + "（只写了本次结果文件 " + RESULT_FILE + "）。");
    }

    /** 读模式；没写、写了空、写了不认识的模式，一律失败——**不猜、不默认写入**。 */
    private String readMode(Context context) throws Exception {
        File file = new File(context.getFilesDir(), MODE_FILE);
        if (!file.isFile()) {
            throw new IllegalStateException(
                "没找到模式文件 " + MODE_FILE + "：必须显式指定模式（"
                    + MODE_UNSUPPORTED + " / " + MODE_HIGHPREC + " / " + MODE_DIAG + "），"
                    + "不会默认执行写入");
        }
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).trim();
        if (text.isEmpty()) {
            throw new IllegalStateException("模式文件是空的：必须显式指定模式，不会默认执行写入");
        }
        if (!MODE_UNSUPPORTED.equals(text)
            && !MODE_HIGHPREC.equals(text)
            && !MODE_DIAG.equals(text)) {
            throw new IllegalStateException(
                "不认识的模式 \"" + text + "\"：只接受 " + MODE_UNSUPPORTED + " / "
                    + MODE_HIGHPREC + " / " + MODE_DIAG + "；已中止，未写任何文件");
        }
        return text;
    }

    /**
     * 写入模式的额外放行：必须有确认标记文件。
     *
     * <p>诊断模式不写任何东西，不需要确认。
     */
    private void requireAck(Context context) throws Exception {
        File file = new File(context.getFilesDir(), ACK_FILE);
        if (!file.isFile()) {
            throw new IllegalStateException(
                "没有确认标记 " + ACK_FILE + "：本次运行会**改写应用数据**（旧队列与暂存副本），"
                    + "必须先写一个内容为 " + ACK_TEXT + " 的标记文件；已中止，未写任何文件");
        }
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).trim();
        if (!ACK_TEXT.equals(text)) {
            throw new IllegalStateException(
                "确认标记内容不对（应为 " + ACK_TEXT + "）：已中止，未写任何文件");
        }
    }

    private String run(Context context, String mode) throws Exception {
        // 第一道闸，也是唯一一道"跨包防护"：包名不对，连诊断模式都不跑。
        requireProductionTarget(context);
        StringBuilder report = new StringBuilder();
        File dir = new File(context.getFilesDir(), SPOOL_DIR);
        File legacy = new File(dir, LEGACY_NAME);
        File pending = new File(dir, "pending");

        report.append("package=").append(context.getPackageName()).append('\n');
        report.append("filesDir=").append(context.getFilesDir().getAbsolutePath()).append('\n');
        report.append("uid=").append(android.os.Process.myUid()).append('\n');
        report.append("aliases=").append(listAliases()).append('\n');
        report.append("canSeeAppClass=").append(canLoad("cn.edu.cumt.taskflow.NotificationSpool")).append('\n');
        report.append("canSeeKotlin=").append(canLoad("kotlin.jvm.internal.Intrinsics")).append('\n');
        if (MODE_DIAG.equals(mode)) {
            report.append("status=OK (diag，未写任何文件)\n");
            Log.i(TAG, report.toString());
            return report.toString();
        }

        // 写入前最后一道闸：没有确认标记就中止。
        requireAck(context);

        // 保留场景的后两行必须逐字是 L1 / L2：动过就不写。
        String original = new String(Files.readAllBytes(legacy.toPath()), StandardCharsets.UTF_8);
        String[] lines = original.split("\n", -1);
        if (lines.length < 2
            || !"L1".equals(lines[lines.length - 2])
            || !"L2".equals(lines[lines.length - 1])) {
            throw new IllegalStateException("保留场景已被改动（" + original.replace("\n", "\\n") + "），中止写入");
        }

        SecretKey key = loadKey();
        String legacyPlain;
        String copyPlain;
        if (MODE_HIGHPREC.equals(mode)) {
            // 大整数 + 高精度小数：两边都读得出来，但副本是**已被舍入**的旧版本。
            legacyPlain = "{\"title\":\"high-precision\",\"postTime\":9007199254740993,"
                + "\"capturedAt\":1730000000000,\"score\":0.1000000000000000001,\"messages\":[]}";
            copyPlain = "{\"title\":\"high-precision\",\"postTime\":9007199254740992,"
                + "\"capturedAt\":1730000000000,\"score\":0.1,\"messages\":[]}";
        } else {
            // 尾部多出一段内容：系统 org.json 读得出来（它只取第一个值），
            // 新的阅读器整份不认 → 读不全，不是损坏。
            legacyPlain = "{\"title\":\"unsupported-format\",\"postTime\":1730000000000,"
                + "\"capturedAt\":1730000000000,\"messages\":[]} trailing-garbage";
            // 旧版本迁移时用的是系统 JSON，会把尾部内容重新序列化掉。
            copyPlain = "{\"title\":\"unsupported-format\",\"postTime\":1730000000000,"
                + "\"capturedAt\":1730000000000,\"messages\":[]}";
        }

        String line = Base64.getEncoder()
            .encodeToString(seal(key, legacyPlain.getBytes(StandardCharsets.UTF_8)));
        String entryId = legacyEntryId(LEGACY_NAME, 0, fnv1a32(line));
        if (!pending.isDirectory() && !pending.mkdirs()) {
            throw new IllegalStateException("建不出 pending 目录");
        }
        File copyFile = new File(pending, entryId + ENTRY_SUFFIX);
        Files.write(copyFile.toPath(), Base64.getEncoder()
            .encode(seal(key, copyPlain.getBytes(StandardCharsets.UTF_8))));

        // 旧行放在第 0 行：迁移在第一行就停下，后面的 L1 / L2 不会被碰到。
        byte[] newContent = (line + "\nL1\nL2").getBytes(StandardCharsets.UTF_8);
        Files.write(legacy.toPath(), newContent);

        report.append("mode=").append(mode).append('\n');
        report.append("entryId=").append(entryId).append('\n');
        report.append("copyFile=").append(copyFile.getName()).append('\n');
        report.append("legacySha256=").append(sha256(newContent)).append('\n');
        report.append("copySha256=").append(sha256(Files.readAllBytes(copyFile.toPath()))).append('\n');
        report.append("keptTail=L1\\nL2").append('\n');

        Log.i(TAG, report.toString());
        return report.toString();
    }

    /** 这个类加载器能不能看到某个类（诊断用）。 */
    private String canLoad(String name) {
        try {
            Class.forName(name);
            return "yes";
        } catch (Throwable t) {
            return "no(" + t.getClass().getSimpleName() + ")";
        }
    }

// ---------------------------------------------------------------- 密钥

    /** 列出当前 UID 能看到的 Keystore 别名（诊断用）。 */
    private String listAliases() {
        try {
            KeyStore keyStore = KeyStore.getInstance("AndroidKeyStore");
            keyStore.load(null);
            java.util.List<String> aliases = new java.util.ArrayList<>();
            java.util.Enumeration<String> it = keyStore.aliases();
            while (it.hasMoreElements()) {
                aliases.add(it.nextElement());
            }
            java.util.Collections.sort(aliases);
            return aliases.toString();
        } catch (Exception e) {
            return "<" + e.getClass().getSimpleName() + ">";
        }
    }

    private SecretKey loadKey() throws Exception {
        KeyStore keyStore = KeyStore.getInstance("AndroidKeyStore");
        keyStore.load(null);
        KeyStore.Entry entry = keyStore.getEntry(ALIAS, null);
        if (entry == null) {
            throw new IllegalStateException("Keystore 里没有 " + ALIAS);
        }
        return ((KeyStore.SecretKeyEntry) entry).getSecretKey();
    }

    /** 与生产 {@code NotificationSpool.seal} 一致：IV ‖ 密文‖标签。 */
    private byte[] seal(SecretKey key, byte[] plain) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key);
        byte[] iv = cipher.getIV();
        byte[] cipherText = cipher.doFinal(plain);
        byte[] blob = new byte[iv.length + cipherText.length];
        System.arraycopy(iv, 0, blob, 0, iv.length);
        System.arraycopy(cipherText, 0, blob, iv.length, cipherText.length);
        return blob;
    }

    // ---------------------------------------------------------------- 工具

    /** 与 {@code SpoolRules.legacyEntryId} 一致。 */
    private String legacyEntryId(String legacyName, int index, String lineHash) {
        String identity = legacyName + "\u0001" + index + "\u0001" + lineHash;
        String position = String.format("%05d", index);
        return "mig_" + fnv1a32(identity) + "_" + position;
    }

    /** 与 {@code SpoolRules.fnv1a32} 一致：按 UTF-16 码元取值。 */
    private String fnv1a32(String text) {
        int hash = 0x811C9DC5;
        for (int i = 0; i < text.length(); i++) {
            hash ^= text.charAt(i);
            hash *= 0x01000193;
        }
        return String.format("%08x", ((long) hash) & 0xFFFFFFFFL);
    }

    private String sha256(byte[] bytes) throws Exception {
        byte[] out = MessageDigest.getInstance("SHA-256").digest(bytes);
        StringBuilder sb = new StringBuilder();
        for (byte b : out) {
            sb.append(String.format("%02x", b));
        }
        return sb.toString();
    }
}
