# 公开调试签名

本目录中的 `public-debug.keystore` 是现有 Android Debug 密钥库的固定副本，提交到仓库供本地构建和 GitHub Actions 共同使用。历史调试包已由这把密钥签名，继续使用相同应用 ID、证书和不降低的 versionCode，可以覆盖安装。

- Alias 为 `androiddebugkey`。
- Store password 和 key password 均为 `android`。
- 证书 SHA-256 为 `65950737617a2c3ef99a1c5b852e6c673327251d93c5beae280c277c107a8f1f`。

此密钥库及私钥公开，任何人都能用它签署同应用 ID 的安装包。请从你信任的发布页面安装。

`android/app/build.gradle.kts` 的 `signingConfigs.getByName("debug")` 指向本文件，release 构建也共用这份签名，因此 CI 构建与本地 `build_apk.bat` 产物签名一致，可覆盖安装。
