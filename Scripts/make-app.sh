#!/bin/bash
# 编译并打包成 dist/OnlyMusic.app。
#
#   Scripts/make-app.sh             只编译本机芯片，快
#   UNIVERSAL=1 Scripts/make-app.sh Apple 芯片和 Intel 都能用，需要完整的 Xcode
#   APP_STORE=1 Scripts/make-app.sh App Store 版：开沙盒，不带商店不允许的功能（见 Package.swift）
set -euo pipefail
cd "$(dirname "$0")/.."

args=(-c release --product OnlyMusic)
# 两个版本的编译结果分开放，不混在一起。
if [ "${APP_STORE:-0}" = 1 ]; then
  args+=(--scratch-path .build/app-store)
  entitlements=Resources/AppStore.entitlements
else
  entitlements=Resources/OnlyMusic.entitlements
fi
[ "${UNIVERSAL:-0}" = 1 ] && args+=(--arch arm64 --arch x86_64)
swift build "${args[@]}"
binary="$(swift build "${args[@]}" --show-bin-path)/OnlyMusic"

app=dist/OnlyMusic.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/OnlyMusic"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
# 各语言的文字。App 在访达里显示的名字也跟着语言变：中文是“只放音乐”。
Scripts/translations.py build "$app/Contents/Resources"
plutil -convert binary1 "$app"/Contents/Resources/*.lproj/*.strings
mkdir "$app/Contents/Resources/Licenses"
cp LICENSE "$app/Contents/Resources/Licenses/OnlyMusic.txt"
cp Sources/AudioSplitEngine/LICENSE "$app/Contents/Resources/Licenses/AudioSplit.txt"

# 没有开发者证书时用临时签名（-），只适合自己试。
# 公证要求打开强化运行时（runtime）并带上苹果的时间戳。临时签名也打开前者，好让测试时的限制和正式版一样。
identity="${CODESIGN_IDENTITY:--}"
args=(--force --options runtime --entitlements "$entitlements" --sign "$identity")
[ "$identity" = - ] || args+=(--timestamp)
codesign "${args[@]}" "$app"
codesign --verify --strict "$app"
echo "打包完成：${app}（$(lipo -archs "$app/Contents/MacOS/OnlyMusic")）"
