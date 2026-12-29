# 给 Claude 的项目说明

新对话看不到以前聊过什么，先读这里，再读 README.md。

## 背景

- 出品：TheJAWS，官网 https://thejaws.org 。
- 同一个工作室的第一个 App 是「常念」，早期叫「一念」，iPhone 版已在 App Store 上架。所以苹果开发者账号是现成的，不用再注册，也不用再交一份年费。
- 提到以前做过的东西时，先查账号下的其他仓库和 Claude 里的文档，再回答。

## 发布计划

- 官网版：从 thejaws.org 下载，用现有账号的 Developer ID 证书签名，并交给苹果公证。
  - 证书和密钥存在这个仓库的加密设置里，每次推送到 main 都会自动签名、公证，再在三个版本的 macOS 上测试。
  - 证书 2026-12-29 办的，只有一年有效期。到期前请用户在自己的 Mac 上再运行一次 `Scripts/setup-signing.sh`（命令在文件开头）；已经发布的版本不受影响。
- Mac App Store 版：准备中，清单在 Claude 文档「只放音乐：上架 Mac App Store 清单」。
  - 和官网版是同一份代码。`APP_STORE=1 Scripts/make-app.sh` 打包：开沙盒，只用苹果公开的接口。2026-12-29 在 macOS 15、26、27 上完整测过（`APP_STORE=1 python3 Scripts/e2e.py`，35 项）。
  - 用户决定第一版不带音量键：它要“辅助功能”权限，有开发者因为把这个权限用在别处被拒。
  - 商店版没有的功能，用 `#if !APP_STORE` 整段不编译进去，不能只是藏起来。常念 2026 年 11 月就是因为包里藏着没上线的功能被拒的。
  - 录音权限没有公开的查询接口，靠 `CaptureProbe` 放一个听不见的声音再接回来，听到了就是有权限。
  - 送审前照常念仓库的「送审前检查清单.md」过一遍。

## 代码不公开

- 2026-12-29 用户决定代码不公开，安装包放在 thejaws.org。网页、App 和文案里都不提源代码和 GitHub。
- 仓库改成不公开以后，GitHub 上的自动测试有免费额度，macOS 机器用得很快。攒几处改动一起推，不要为一个小改动跑一遍。
- 用到的 AudioSplit 是 MIT 许可，只要求带上它的许可文件，打包时会放进 App。

## 出新版

1. 改 `Resources/Info.plist` 里的两个版本号，推到 main，等“编译和测试”全部通过。
2. 取那次运行的 `OnlyMusic.zip`（已签名、公证、测过），放到官网仓库 thejaws-site 的 `public/download/OnlyMusic.zip`，再改 `build/content.js` 里的 `ONLYMUSIC_VERSION`。
3. 用户在自己的 Mac 上更新官网仓库，运行 `npm run deploy`。

## 现在的状态

- 0.3.0 和更早的版本是临时签名，只有用户自己用过。0.3.1 是第一个对外发布的版本，从旧版更新过来，macOS 会再问最后一次权限。
- 没有证书时（加密设置里没有 `DEVELOPER_ID_P12`）打包仍是临时签名，也不会公证，这样的安装包不能发布。
