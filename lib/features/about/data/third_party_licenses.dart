/// 第三方组件与许可声明（数据层，纯常量，没有 UI）。
///
/// ## 为什么要单独放一份
///
/// llama.cpp 是 **MIT**：许可证要求「本许可声明与版权声明须包含在软件的
/// 所有副本或实质部分中」。我们把它静态链进 `libtaskflow_llm.so` 并打进
/// APK，所以 APK 里必须有这段文字——光在仓库里放一个 LICENSE 文件不算
/// 分发时履行义务。
///
/// 因此这里保存一份逐字复制的 MIT 文本，由
/// `OpenSourceLicensesPage` 在应用内展示；仓库根目录同时保留
/// `THIRD_PARTY_NOTICES.md` 供审阅。
///
/// ## 版本口径
///
/// 版本号与提交号必须和 `third_party/README.md`、`android/app/src/main/cpp/
/// CMakeLists.txt` 里写的**一致**。改版本时三处一起改，不要只改一处。
library;

/// llama.cpp 的 release tag。
const String kLlamaCppTag = 'b12939';

/// llama.cpp 的完整提交号（tag 指向的提交）。
const String kLlamaCppCommit = '0df40737cdbfc607aab2f21a5b75eec6d36be656';

/// 静态链入产物的原生库名。
const String kLlamaCppArtifact = 'libtaskflow_llm.so';

/// MIT 原文。**逐字复制**，不要顺手改标点或换行。
const String kLlamaCppLicenseText = '''
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
''';

/// 一条依赖声明。
class DependencyNotice {
  const DependencyNotice({
    required this.name,
    required this.version,
    required this.license,
    required this.usage,
    this.bundled = true,
  });

  final String name;
  final String version;
  final String license;
  final String usage;

  /// 是否随 APK 一起分发。模型权重是用户自己导入的，不算。
  final bool bundled;
}

/// 应用直接使用、且**随 APK 分发**的第三方组件。
///
/// 只列直接影响分发的：Dart 运行时包、原生库。Flutter 框架自身的许可见
/// 应用内「Flutter 与 Android 依赖许可」页（由 Flutter 从 NOTICES 生成，
/// 那里有几百条，不在这里手工抄）。
const List<DependencyNotice> kDependencyNotices = <DependencyNotice>[
  DependencyNotice(
    name: 'flutter_markdown / markdown',
    version: '0.7.7+1 / 7.3.0',
    license: 'BSD-3-Clause',
    usage: '助手回复的 Markdown 排版',
  ),
  DependencyNotice(
      name: 'flutter_math_fork',
      version: '0.7.4',
    license: 'Apache-2.0',
    usage: '助手回复的数学公式排版',
  ),
  DependencyNotice(
    name: 'llama.cpp',
    version: '$kLlamaCppTag（$kLlamaCppCommit）',
    license: 'MIT',
    usage: '本地 GGUF 推理引擎，静态链入 $kLlamaCppArtifact',
  ),
  DependencyNotice(
    name: 'path_provider',
    version: '2.1.6（含 path_provider_android 2.3.1）',
    license: 'BSD-3-Clause（Copyright 2013 The Flutter Authors）',
    usage: '取应用私有目录，放模型文件与附件密文',
  ),
  DependencyNotice(
    name: 'sqflite_sqlcipher',
    version: '3.4.1',
    license: 'MIT（Copyright (c) 2017, Alexandre Roux Tekartik）',
    usage: '加密数据库驱动',
  ),
  DependencyNotice(
    name: 'SQLCipher / SQLite',
    version: '随 sqflite_sqlcipher 打入',
    license: 'SQLite 为 Public Domain；SQLCipher 为 BSD-style',
    usage: '数据库加密与存储引擎',
  ),
  DependencyNotice(
    name: 'Flutter / Dart',
    version: '随 SDK 版本',
    license: 'BSD-3-Clause',
    usage: '应用框架与运行时',
  ),
  DependencyNotice(
    name: 'AndroidX / Kotlin 标准库',
    version: '随构建配置',
    license: 'Apache-2.0',
    usage: 'Android 原生侧（通知监听、文件选择、JNI 桥）',
  ),
];

/// 本地模型权重的说明。
///
/// **故意不做成 `DependencyNotice`**：它不随应用分发，许可也不由我们提供，
/// 混在依赖清单里会让人以为「装了应用就带了模型」。
const String kModelWeightsNote = '''
模型权重不随应用分发。

应用里没有任何 .gguf 文件；模型是用户自己从设备上选择并复制到应用私有目录的。
因此模型的许可、来源与合规责任不由本应用承担，也不受上面这些代码许可约束。

当前设备上用于验证的权重是 qwen35-0.8b.gguf（532,517,120 字节）。
该文件的具体来源与转制者未核对，所以本应用不声明它的许可；
上游 Qwen 系列通常声明 Apache-2.0，但这不能替代对实际 GGUF 文件的核对。''';
