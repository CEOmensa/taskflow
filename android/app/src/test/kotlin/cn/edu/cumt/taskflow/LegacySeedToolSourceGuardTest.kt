package cn.edu.cumt.taskflow

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * 源码级防回归：仪器化构造工具**不许重新出现写死正式包路径**。
 *
 * ## 为什么是"读源码"的测试
 *
 * `LegacySeedInstrumentation` 是 androidTest 源码，跑不到 JVM 单测里；
 * 而真正的误用（把 `/data/data/<包名>` 抄成别的包）发生在**命令行和文档**，
 * 不在被测试的代码里。所以这里钉住的是三件可以用文本核对的事：
 *
 * 1. 工具代码里不出现正式包的绝对路径字面量——路径一律从
 *    `getTargetContext().getFilesDir()` 派生；
 * 2. 写任何文件之前必须过 `requireProductionTarget(...)`，且白名单常量
 *    确实指向正式包；
 * 3. README 里明确禁止对 `.devtest` 使用，且 `am instrument` 的类名是固定
 *    Java 包名，不能拼成 `$PKG.LegacySeedInstrumentation`。
 *
 * **这不是行为测试。** 它证明不了"设备上真的会拒绝 devtest"——那需要在
 * 设备上跑一次构造工具，而本轮恰恰不允许在 devtest 上跑它。行为那一条
 * 如实记成"未验证"。
 */
class LegacySeedToolSourceGuardTest {

    private val moduleDir: File = File("src/androidTest").takeIf { it.isDirectory }
        ?: File("android/app/src/androidTest")

    private val toolSource: File
        get() = File(moduleDir, "java/cn/edu/cumt/taskflow/LegacySeedInstrumentation.java")

    private val readme: File
        get() = File(moduleDir, "README.md")

    @Test
    fun `源码目录存在（路径找错了就不要假装通过）`() {
        assertTrue("找不到 ${toolSource.path}", toolSource.isFile)
        assertTrue("找不到 ${readme.path}", readme.isFile)
    }

    @Test
    fun `工具代码里没有写死正式包的绝对路径`() {
        val offenders = toolSource.readLines()
            .withIndex()
            .filter { (_, line) -> line.contains("/data/data/cn.edu.cumt.taskflow") }
            .map { (index, line) -> "${index + 1}: ${line.trim()}" }

        assertTrue(
            "LegacySeedInstrumentation.java 里出现了正式包绝对路径，" +
                "路径必须从 getFilesDir() 派生：\n${offenders.joinToString("\n")}",
            offenders.isEmpty(),
        )
    }

    @Test
    fun `写文件之前必须核对目标包`() {
        val source = toolSource.readText()

        assertTrue(
            "缺少白名单常量 PRODUCTION_PACKAGE",
            source.contains("public static final String PRODUCTION_PACKAGE = \"cn.edu.cumt.taskflow\""),
        )

        val guardAt = source.indexOf("requireProductionTarget(context);")
        assertTrue("run() 里没有调用 requireProductionTarget", guardAt > 0)

        // 守卫必须在**第一处数据写入**之前：旧队列、暂存副本。
        //
        // 注意不能拿"第一个 Files.write"当判据：`writeResultFile` 在
        // `onStart` 的 finally 里写本次结果文件，成功失败都写——那是工具自己的
        // 报告，不是应用数据，而且失败时正需要它来说明原因。
        val dataWrites = listOf(
            "Files.write(legacy.toPath()",
            "Files.write(copyFile.toPath()",
        )
        for (marker in dataWrites) {
            val at = source.indexOf(marker)
            assertTrue("没找到数据写入点 $marker，测试前提不成立", at > 0)
            assertTrue(
                "requireProductionTarget 必须在 $marker 之前调用（guard=$guardAt, write=$at）",
                guardAt < at,
            )
        }
    }

    @Test
    fun `README 明确禁止对隔离包使用`() {
        val text = readme.readText()

        assertTrue(
            "README 必须写明禁止对 .devtest 使用",
            text.contains("禁止对隔离包") && text.contains(".devtest"),
        )
        assertTrue(
            "README 的 RUNNER 必须用固定 Java 包名，不能拼成 \$PKG.LegacySeedInstrumentation",
            text.contains("\$PKG.test/cn.edu.cumt.taskflow.LegacySeedInstrumentation"),
        )
    }

    @Test
    fun `README 里没有写死正式包的绝对路径（应使用 $PKG 变量）`() {
        assertFalse(
            "README 里出现了正式包绝对路径，照抄就会写错包；请改用 \$PKG 变量",
            readme.readText().contains("/data/data/cn.edu.cumt.taskflow"),
        )
    }
}
