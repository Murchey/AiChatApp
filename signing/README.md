# 当前 release 签名密钥（公开）

本目录中的 `public-debug.keystore` 是当前 **release 与 debug 构建共用的签名密钥库**，也是此前本地构建及已发布 APK 使用的那把密钥：GitHub Release V1.7.7 的 arm64-v8a 安装包实测证书 SHA-256 与本密钥库一致。

- Alias 为 `androiddebugkey`。
- Store password 和 key password 均为 `android`。
- 证书 SHA-256 为 `65950737617a2c3ef99a1c5b852e6c673327251d93c5beae280c277c107a8f1f`。

## 请认准发布渠道，而不是签名

这把密钥库及私钥是**公开**的，任何人都能获取并构造同应用 ID、同签名的安装包。**签名相同只代表可以覆盖安装，不能证明安装包来自作者或内容可信。** 请只从官方发布渠道下载（本仓库 GitHub Releases，以及 Gitee 官方仓库 Releases），并核对 `SHA256SUMS` 与文件大小。

`android/app/build.gradle.kts` 的 `signingConfigs.getByName("debug")` 指向本文件，`buildTypes.release` 也使用 `signingConfigs.getByName("debug")`，所以 release 与 debug 签名一致，且 GitHub Actions 无需额外 Secrets 即可在线构建 release 包。
