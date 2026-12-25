#!/bin/bash
# 把签好名的 App 交给苹果公证，再把结果钉在 App 上。别人下载后双击就能打开，没有网络也行。
#
#   Scripts/notarize.sh <签好名的 zip> <公证后的 zip>
#
# 需要：NOTARY_KEY（.p8 的内容）、NOTARY_KEY_ID、NOTARY_ISSUER
set -euo pipefail

signed=$1
finished=$2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for name in NOTARY_KEY NOTARY_KEY_ID NOTARY_ISSUER; do
  if [ -z "${!name:-}" ]; then
    echo "::error::缺少 ${name}。在自己的 Mac 上再运行一次 Scripts/setup-signing.sh"
    exit 1
  fi
done
printf '%s\n' "$NOTARY_KEY" > "$work/key.p8"
login=(--key "$work/key.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")

# 一般几分钟。新账号第一次有时要等很久，所以给足时间。
xcrun notarytool submit "$signed" "${login[@]}" --wait --timeout 2h --output-format json > "$work/result.json" || true
cat "$work/result.json"
echo
# 没连上苹果时结果是空的，plutil 会把报错当内容打印出来，所以只在它成功时才用。
field() {
  local value
  if value=$(plutil -extract "$1" raw -o - "$work/result.json" 2> /dev/null); then printf '%s' "$value"; fi
}
id=$(field id)
status=$(field status)
if [ "$status" != Accepted ]; then
  echo "::error::公证没有通过：${status:-没有连上苹果，或密钥不对}"
  [ -z "$id" ] || xcrun notarytool log "$id" "${login[@]}"
  exit 1
fi

ditto -x -k "$signed" "$work/app"
app=$(find "$work/app" -maxdepth 1 -name '*.app')
xcrun stapler staple "$app"
xcrun stapler validate "$app"
# 用系统自己的标准再判一次：下载来的 App，它放不放行。
spctl --assess --type execute --verbose=2 "$app"
mkdir -p "$(dirname "$finished")"
ditto -c -k --keepParent "$app" "$finished"
echo "公证完成：$finished"
