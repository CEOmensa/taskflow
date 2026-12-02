import cn.edu.cumt.taskflow.SpoolContent;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;

/**
 * 设备侧数字比较探针（一次性，跑完不留文件）。
 *
 * ## 为什么必须放在设备上跑
 *
 * `SpoolContent.same` 只依赖 `org.json`：Android 侧由系统提供，JVM 单元测试
 * 由 `org.json:json` 提供。两者解析数字的行为不同——JVM 实现保留
 * `BigDecimal` / `BigInteger`，Android 实现在解析阶段就把某些字面量转成
 * `Double`。所以"JVM 全绿"证明不了设备上的判定。
 *
 * 探针直接调用**生产用的那个类**（`build/.../kotlin-classes/debug` 里编出来的
 * `SpoolContent`），不是另写一份等价实现。
 *
 * ## 它验证三件事
 *
 * 1. 系统 `org.json` 把每个字面量解析成什么类型、什么值（精度在哪一步丢）；
 * 2. 解析 → 塞 `entryId` → 序列化 之后，字面量还剩什么（为什么只改比较函数
 *    不够：重写一次，原文就没了）；
 * 3. `SpoolContent.same` 在**原文**上的判定，逐条给 PASS / FAIL。
 *
 * ## 边界
 *
 * 不解密、不读写应用的任何目录、不启动应用。只用到 `/data/local/tmp` 下的
 * 一个 dex，跑完删除。所以它不能证明 AES-GCM、Keystore、迁移编排的行为，
 * 只能证明"这一段比较逻辑在真实系统 JSON 上怎么判"。
 */
public final class NumericProbe {

    private static int checks = 0;
    private static int failures = 0;

    public static void main(String[] args) {
        System.out.println("== 0. 环境 ==");
        System.out.println("sdk=" + android.os.Build.VERSION.SDK_INT
                + " release=" + android.os.Build.VERSION.RELEASE
                + " abi=" + android.os.Build.SUPPORTED_ABIS[0]);

        System.out.println();
        System.out.println("== 1. 系统 org.json 解析成什么（精度在哪一步丢）==");
        parseType("1759400000123");
        parseType("9007199254740993");
        parseType("92233720368547758070");
        parseType("0.1000000000000000001");
        parseType("100.0");
        parseType("1e3");

        System.out.println();
        System.out.println("== 2. 解析 → 塞 entryId → 序列化：原文还剩什么 ==");
        System.out.println("（改动前的生产路径就是这样重写一遍再比的，重写之后数字已经回不去）");
        rewrite("0.1000000000000000001");
        rewrite("92233720368547758070");
        rewrite("1759400000123");

        System.out.println();
        System.out.println("== 3. SpoolContent.same 在原文上的判定 ==");
        // 正常整数时间戳：必须照常判相同，修复不能把正常迁移也挡住。
        check("timestamp_same", one("1759400000123"), one("1759400000123"), true);
        check("timestamp_adjacent", one("1759400000123"), one("1759400000124"), false);
        // 相邻大整数：double 只有 53 位有效位，这里必须是不同。
        check("large_int_2p53", one("9007199254740993"), one("9007199254740992"), false);
        check("large_int_19_digits", one("9223372036854775807"), one("9223372036854775806"), false);
        check("large_int_20_digits", one("92233720368547758070"), one("92233720368547758071"), false);
        // 高精度小数：系统解析后都会变成 Double 0.1，必须仍然判不同。
        check("high_precision_decimal", one("0.1000000000000000001"), one("0.1"), false);
        check("decimal_same", one("0.1"), one("0.1"), true);
        check("different_decimal", one("1.2"), one("1.3"), false);
        // 整数与高精度小数混合：100.0000000000000000001 舍入后是 100.0，
        // 不能因为"解析后都是 100"就跟整数 100 认成同一个数。
        check("int_vs_high_precision", one("100"), one("100.0000000000000000001"), false);
        // 既定语义：100 与 100.0 算相同（JSON 没有整型与浮点的区别）。
        check("int_vs_float", one("100"), one("100.0"), true);
        // 嵌套结构里的数字同样要精确。
        check(
                "nested_same",
                "{\"messages\":[{\"text\":\"一\",\"ts\":1759400000123}]}",
                "{\"messages\":[{\"text\":\"一\",\"ts\":1759400000123}]}",
                true);
        check(
                "nested_last_digit",
                "{\"messages\":[{\"text\":\"一\",\"ts\":9007199254740993}]}",
                "{\"messages\":[{\"text\":\"一\",\"ts\":9007199254740992}]}",
                false);

        System.out.println();
        System.out.println("== 4. 重写发生在比较之前：两种生产路径的对照 ==");
        System.out.println("（这一节说明为什么不能只改比较函数：重写一次，原文就已经没了）");
        String left = one("0.1000000000000000001");
        String right = one("0.1");
        System.out.println("改动前：same(rewrite(left), rewrite(right)) = "
                + SpoolContent.INSTANCE.same(bytes(rewriteText(left)), bytes(rewriteText(right))));
        System.out.println("现在：  same(withEntryId(left), withEntryId(right)) = "
                + SpoolContent.INSTANCE.same(
                        bytes(SpoolContent.INSTANCE.withEntryId(left, "mig_probe_00000")),
                        bytes(SpoolContent.INSTANCE.withEntryId(right, "mig_probe_00000"))));
        System.out.println("（前者 true 是缺陷本身：改成只做文本级插入后才拿到 false）");

        System.out.println();
        System.out.println("== 5. 写法边界：系统 org.json 与 SpoolContent.prepare 的接受范围 ==");
        System.out.println("（旧版本用系统 JSON 读，新阅读器更严：两边不一致的那些行"
                + "不能被当成密文损坏）");
        shape("正常", "{\"a\":1}");
        shape("前导空格", "  \n\t{\"a\":1}");
        shape("尾部换行", "{\"a\":1}\n");
        shape("尾部还有内容", "{\"a\":1} 尾巴");
        shape("未加引号的键", "{a:1}");
        shape("单引号", "{'a':1}");
        shape("尾逗号", "{\"a\":1,}");
        shape("BOM", "\uFEFF{\"a\":1}");
        shape("70 层嵌套", deep(70));
        shape("数组根节点", "[1,2]");
        shape("不是 JSON", "not json");

        System.out.println();
        System.out.println("checks=" + checks + " failures=" + failures);
        System.exit(failures == 0 ? 0 : 1);
    }

    /**
     * 一种写法在两边各是什么结果。
     *
     * `org.json` 列 = 旧版本真正的读法；`prepare` 列 = 现在的判定
     * （Ok / Corrupt / Unsupported）。**Corrupt 才是"确定坏"**，
     * Unsupported 是"系统能读、我们读不全"，必须保留、不隔离。
     */
    private static void shape(String label, String text) {
        boolean readable;
        try {
            new JSONObject(text);
            readable = true;
        } catch (Exception error) {
            readable = false;
        }
        String prepared;
        try {
            Object verdict = SpoolContent.INSTANCE.prepare(text, "mig_probe_00000");
            prepared = verdict.getClass().getSimpleName();
        } catch (Exception error) {
            prepared = "EX:" + error.getClass().getSimpleName();
        }
        checks++;
        // 系统读不出来时，prepare 必须是 Corrupt；系统读得出来时，必须是
        // Ok 或 Unsupported（不能报成 Corrupt）。
        boolean ok = readable ? !"Corrupt".equals(prepared) : "Corrupt".equals(prepared);
        if (!ok) {
            failures++;
        }
        System.out.println(String.format("%s %-16s org.json=%-5s prepare=%s",
                ok ? "PASS" : "FAIL", label, readable, prepared));
    }

    /** 造一个层层嵌套的对象，用来看深度上限的边界。 */
    private static String deep(int levels) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < levels; i++) {
            sb.append("{\"a\":");
        }
        sb.append("1");
        for (int i = 0; i < levels; i++) {
            sb.append('}');
        }
        return sb.toString();
    }

    private static void parseType(String literal) {
        String json = one(literal);
        try {
            Object value = new JSONObject(json).get("value");
            System.out.println(String.format("%-26s -> %-24s %s",
                    literal, String.valueOf(value), value.getClass().getSimpleName()));
        } catch (Exception error) {
            System.out.println(String.format("%-26s -> %s", literal, error.getClass().getSimpleName()));
        }
    }

    private static void rewrite(String literal) {
        String before = one(literal);
        System.out.println(String.format("%-26s -> %s", literal, rewriteText(before)));
    }

    /** 与改动前 `decode()` / `verifyCopy()` 做的事一样：解析、塞 ID、序列化。 */
    private static String rewriteText(String json) {
        try {
            JSONObject object = new JSONObject(json);
            object.put("entryId", "mig_probe_00000");
            return object.toString();
        } catch (Exception error) {
            return "<" + error.getClass().getSimpleName() + ">";
        }
    }

    private static void check(String label, String left, String right, boolean expected) {
        boolean actual = SpoolContent.INSTANCE.same(bytes(left), bytes(right));
        checks++;
        boolean ok = actual == expected;
        if (!ok) {
            failures++;
        }
        System.out.println(String.format("%s %-26s same=%-5s 期望=%s",
                ok ? "PASS" : "FAIL", label, actual, expected));
    }

    private static String one(String literal) {
        return "{\"value\":" + literal + "}";
    }

    private static byte[] bytes(String text) {
        return text.getBytes(StandardCharsets.UTF_8);
    }
}
