#!/bin/bash
# 在测试机上演练 Scripts/setup-signing.sh，然后用它存下的东西真的签一次名
set -uo pipefail
export HERE="$PWD/probe" STATE=$(mktemp -d) PY="$PWD/probe/venv/bin/python"; mkdir -p "$STATE/secrets" ~/Downloads; bad=0
ok() { if [ "$2" = "$3" ]; then echo "✅ $1"; else echo "❌ $1：得到 [$2]，应为 [$3]"; bad=1; fi; }
python3 -m venv probe/venv && probe/venv/bin/pip -q install cryptography 2>&1 | tail -1; "$PY" probe/apple.py setup; chmod +x probe/stubs/*
folder="$HOME/Library/Application Support/OnlyMusic 签名"; rm -rf "$folder"; rm -f ~/Downloads/*.cer ~/Downloads/*.p8
echo "old" > ~/Downloads/AuthKey_OLDKEY1234.p8; sleep 2; run() { PATH="$HERE/stubs:$PATH" exec /bin/bash Scripts/setup-signing.sh; }
echo "=== 系统自带的 openssl 和 bash"; /usr/bin/openssl version; /bin/bash --version | head -1
echo "=== 第一次：刚开始就关掉"; touch "$STATE/ignore-open"; (run < /dev/null & p=$!; sleep 6; kill $p; wait $p 2>/dev/null) 2>&1 | tail -4; rm "$STATE/ignore-open"; first=$(/usr/bin/openssl req -in ~/Downloads/OnlyMusic.certSigningRequest -noout -pubkey | shasum)
echo "=== 第二次：接着做完"; t=$SECONDS; (while sleep 1; do echo 2>/dev/null || break; done) | run; code=${PIPESTATUS[1]}; echo "用了 $((SECONDS - t)) 秒"; pkill -f "sleep 1" 2>/dev/null
ok "脚本正常结束" "$code" 0; cat "$STATE/user.log"; [ -f "$STATE/unexpected" ] && { cat "$STATE/unexpected"; bad=1; }
ok "存进了五样" "$(ls "$STATE/secrets" | tr '\n' ' ')" "DEVELOPER_ID_P12 DEVELOPER_ID_PASSWORD NOTARY_ISSUER NOTARY_KEY NOTARY_KEY_ID "
ok "接着用上次那把私钥" "$(/usr/bin/openssl x509 -in "$folder/certificate.pem" -noout -pubkey | shasum)" "$first"
ok "密钥编号" "$(cat "$STATE/secrets/NOTARY_KEY_ID")" NEWKEY5678; ok "Issuer ID" "$(cat "$STATE/secrets/NOTARY_ISSUER")" 69a6de70-03db-47e3-e053-5b8c7c11a4d1; ok "密钥内容没变" "$(shasum < "$STATE/secrets/NOTARY_KEY")" "$(shasum < "$STATE/asc.key")"
ok "“下载”里不留下私钥" "$(ls ~/Downloads | grep -E 'NEWKEY|certSigningRequest|\(1\)' | tr '\n' ' ')" ""; ok "别的旧密钥没动" "$(cat ~/Downloads/AuthKey_OLDKEY1234.p8)" old; echo "收在文件夹里："; ls -l "$folder"
ok "私钥没留在文件夹里" "$(ls "$folder" | grep -E 'key.pem|p12' )" ""; ok "这台 Mac 的钥匙串里有一份" "$(security find-identity -p codesigning | grep -c 'Developer ID Application: ')" 1
echo "苹果那边的回答：$(tr '\n' ' ' < "$STATE/checks")"
echo "=== 第三次：都办好了，应该直接跳过"; run < /dev/null | grep -v '^$'; ok "没有再打开网页" "$(wc -l < "$STATE/opened" | tr -d ' ')" 3
echo "=== 用存下的东西签名"; security delete-identity -Z "$(/usr/bin/openssl x509 -in "$folder/certificate.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)" > /dev/null; sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$STATE/root.cer"
export RUNNER_TEMP=$(mktemp -d) GITHUB_OUTPUT="$STATE/output" GITHUB_ENV="$STATE/env"; : > "$GITHUB_OUTPUT"; : > "$GITHUB_ENV"
Scripts/import-certificate.sh; ok "没有证书时用临时签名" "$(cat "$GITHUB_OUTPUT")" "signed=false"; : > "$GITHUB_OUTPUT"
DEVELOPER_ID_P12=$(cat "$STATE/secrets/DEVELOPER_ID_P12") DEVELOPER_ID_PASSWORD=$(cat "$STATE/secrets/DEVELOPER_ID_PASSWORD") Scripts/import-certificate.sh; ok "证书装得上" "$(cat "$GITHUB_OUTPUT")" "signed=true"
eval "export $(cat "$GITHUB_ENV")"; Scripts/make-app.sh 2>&1 | tail -1; codesign --display --verbose=4 dist/OnlyMusic.app 2>&1 | grep -E "Authority|TeamIdentifier|flags|Timestamp|Signed Time"; codesign -d -r- dist/OnlyMusic.app 2>/dev/null
ok "强化运行时开着" "$(codesign -dv dist/OnlyMusic.app 2>&1 | grep -c 'flags=0x10000(runtime)')" 1
echo "=== 公证：密钥是假的，应该说清楚然后停下"; NOTARY_KEY=$(cat "$STATE/secrets/NOTARY_KEY") NOTARY_KEY_ID=NEWKEY5678 NOTARY_ISSUER=69a6de70-03db-47e3-e053-5b8c7c11a4d1 Scripts/notarize.sh dist/OnlyMusic.app 2>&1 | tail -5; ok "假密钥通不过" "${PIPESTATUS[0]}" 1
echo "=== 苹果真的中间证书"; /usr/bin/curl -fsSL https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer | /usr/bin/openssl x509 -inform DER -noout -subject -enddate
echo "=== 真的公证服务对格式正确的假密钥怎么答"; token=$("$PY" probe/apple.py token); for i in 1 2; do /usr/bin/curl -s -o "$STATE/real.json" -w '%{http_code} ' -H "Authorization: Bearer $token" https://appstoreconnect.apple.com/notary/v2/submissions; head -c 300 "$STATE/real.json"; echo; done
echo "=== 权限不够、服务器没回应时说得清楚吗"; for code in 403 503; do rm -f "$STATE"/secrets/NOTARY*; echo "$code" > "$STATE/force"; touch "$folder/started"; rm -f ~/Downloads/AuthKey_NEWKEY5678.p8; cp "$STATE/asc.key" ~/Downloads/AuthKey_NEWKEY5678.p8; printf '69a6de70-03db-47e3-e053-5b8c7c11a4d1' | pbcopy; touch "$STATE/ignore-open"; run < /dev/null 2>&1 | tail -3; done
[ "$bad" = 0 ] && echo "演练全部通过" || { echo "演练有问题"; exit 1; }
