#!/bin/bash
# 在 GitHub 的机器上，把加密设置里的 Developer ID 证书装进一个临时钥匙串，给 make-app.sh 签名用。
# 没有证书时（比如别人复制了这个仓库）什么都不做，打包时用临时签名。
#
# 需要：DEVELOPER_ID_P12（base64）、DEVELOPER_ID_PASSWORD
set -euo pipefail

if [ -z "${DEVELOPER_ID_P12:-}" ]; then
  echo "没有签名证书，用临时签名"
  echo "signed=false" >> "$GITHUB_OUTPUT"
  exit 0
fi

keychain="$RUNNER_TEMP/signing.keychain-db"
p12="$RUNNER_TEMP/certificate.p12"
lock=$(openssl rand -hex 16)
trap 'rm -f "$p12"' EXIT

base64 -D <<< "$DEVELOPER_ID_P12" > "$p12"
security create-keychain -p "$lock" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$lock" "$keychain"
security import "$p12" -k "$keychain" -P "$DEVELOPER_ID_PASSWORD" -T /usr/bin/codesign > /dev/null
# 不加这一句，codesign 会弹窗问密码，机器上没人点。
security set-key-partition-list -S apple-tool:,apple: -s -k "$lock" "$keychain" > /dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"

# -v 只列出有效的：过期、被撤销、缺中间证书的都不算。
identity=$(security find-identity -v -p codesigning "$keychain" | awk '/Developer ID Application/ { print $2; exit }')
if [ -z "$identity" ]; then
  echo "::error::证书不能用，可能过期了。在自己的 Mac 上再运行一次 Scripts/setup-signing.sh"
  security find-identity -p codesigning "$keychain"
  exit 1
fi
security find-identity -v -p codesigning "$keychain" | grep "$identity"
echo "CODESIGN_IDENTITY=$identity" >> "$GITHUB_ENV"
echo "signed=true" >> "$GITHUB_OUTPUT"
