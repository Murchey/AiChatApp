# GitHub Actions 构建与发布说明

工作流文件：[`.github/workflows/android-apk.yml`](workflows/android-apk.yml)（显示名称为 Android APK）。

该工作流仅通过 **Actions → Android APK → Run workflow** 手动触发，每次构建并发布一种 APK。`Build type` 可选：

- **release（默认）**：非 debuggable，执行 `flutter build apk --release --split-per-abi`，产物为按 ABI 拆分的 3 个 release APK，并额外复制一份无 ABI 后缀的兼容版。
- **debug（历史兼容）**：带 `application-debuggable` 标记，执行 `flutter build apk --debug`，产物为 1 个通用 debug APK。

两种类型都使用仓库里公开的 `signing/public-debug.keystore` 签名，不需要额外 Secrets。**当前 release 签名密钥就是这把密钥**：它与已发布包（如 GitHub Release V1.7.7）的签名证书一致，因此**可以在线直接构建 release 包**。“release”指的是 Android 构建类型，不代表签名密钥是私密或安全的。

> **请认准发布渠道，而不是签名。** 这把密钥库与私钥随仓库公开，任何人都能签出同包名、同签名的安装包；签名相同只说明可以覆盖安装，不能证明安装包可信。请只从官方发布渠道（本仓库 GitHub Releases、Gitee 官方仓库 Releases）下载，并核对 `SHA256SUMS`。

> 版本号以 `pubspec.yaml` 的 `version` 为准：`versionName` 由该值决定，工作流不会用 Flutter 参数覆盖，也不从 `run_number` 推导。标签必须等于 `V` + `version` 中的 `versionName`（`1.7.7+1` 时取 `1.7.7`）；发布前请先更新 `pubspec.yaml` 的版本。单次运行的显示名称由 `run-name` 生成。

## 手动构建和发布

1. 确认 `pubspec.yaml` 的 `version:` 已更新（例如 `version: 1.7.8`），然后选择分支或标签，填写大写 V 开头、且等于 `V` + `versionName` 的版本标签。也可以直接选择含本工作流的标签并留空。触发前请先推送该标签，或使用草稿模式。
2. 在 **Build type** 选择 `release`（默认）或 `debug`。
3. 如需先审核，在表单中勾选 **构建后保存为 Release 草稿（稍后手动发布）**。可以填写尚未创建的标签，工作流会使用所选分支的提交构建，并将草稿关联到该提交。若标签已存在，则构建标签指向的提交。
4. 如需直接发布，使用已推送的标签并保持草稿选项关闭。运行成功后在 **Releases** 下载 APK 和校验文件。草稿可在同一页面打开，确认后点击 **Publish release**。

每次构建也会在 Actions 运行页上传 `apk` artifact，包含 APK 和 `SHA256SUMS`，保留 14 天。

构建前会执行 `flutter pub get`、`flutter analyze lib --no-fatal-infos` 与 `flutter test`；测试失败会中止构建。

## 版本规则

- `versionName` 取自 `pubspec.yaml` 的 `version`（`+` 之前的部分）；`versionCode` 由 Flutter/Gradle 按 `version` 生成（未写 `+build` 时为 1）。工作流不传入覆盖版本的 Flutter 参数，也不从 `github.run_number` 推导。
- 构建前会先校验 `V<versionName>` 与标签一致；构建完成后，再用 `aapt dump badging` 从实际 APK 读取 `versionName` / `versionCode`，用于资产命名、校验和 Release 说明。不一致时工作流失败。
- `--split-per-abi` 下 Flutter 会给各 ABI 的 APK 追加不同的 `versionCode` 后缀（本次实测：`armeabi-v7a`=1001、`arm64-v8a`=2001、`x86_64`=4001，基准 versionCode=1）。Release 说明与校验摘要使用主 APK（arm64-v8a）的 versionCode。
- 发布新版本前，更新 `pubspec.yaml` 的 `version` 并提交、打标签即可。
- 预发布版本必须使用 SemVer 连字符写法：`pubspec.yaml` 写 `1.7.8-beta.1`，tag 写 `V1.7.8-beta.1`；写成 `1.7.8.beta.1` 会导致 `flutter pub get` 失败（Flutter 版本号解析错误）。工作流会先校验 version 与 tag 的 SemVer 格式。

## 产物与兼容性

- Release（`build_type=release`）会生成并上传：
  - `AiChat-V<versionName>.apk` — 向后兼容版，等同 `arm64-v8a`（App 内更新优先匹配这个名字）
  - `AiChat-V<versionName>-arm64-v8a.apk`
  - `AiChat-V<versionName>-armeabi-v7a.apk`
  - `AiChat-V<versionName>-x86_64.apk`
  - `SHA256SUMS`（`sha256sum -c SHA256SUMS` 可校验）
- Debug（`build_type=debug`）只上传 `AiChat-V<versionName>.apk`（通用 debug 包）与 `SHA256SUMS`，与 Release 共用同一个无后缀资产名。
- 本地 `build_apk.bat` 的命名与工作流一致：`AiChat-V<versionName>.apk` 是 `arm64-v8a` 版本的复制，其余按 ABI 拆分。
- App 内更新（`lib/services/update_service.dart`）读取 Release 的 `tag_name`（去掉 `v`/`V` 前缀得到版本），并优先匹配 `AiChat-V<versionName>.apk`，因此工作流的 tag 与资产命名与它一致。本工作流只创建/更新 GitHub Release；Gitee Release 仍需手动上传（或另行接入）。
- 构建后会执行并强制校验（逐个 APK）：
  - `apksigner verify --print-certs` 的签名证书 SHA-256 等于固定值 `65950737617a2c3ef99a1c5b852e6c673327251d93c5beae280c277c107a8f1f`；
  - release：`aapt dump badging` 中**不得**出现 `application-debuggable`；debug：必须出现 `application-debuggable`；
  - `versionName` 必须与标签一致（`V<versionName>`）；校验和可复验。
- 证书输出与校验结果会写入构建 job 的 Summary。任一校验失败都会中止构建或发布。
- 两种构建类型都使用包名 `com.aichat.ai_chat` 与同一证书；不会改变签名。切换构建类型不会改变签名，但降级安装会被 Android 拒绝。

## 当前 release 签名密钥（公开）

- keystore：`signing/public-debug.keystore`；alias：`androiddebugkey`；store 密码与 key 密码均为 `android`。
- 证书 SHA-256：`65950737617a2c3ef99a1c5b852e6c673327251d93c5beae280c277c107a8f1f`。
- 这把密钥就是当前 **release 与 debug 构建共用**的签名（已实测 GitHub Release V1.7.7 的 arm64-v8a APK 证书一致），并随仓库提交，因此 Actions 在线构建 release 不需要任何 Secrets。
- 这是**公开**密钥，私钥随仓库公开，任何人都能获取并构造同签名安装包。**请认准发布渠道，而不是签名**：应以官方 Release 页面与 `SHA256SUMS` 为准，不要仅凭签名判断安装包可信。
- `android/app/build.gradle.kts` 的 `signingConfigs.getByName("debug")` 指向仓库内的 `signing/public-debug.keystore`，`buildTypes.release` 也 `signingConfig = signingConfigs.getByName("debug")`，所以 release 与 debug 签名一致，可覆盖安装。
- 若未来改用私有 release 密钥，现有由公开密钥签名的安装包无法覆盖升级，用户需要先备份，再卸载并重新安装新签名的包。

## 重新构建同一版本

- 已有公开 Release 时，普通模式会更新 APK 与 `SHA256SUMS`；勾选草稿时会先将该 Release 转为草稿，再更新附件。
- 已有草稿时，工作流会更新附件并保留草稿状态。标签尚未创建时，草稿关联的提交同步更新为本次实际构建的提交。
- 同一 tag 切换 `build_type` 会直接替换资产里的 APK 类型；适合修复同一版本的产物，不适合作为新版本分发给用户。
- 同一标签的发布操作按顺序执行。若仓库启用了不可变 Release，已发布的附件需要通过新版本标签更新。

## 环境与权限

- 构建环境固定在 `ubuntu-latest`，使用 JDK 17、Android SDK（`platforms;android-36 build-tools;36.0.0 platform-tools`）与 Flutter `3.44.9`（见工作流 `env.FLUTTER_VERSION`）。
- 工作流默认 `contents: read`，构建 job 也是 `contents: read`。
- 只有独立的发布 job 拥有 `contents: write`，用于创建/更新 Release 和上传资产。
- 使用 Action 自动注入的 `GITHUB_TOKEN`（`GH_TOKEN` 环境变量），不保存额外密钥。
