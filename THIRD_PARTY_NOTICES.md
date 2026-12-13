# TaskFlow 第三方组件声明

本文件面向**分发**：TaskFlow 的 APK 里包含下面这些第三方组件的编译产物，
各自的版权与许可声明在此保留。应用内同一份内容见「我的 → 设置 → 关于 → 开源许可」。

许可全文不在这里重复，按路径指过去，避免两处文本不一致。

---

## 1. llama.cpp（本地推理引擎）

- 版本：tag `b12939`，提交 `0df40737cdbfc607aab2f21a5b75eec6d36be656`
- 许可：MIT，`Copyright (c) 2023-2026 The ggml authors`
- 许可全文：`third_party/LICENSE-llama.cpp`（1,078 字节，与源码包 `LICENSE` 逐字一致）
- 使用方式：以**源码静态链接**进 `libtaskflow_llm.so`（arm64-v8a 与 x86_64 各一份），
  两个 ABI 各只导出 7 个 JNI 符号
- 获取与校验：见 `third_party/README.md`（源码包 SHA-256 `600d7b65…55af`，40,212,702 字节）
- 应用内展示：`lib/features/about/data/third_party_licenses.dart` → `kLlamaCppLicenseText`

## 2. path_provider / path_provider_android

- 版本：2.1.6 / 2.3.1
- 许可：BSD-3-Clause，`Copyright 2013 The Flutter Authors`
- 用途：获取应用私有目录（模型文件、附件密文）

## 3. sqflite_sqlcipher

- 版本：3.4.1
- 许可：MIT，`Copyright (c) 2017, Alexandre Roux Tekartik`
- 用途：加密数据库驱动

## 4. SQLite / SQLCipher

- 许可：SQLite 为 Public Domain；SQLCipher 为 BSD-style
- 用途：数据库存储与页级加密（随 sqflite_sqlcipher 打入）

## 5. Flutter / Dart

- 许可：BSD-3-Clause
- 用途：应用框架与运行时
- 完整清单：构建产物内的 `NOTICES` 由 Flutter 自动收集，应用内
  「开源许可 → Flutter 与 Android 依赖的完整清单」可查

## 6. AndroidX / Kotlin 标准库

- 许可：Apache-2.0
- 用途：Android 原生侧（通知监听、文件选择、JNI 桥）

---

## 不在本文件分发范围内的东西：模型权重

### 分发状态：不分发

`.gguf` 模型文件**不随 APK 分发，也不进 Git 仓库**。应用里没有任何模型权重，
模型由用户自己从设备上选择、复制到应用私有目录（`files/ai_local/`）。

已核对的事实：当前候选 APK 内没有 `.gguf` 条目；`git ls-files` 中没有 `.gguf`；
应用也没有"首次启动自动下载模型"的逻辑。因此：

- 本文件上面那些**代码**许可（尤其 llama.cpp 的 MIT）**不能**外推到模型权重上；
- 反过来，下面模型权重的 Apache-2.0 也不改变上述代码组件的许可义务；
- 应用本身不分发权重，但**这不等于权重没有许可**——它的许可如下，只是义务
  由拿到文件的人承担，不由本应用承担。

### 用于验证的那一份权重（来源已核实）

| 项 | 值 |
|---|---|
| 上游仓库 | `unsloth/Qwen3.5-0.8B-GGUF`（Hugging Face），基础模型 `Qwen/Qwen3.5-0.8B` |
| 仓库修订 | `6ab461498e2023f6e3c1baea90a8f0fe38ab64d0`（`lastModified` 2026-03-02T14:08:04Z） |
| 文件 | `Qwen3.5-0.8B-Q4_K_M.gguf` |
| 大小 | 532,517,120 字节（上游 tree 条目的 `size` 与本地 `ls -l` 一致） |
| SHA-256 | `bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517`（上游 LFS `oid` 与本地 `sha256sum` **逐字一致**） |
| 转制者 | GGUF 元数据 `general.quantized_by = Unsloth`、`general.repo_url = https://huggingface.co/unsloth` |
| 基底 | `general.base_model.0.name = Qwen3.5 0.8B`、`general.base_model.0.organization = Qwen` |
| 架构 | `general.architecture = qwen35`（需 llama.cpp `b12939` 及以上，见第 1 节） |
| 许可声明 | **Apache-2.0** |

许可的证据有三处，互相一致：

1. 上游模型卡 JSON 的 `cardData.license = "apache-2.0"`，`cardData.license_link`
   指向 `https://huggingface.co/Qwen/Qwen3.5-0.8B/blob/main/LICENSE`；
2. 上游仓库 `tags` 中含 `license:apache-2.0`；
3. GGUF 文件自身元数据 `general.license = apache-2.0`，`general.license.link`
   与上面同一个 URL。

这是**对实际文件的核对结果**，不是"Qwen 系列通常 Apache-2.0"的推测。同时要说清界限：
本仓库只核对"文件与声明"，没有做法律审查，也不对权重本身的合规性作担保。

设备上的文件名可能被改成 `qwen35-0.8b.gguf`（历史文档与该写法混用）。**文件名不是判据**，
大小 532,517,120 字节 + SHA-256 才是；两者都对得上就是同一份文件。

### 如果将来改成随包分发

当前**没有**做，也不在本次交付范围内。若要做，至少需要：随包附 Apache-2.0 全文、
保留 `Qwen` / `Unsloth` 的版权与归属声明、标注做过量化（Q4_K_M）、在应用内
「开源许可」页新增一节。这是产品与合规决策，不是改一行配置就能完成的事。

### 证据怎么复核

```bash
# 1. 本地文件
ls -l  Qwen3.5-0.8B-Q4_K_M.gguf          # 532517120
sha256sum Qwen3.5-0.8B-Q4_K_M.gguf       # bd258782…21dc517

# 2. 上游条目（size 与 lfs.oid）
curl -s "https://hf-mirror.com/api/models/unsloth/Qwen3.5-0.8B-GGUF/tree/main?recursive=true" \
  | grep -o '"path":"Qwen3.5-0.8B-Q4_K_M.gguf"[^}]*'

# 3. 许可声明
curl -s "https://hf-mirror.com/api/models/unsloth/Qwen3.5-0.8B-GGUF" | grep -o '"license":"[^"]*"'
```

核对时间 2026-12-05。证据取自 `hf-mirror.com` 的 API（Hugging Face 镜像站），
**没有**另行直连 `huggingface.co` 做二次确认；比对的是"镜像返回的 LFS oid"
与"本地文件 SHA-256"，二者一致。同一结论也记在 `docs/v2.19_model_selection.md`。
