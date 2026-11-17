# 正式签名方案（项目一 → 后续发布）

> 当前 `dist/` 里的包是 **内部测试包**，用 Android **debug 证书**签名。
> 这个方案解决评审提出的一条：「正式发布前需建立自己的签名与升级方案，
> 更换签名后当前测试包通常不能直接覆盖升级。」

---

## 一、现状（必须先讲清楚）

| 项 | 现状 | 影响 |
|---|---|---|
| 签名证书 | Android debug 证书（`~/.android/debug.keystore`） | 只能内部测试；上架应用商店会被拒 |
| 证书有效期 | 30 年（debug 默认），但不同机器上的 debug 证书**不是同一张** | 换电脑构建的包无法覆盖升级 |
| versionCode | 从 `pubspec.yaml` 的 `1.0.3+4` 取，逐版递增 | 覆盖升级的前提条件已满足 |
| 包名 | `cn.edu.cumt.taskflow`，不随版本变化 | 覆盖升级的前提条件已满足 |
| 构建保护 | release 任务缺少 keystore 时**直接失败** | 不会再有"误把测试包当正式包"的情况 |

结论：**版本号和包名已经就绪，缺的只是一张固定的正式证书。**

---

## 二、一次性准备工作（只做一次，做完要备份）

### 1. 生成 keystore

在 `C:\Users\Mensa\Desktop\taskflow\android\` 下执行（Git Bash）：

```bash
export JAVA_HOME="C:/Users/Mensa/dev/toolchain/jdk17"
export PATH="$JAVA_HOME/bin:$PATH"

keytool -genkeypair -v \
  -keystore taskflow-release.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias taskflow
```

会依次询问：keystore 密码、姓名/组织/城市等（可随意填，应用商店不校验）、key 密码。
**有效期 10000 天 ≈ 27 年**，Android 要求至少覆盖到 2033 年。

### 2. 备份（不做这一步迟早出事故）

需要备份三样东西，**一旦丢失就永远无法给已安装用户推送更新**：

1. `android/taskflow-release.jks`
2. keystore 密码
3. key 密码

建议：放到密码管理器 + 一个离线 U 盘，两处异地保存。

### 3. 写 key.properties

```bash
cp android/key.properties.example android/key.properties
```

然后编辑 `android/key.properties`：

```properties
storePassword=你刚才设的keystore密码
keyPassword=你刚才设的key密码
keyAlias=taskflow
storeFile=../taskflow-release.jks
```

> `key.properties`、`*.jks`、`*.keystore` 已经在 `.gitignore` 里，
> 不会被提交进仓库——密码明文进 Git 是最常见的泄露方式。

### 4. 重新构建

```bash
./tools/build_apk.sh
```

`android/app/build.gradle.kts` 现在的逻辑是：

- 存在 `android/key.properties` → 使用正式签名，产物为 `dist/TaskFlow-v<版本>-release.apk`；
- **不存在 → release 构建直接失败**，并打印上面这份配置说明。

> 之前的版本会在缺签名时悄悄退回 debug 证书。这很危险：debug 证书签出的
> release 包，文件名、体积、功能都和正式包一样，只有证书不同。一旦被当成
> 正式包分发，用户装上后再也换不回来——换证书必须卸载重装，本地数据全丢。
> 所以现在把「缺签名」变成硬错误，内部测试必须显式声明。

### 4.1 内部测试包怎么打

```bash
./tools/build_apk.sh --internal
```

产物命名为 `TaskFlow-v<版本>-internal.apk`，文件名里就带着「这是测试包」。
脚本等价于：

```bash
ORG_GRADLE_PROJECT_allowDebugSigning=true flutter build apk --release
```

`debug` 构建（`flutter run`、`assembleDebug`）不受这条限制影响。

### 5. 核对签名

```bash
"$ANDROID_HOME/build-tools/36.0.0/apksigner.bat" verify --print-certs \
  dist/TaskFlow-v1.0.3-release.apk
```

debug 证书的 DN 里会带 `CN=Android Debug`，正式证书不会。

`tools/build_apk.sh` 每次构建后都会自动跑这一步：
内部模式检出非 debug 证书会警告（说明配置串了），
正式模式检出 debug 证书会**直接失败并拒绝交付**。

---

## 三、升级策略

| 场景 | 结果 |
|---|---|
| 同一个证书 + versionCode 递增 | ✅ 正常覆盖升级，用户数据保留 |
| 同一个证书 + versionCode 相同或更小 | ❌ 安装被拒（降级） |
| 换了证书 | ❌ 必须先卸载旧包才能装，**用户数据全部丢失** |
| 包名改了 | ❌ 系统视为另一个应用，并行安装 |

因此：

1. **第一次对外发布前**决定好包名和证书，之后不要改。
2. 每次发版只改 `pubspec.yaml` 的 `version`：`1.0.3+4` → `1.0.4+5`。
   `+` 后面是 `versionCode`，必须严格递增。
3. 从 debug 签名切到正式签名那一次，**当前测试包必须卸载重装**。
   这是最后一次允许「换签名」，之后就不能再换。

---

## 四、与内部测试包的区别

| | 内部测试包（当前 `dist/`） | 正式发布包 |
|---|---|---|
| 签名 | debug 证书 | 自己的 keystore |
| 可覆盖升级 | 仅限同一台机器构建的 debug 包 | 长期可升级 |
| 用途 | 界面/交互验收 | 分发给真实用户 |
| 应用商店 | 不可上架 | 可上架 |
| 关于页标识 | 「内部测试包 · 仅用于界面与交互验收」 | 需去掉该标识 |

关于页的「版本用途」字段（`AppConfig.buildChannel`）就是用来让验收者一眼分清拿到了哪个包。

---

## 五、还没做的事（如实列出）

- **没有真正生成正式 keystore**：这属于账号级别的决定（密码、备份位置），
  需要你自己操作，我不应该替你生成一张你不知道密码的证书。
- **没有在真机上验证过从 1.0.1 → 1.0.2 的覆盖升级**：没有设备。
  同一 debug 证书 + versionCode 递增，理论上可覆盖，但需要实际安装确认。
- 上架所需的隐私政策、应用商店素材、加固方案都不在本项目范围内。
