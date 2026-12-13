# third_party —— 第三方原生依赖

本目录存放**不随仓库提交**的第三方原生源码。目前只有一个：`llama.cpp`。

## llama.cpp

| 项 | 值 |
|---|---|
| 上游 | https://github.com/ggml-org/llama.cpp |
| 固定版本 | tag `b12939` |
| 提交 | `0df40737cdbfc607aab2f21a5b75eec6d36be656` |
| 发布日期 | 2026-12-03 |
| 许可证 | MIT（见 `LICENSE`，随源码分发；`Copyright (c) 2023-2026 The ggml authors`） |
| 源码包 | `llama-b12939-src.tar.gz`，40,212,702 字节 |
| SHA-256 | `600d7b658eb97a6a32ee0130233ee27df29aa15b146d5d14b598f36e0df455af`（2026-12-03 用 `sha256sum` 复核通过） |
| 解压后 | 约 203 MB（`du -sh` 实测） |
| 为什么必须用这个版本 | 模型 `Qwen3.5` 的架构名是 `qwen35`（Gated DeltaNet + Attention 混合），旧版 llama.cpp 不认识该架构，加载会直接失败。`b12939` 已合入 `qwen35` 支持。 |
| 产物 | 单个 `libtaskflow_llm.so`（llama.cpp 静态链入），x86_64 strip 后 4.66 MB；只导出 7 个 JNI 符号 |

**版本三重校验（2026-12-05 复核，三层都要对得上）**

1. tag → commit：GitHub API `repos/ggml-org/llama.cpp/git/refs/tags/b12939` 的
   `object.sha` = `0df40737cdbfc607aab2f21a5b75eec6d36be656`，与上表逐字一致；
2. 源码包：40,212,702 字节，SHA-256 `600d7b65…455af`（12-03、12-05 两次复核相同），
   包内 5,399 个条目 = **4,883 文件 + 516 目录**（`tar -tzf | wc -l` 与 `grep -c '/$'`）；
3. 解压树指纹：4,883 个文件 / 201,160,961 字节；关键文件哈希如下，用来区分
   "b12939" 与相邻版本：

| 文件 | SHA-256 |
|---|---|
| `LICENSE` | `94f29bbed6a22c35b992c5c6ebf0e7c92f13b836b90f36f461c9cf2f0f1d010d` |
| `CMakeLists.txt` | `1e6e5befa3d91f0109b323c4d744539d1e1502867d6a112af79736c4f82817dc` |
| `ggml/CMakeLists.txt` | `244df4de9729ee24f06a4d24ae6f82a5f259eedae9a156970cf7e75d83f09c87` |
| `src/llama-model.cpp` | `ce1c0d2e26052582f0a2ef0a2cdbe7f9e5a5397b46ff3ace5ae2da681ab56547` |
| `ggml/src/ggml.c` | `879eb61db41d54b64c6d7a79f2cab792c4f49222e59e1656f67e7b8dd2dadee1` |

把源码包重新解压到别的目录，与 `third_party/llama.cpp` 做 `diff -rq` 应当**无输出**
（本机实测退出码 0、0 行）。`LICENSE` 还必须与仓库根 `third_party/LICENSE-llama.cpp`
逐字相同——`test/open_source_licenses_test.dart` 会查。

**注意版本号与提交号的对应关系**：源码包内没有 `.git`，`CMake` 会打印
`ggml commit: <外层仓库的 HEAD>`（实测打成了 TaskFlow 的 `fe1c269`），
那是取错了仓库，**不代表** llama.cpp 的版本。判断版本以本表的 tag/提交号与
源码包 SHA-256 为准，不要相信构建日志里那一行。

### 准备方式（二选一）

**A. 子模块（首选）**

```bash
git submodule add https://github.com/ggml-org/llama.cpp third_party/llama.cpp
git -C third_party/llama.cpp checkout 0df40737cdbfc607aab2f21a5b75eec6d36be656
```

**B. 源码包（本机实际采用）**

本机 `git clone` 被阻断（`Empty reply from server`），`archive/refs/tags/*.tar.gz`
直连返回 502，只能用镜像：

```bash
curl.exe -L -o llama-b12939-src.tar.gz \
  "https://ghproxy.net/https://github.com/ggml-org/llama.cpp/archive/refs/tags/b12939.tar.gz"
# 校验（三条都要对得上）
# 大小    = 40,212,702 字节（`ls -l` 的第二个数字；约 38.35 MiB，别把 MiB 当 MB 比）
# SHA-256 = 600d7b658eb97a6a32ee0130233ee27df29aa15b146d5d14b598f36e0df455af
# 条目数  = 5399（`tar -tzf llama-b12939-src.tar.gz | wc -l`），退出码 0
sha256sum llama-b12939-src.tar.gz
tar -xzf llama-b12939-src.tar.gz
# 解压出的 llama.cpp-b12939/ 放到 third_party/llama.cpp/（解压后 203 MB）
```

注意：镜像**不支持 HTTP Range**，`curl -C -` 会以 exit 33 失败并在原地打转，
必须一次性下完。判断完整性用 `tar -tzf`（本机实测应输出 5399 个条目、退出码 0），
不要凭"文件大小看起来差不多"下结论——曾经把 11.5 MB 的截断包当成完整包。

### 构建（由 Gradle 驱动，不需要手动编）

v2.19 起不再手工 `cmake -B build-arm64`：JNI 桥 `android/app/src/main/cpp/llama_jni.cpp`
与 llama.cpp 一起由 `android/app/src/main/cpp/CMakeLists.txt` 构建，
`android/app/build.gradle.kts` 的 `externalNativeBuild` 负责调用。

```bash
flutter build apk --release \
  --target-platform android-arm64,android-x64 \
  -Pdisable-abi-filtering=true          # 让下面的 abiFilters 生效，别编 32 位
```

- `-Pdisable-abi-filtering=true` 是必须的：Flutter 的 Gradle 插件默认会把
  `abiFilters` 清空重写成 `[arm64-v8a, armeabi-v7a, x86_64]`，那会连
  `armeabi-v7a` 也编一遍（本项目不发 32 位包）。
- 只想验证模拟器时可以加 `-Pllm.abis=x86_64`，把构建时间砍掉一半。
- 工具链版本：NDK **28.2.13676358**（与 `flutter.ndkVersion` 一致）、
  CMake **3.22.1**（写在 `build.gradle.kts` 里，不吃 PATH 上的版本）、Ninja
  用 SDK 自带的那份、`ANDROID_PLATFORM=android-24`。
- llama.cpp 以**静态库**链进 `libtaskflow_llm.so`，不再产出
  `libllama.so` / `libggml*.so` 四个库：少四处 `System.loadLibrary` 顺序依赖，
  APK 里符号表也只有一份。

单独验证编译（不经过 Gradle，排查 C++ 错误时更快）：

```powershell
$cmake = "C:\Users\<你的用户名>\dev\toolchain\android-sdk\cmake\3.22.1\bin\cmake.exe"
$ndk   = "C:\Users\<你的用户名>\dev\toolchain\android-sdk\ndk\28.2.13676358"
& $cmake -B build-jni-x86 -S android\app\src\main\cpp -G Ninja `
  "-DCMAKE_MAKE_PROGRAM=C:\Users\<你的用户名>\dev\toolchain\android-sdk\cmake\3.22.1\bin\ninja.exe" `
  "-DCMAKE_TOOLCHAIN_FILE=$ndk\build\cmake\android.toolchain.cmake" `
  -DANDROID_ABI=x86_64 -DANDROID_PLATFORM=android-24 `
  -DCMAKE_BUILD_TYPE=Release -DANDROID_STL=c++_shared
& $cmake --build build-jni-x86 --target taskflow_llm -j 8
```

**必须 strip**（AGP 对 release 会自动做，手工验证时要自己来）：

```powershell
& "$ndk\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-strip.exe" --strip-unneeded libtaskflow_llm.so
```

实测：未 strip 53 MB → strip 后 4.66 MB，导出符号从成千上万个降到 7 个
（正好是 7 个 JNI 入口，`-fvisibility=hidden` + `-Wl,--exclude-libs,ALL` 生效）。

### 混淆与 JNI 名字

Flutter 对 release 构建默认 `isMinifyEnabled = true`（见 `FlutterPlugin.kt`），
R8 会**改名方法**。JNI 用 `GetMethodID(cls, "onToken", "([B)V")` 按名字找方法，
改名之后查找失败，表现为"token 计数正常但文本永远为空"。
`android/app/proguard-rules.pro` 里的 keep 规则就是为此而写，Flutter 会自动把它
加进 `proguardFiles`，不需要在 build 文件里再引用。

### 已知的编译期取舍

- `GGML_OPENMP=OFF`：Android NDK 的 OpenMP 支持不稳，且线程由上层控制；
- `HAVE_FP16_VECTOR_ARITHMETIC` 检测失败（默认 `-march=armv8-a` 不含 fp16 向量运算），
  意味着 fp16 SIMD 路径没启用。要启用需 `-DGGML_CPU_ARM_ARCH=armv8.2-a+fp16+dotprod`，
  但会排除较老的 arm64 设备。**第一版按兼容性优先，不用该开关**。
- 源码包没有 `.git`，CMake 会警告 `Git repository not found`，只影响版本串，不影响产物。

## 从零复现一次构建

工具链（本机实测值，写在这里是为了别人能对上号）：

| 项 | 值 |
|---|---|
| Flutter | 3.47.9 stable（framework `c197ca5199`，Dart 3.13.7） |
| JDK | Temurin 17.0.21 |
| Android SDK | build-tools 36.0.0、platforms android-36 |
| NDK | 28.2.13676358（`flutter.ndkVersion` 指定的同一版） |
| CMake | 3.22.1（SDK 里那份，不吃 PATH） |

步骤：

```bash
# 1. 依赖就位（只需一次，之后全程不需要网络）
flutter pub get
#    按上文「准备方式」把 llama.cpp 源码放到 third_party/llama.cpp/
#    校验 third_party/llama.cpp/LICENSE 的 SHA-256 与 third_party/LICENSE-llama.cpp 一致

# 2. 构建
export ANDROID_HOME=<android-sdk>
export JAVA_HOME=<jdk17>
flutter build apk --release \
  --target-platform android-arm64,android-x64 \
  -Pdisable-abi-filtering=true \
  --android-project-arg allowDebugSigning=true   # 仅内部测试包；正式包不加这个
```

**关于「可复现」这个词，要说清楚能复现到什么程度**：

- **能复现**：同一份源码 + 同一套工具链 + 同一条命令，产出的
  `libtaskflow_llm.so` 在两 ABI 上功能一致，导出符号都是 7 个，
  `aapt2 dump badging` 的包名/权限/ABI 列表一致；
- **不能复现**：APK 的**字节级**哈希。ZIP 条目带时间戳，APK 还要签名，
  这两处都会让同一份源码产出不同的 SHA-256。所以交付记录里给的哈希
  只能用来**核对你手上这一个文件**，不能当作"从源码重建应得此哈希"的断言。
- 想核对"是不是同一份代码编的"，看 `META-INF` 之外的 Dart 快照与 so 符号，
  或者直接对比 `dist/` 里那一个文件和本文档记录的哈希。


## 许可证义务

llama.cpp 是 MIT，要求「版权声明与许可声明须包含在软件的所有副本或实质部分中」。
我们把它的代码静态链进了 `libtaskflow_llm.so` 并打进 APK，所以**必须在应用内可见**。

已落实的三处（缺一不可）：

| 位置 | 内容 | 是否进 Git |
|---|---|---|
| `third_party/LICENSE-llama.cpp` | MIT 原文逐字副本（1,078 字节），从源码包 `LICENSE` 复制 | 是（源码目录本身不进 Git，但这一个文件进） |
| `lib/features/about/data/third_party_licenses.dart` | 应用内展示用的同一份文本 + 版本/提交常量 | 是 |
| 应用内「我的 → 设置 → 关于 → 开源许可」 | 用户可见的许可页（`OpenSourceLicensesPage`） | 是 |

`test/open_source_licenses_test.dart` 会逐字比对 Dart 常量与
`third_party/LICENSE-llama.cpp`，改一处漏一处会直接红。

其他随包依赖的声明要求（逐个核对过）：

| 组件 | 许可 | 义务 |
|---|---|---|
| path_provider（含 `_android`） | BSD-3-Clause | 保留版权与免责声明 → 已在开源许可页列出 |
| sqflite_sqlcipher | MIT | 同上 |
| SQLite / SQLCipher | Public Domain / BSD-style | 同上 |
| Flutter / Dart | BSD-3-Clause | 构建产物自带 NOTICES，应用内「完整清单」入口可查 |
| AndroidX / Kotlin stdlib | Apache-2.0 | 同上（NOTICES 内含） |

**模型权重不属于以上任何一条**：`.gguf` 不随应用分发，也不进 Git，是用户自己导入的。
现有验证权重 `Qwen3.5-0.8B-Q4_K_M.gguf`（532,517,120 字节，设备上可能叫
`qwen35-0.8b.gguf`）的来源、SHA-256 与 Apache-2.0 许可已核对，证据与分发状态
见 `THIRD_PARTY_NOTICES.md` 的「模型权重」一节。

