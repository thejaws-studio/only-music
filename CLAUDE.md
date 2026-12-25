# 给 Claude 的项目说明

新对话看不到以前聊过什么，先读这里，再读 README.md。

## 背景

- 出品：TheJAWS，官网 https://thejaws.org 。
- 同一个工作室的第一个 App 是「常念」，早期叫「一念」，iPhone 版已在 App Store 上架。所以苹果开发者账号是现成的，不用再注册，也不用再交一份年费。
- 提到以前做过的东西时，先查账号下的其他仓库和 Claude 里的文档，再回答。

## 发布计划

- 官网版：从官网或 GitHub 下载。应当用现有账号的 Developer ID 证书签名，并交给苹果公证，不要用自制证书。
- Mac App Store 版：想做。App Store 要求开沙盒，2026-12-25 在 macOS 15、26、27 上实测，沙盒里能接管声音、改系统输出、调音箱音量，音乐和其他声音照样分得开。
  - `Resources/OnlyMusic.entitlements` 里“聚合设备在沙盒里用不了”那句备注是抄来的，和实测不符，下次改代码时一起改掉。
  - 音量键还不确定：测试时是直接改数据库给的“辅助功能”权限。沙盒里的 App 能不能向用户要到它、审核让不让用，都没有验证。
  - 要改的代码：`CaptureAccess` 用了苹果没公开的 TCC 函数，还会另起一个自己去问权限；`VolumeKeys` 会运行 `tccutil`。这些在 App Store 版里都不能用。

## 现在的状态

- 0.3.0 用的是临时签名（`Scripts/make-app.sh` 里的 `CODESIGN_IDENTITY` 默认是 `-`），所以第一次打开要点“仍要打开”，每次更新都要重新给权限。
- 换成 Developer ID 后，macOS 会再问最后一次权限，以后更新就不问了。
- 还没有发布过 Release。发布时 `release.yml` 会附上已经通过声音测试的那一份安装包。
