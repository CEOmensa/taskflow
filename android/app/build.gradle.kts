import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// 签名策略
//
// 存在 android/key.properties 时，release 包用你自己的签名（正式流程）。
//
// 不存在时，**release 构建直接失败**，而不是悄悄退回 debug 签名。
// 原因：debug 证书签出来的 release 包文件名、体积、功能都和正式包一样，
// 只有证书不同；一旦被当成正式包分发，用户装上后永远无法用正式签名覆盖升级，
// 必须卸载重装并丢失本地数据。这个代价远高于"内部测试多敲一个参数"。
//
// 内部测试包必须显式放行：
//   ORG_GRADLE_PROJECT_allowDebugSigning=true flutter build apk --release
// 推荐直接跑 tools/build_apk.sh —— 它会自动判断签名模式、
// 构建后核对证书指纹，并按签名类型命名产物。
//
// debug 构建（flutter run / assembleDebug）不受影响。
// 模板见 android/key.properties.example，流程见 docs/release_signing.md。
// key.properties / *.jks / *.keystore 都已在 .gitignore 里，不会进仓库。
// ---------------------------------------------------------------------------
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val allowDebugSigning =
    (project.findProperty("allowDebugSigning") as String?)?.toBoolean() ?: false

// 只在真正要打 Release 包时拦截；IDE 同步（taskNames 为空）和 debug 构建都放过。
val isReleaseTask = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}

if (isReleaseTask && !hasReleaseKeystore && !allowDebugSigning) {
    throw GradleException(
        """
        ┌──────────────────────────────────────────────────────────────┐
        │ release 构建已中止：找不到 android/key.properties            │
        └──────────────────────────────────────────────────────────────┘
        正式包必须用正式签名。当前会用 debug 证书签发，那个包无法被正式版本覆盖升级。

        如果你在准备正式发布：
          1. cp android/key.properties.example android/key.properties
          2. 按 docs/release_signing.md 生成并填写 keystore 信息
          3. 重新构建

        如果你只是要一个内部测试包（明确知道它不能发布）：
          运行 ./tools/build_apk.sh
          或手动：ORG_GRADLE_PROJECT_allowDebugSigning=true flutter build apk --release
        """.trimIndent()
    )
}

android {
    namespace = "cn.edu.cumt.taskflow"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "cn.edu.cumt.taskflow"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 设备验收用的仪器化测试（真机旧队列构造，见 src/androidTest/java）。
        // 用自带的 runner，不引 androidx.test：为了验收多拉一堆依赖不值得，
        // 而且这台机器不一定能联网取依赖。
        testInstrumentationRunner = "cn.edu.cumt.taskflow.LegacySeedInstrumentation"

        // ------------------------------------------------------------------
        // v2.19 本地推理：只编两个 ABI
        //
        // - arm64-v8a：真机目标；
        // - x86_64：只为模拟器验证链路。
        //
        // **必须配合 -Pdisable-abi-filtering=true**：Flutter 的 Gradle 插件默认会
        // 清空并写死 abiFilters 为 [arm64-v8a, armeabi-v7a, x86_64]，那样
        // externalNativeBuild 会连 armeabi-v7a 也编一遍（本项目不发 32 位包），
        // 白花一分多钟并往 APK 里塞一份用不上的库。
        //
        // 只想验证模拟器链路时可用 -Pllm.abis=x86_64 缩短构建时间；
        // 出正式包不要传这个参数。
        // ------------------------------------------------------------------
        val llmAbis = (project.findProperty("llm.abis") as String?)
            ?.split(",")
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?.takeIf { it.isNotEmpty() }
            ?: listOf("arm64-v8a", "x86_64")
        ndk {
            abiFilters += llmAbis
        }
        externalNativeBuild {
            cmake {
                // llama.cpp 用到 C++ 异常与 STL，与 Flutter 引擎共用同一份运行时，
                // 避免出现两个 libc++_shared 的 ODR 问题。
                arguments += listOf("-DANDROID_STL=c++_shared")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            // 与 NDK r28 配套的 CMake 版本；写在 build 文件里，构建结果就不依赖
            // 开发机 PATH 上碰巧是哪个 cmake。
            version = "3.22.1"
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storePassword = keystoreProperties.getProperty("storePassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            }
        }
    }

    buildTypes {
        release {
            // 走到这里只有两种情况：有正式 keystore，或调用方显式放行了内部测试签名。
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }

        // ------------------------------------------------------------------
        // 设备测试隔离（v3.1）
        //
        // debug 构建装成 cn.edu.cumt.taskflow.devtest，与正式包
        // cn.edu.cumt.taskflow **完全独立**：不同的包名 → 不同的
        // /data/data 目录 → 不同的 Android Keystore 条目 → 不同的数据库与密钥。
        // 卸载测试包只会删 devtest 自己的数据，碰不到正式包。
        //
        // 为什么是 .devtest 而不是 .test：
        //   Gradle 给仪器化测试 APK 用的是 <applicationId>.test，
        //   即正式包的测试包本来就叫 cn.edu.cumt.taskflow.test
        //   （见 src/androidTest 里 LegacySeedInstrumentation 的用法说明）。
        //   再用 .test 会撞名，adb 分不清要卸载哪个。
        //
        // 这个后缀**只加在 debug 上**：
        //   - release 的 applicationId、签名、升级路径一个字没动；
        //   - flutter build apk --release 的产物仍是 cn.edu.cumt.taskflow；
        //   - 正式用户不会看到 devtest 包，也不会被它覆盖。
        //
        // 代价（要说清楚）：flutter run 的 debug 包也变成 devtest 了。
        // 这是刻意的——开发调试本来就不该往正式包的库里写东西。
        // ------------------------------------------------------------------
        getByName("debug") {
            applicationIdSuffix = (project.findProperty("taskflow.testSuffix") as String?) ?: ".devtest"
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// P4b：选图复制的上限/异常清理在 JVM 上就能测（PickCopy.kt 不依赖 Android 类）。
// 用缓存里已有的 4.12，避免为了测试去联网拉新依赖。
//
// V2.18.8：暂存副本的内容核验（SpoolContent.kt）只依赖 org.json。Android 侧
// 用系统自带的实现，JVM 单测没有 android.jar 的实体，所以补一个同 API 的
// 实现进来——这样测试跑的是**生产那一段比较逻辑**，而不是另写一份替身。
dependencies {
    testImplementation("junit:junit:4.12")
    testImplementation("org.json:json:20240303")
}

flutter {
    source = "../.."
}
