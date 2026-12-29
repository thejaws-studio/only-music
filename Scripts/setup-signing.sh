#!/bin/bash
# 给官网版办苹果的正式签名。在自己的 Mac 上运行。证书一年到期，到时再运行一次。
#
#   gh api repos/thejaws-studio/only-music/contents/Scripts/setup-signing.sh -H "Accept: application/vnd.github.raw" > /tmp/setup-signing.sh && bash /tmp/setup-signing.sh
#
# 一共要两样东西，办好后存进这个项目在 GitHub 的加密设置：
#   1. Developer ID 证书，用来签名
#   2. App Store Connect 的密钥，用来公证
# 打开网页、认出下载的文件、检查、存好都是自动的，只有苹果网页上那几下要自己点。
#
# 私钥在这台 Mac 上生成，只存进这台 Mac 的钥匙串和 GitHub 的加密设置。
# 中途关掉也没关系，再运行一次会接着做。
set -euo pipefail

repo=thejaws-studio/only-music
folder="$HOME/Library/Application Support/OnlyMusic 签名"
downloads="$HOME/Downloads"
# 用系统自带的。Homebrew 的新版做出来的证书包，钥匙串不认。
openssl=/usr/bin/openssl
umask 077

bold=$(tput bold 2> /dev/null || true)
plain=$(tput sgr0 2> /dev/null || true)
title() { printf '\n%s%s%s\n\n' "$bold" "$1" "$plain"; }
stop() {
  printf '\n%s%s%s\n' "$bold" "$1" "$plain" >&2
  exit 1
}

# 每两秒看一次，三分钟还没等到就提醒一句。
waited=0
pause() {
  sleep 2
  waited=$((waited + 2))
  [ "$waited" -ne 180 ] || printf '\n还没等到。%s\n' "$1"
}

# ---- 开始之前 ----

[ "$(uname)" = Darwin ] || stop "要在 Mac 上运行。"
command -v gh > /dev/null || stop "这台 Mac 上没有 gh（GitHub 的命令行工具）。先运行：brew install gh && gh auth login"
if ! saved=$(gh secret list -R "$repo" 2>&1); then
  printf '%s\n' "$saved" >&2
  stop "gh 还没登录，或者登录的账号管不了 ${repo}。先运行 gh auth login，登录有权限的账号，再来一次。"
fi
saved=$(awk '{ print $1 }' <<< "$saved")
ls "$downloads" > /dev/null 2>&1 ||
  stop "看不到“下载”文件夹。到“系统设置 → 隐私与安全性 → 文件与文件夹”里，允许“终端”访问它，再运行一次。"
mkdir -p "$folder"

is_saved() { grep -qx "$1" <<< "$saved"; }
store() { gh secret set "$1" -R "$repo" > /dev/null; }

# ---- 第一样：签名用的证书 ----

key="$folder/key.pem"
request="$downloads/OnlyMusic.certSigningRequest"

certificate_is_ready() {
  is_saved DEVELOPER_ID_P12 && is_saved DEVELOPER_ID_PASSWORD && [ -f "$folder/certificate.pem" ] &&
    "$openssl" x509 -in "$folder/certificate.pem" -noout -checkend $((60 * 86400)) > /dev/null
}

field() { # <subject 或 issuer> <字段> <证书>
  "$openssl" x509 -inform DER -in "$3" -noout "-$1" -nameopt sep_multiline,space_eq,lname,utf8 |
    sed -n "s/^ *$2 = //p"
}

# 只认用我们这把私钥办的证书。类型或签发机构选错了，说一声，接着等。
rejected=""
find_certificate() {
  local file
  for file in "$downloads"/*.cer; do
    [ -f "$file" ] || continue
    [ "$("$openssl" x509 -inform DER -in "$file" -noout -pubkey 2> /dev/null)" = "$public" ] || continue
    case "$rejected" in *"|$file|"*) continue ;; esac
    name=$(field subject commonName "$file")
    if [[ "$name" != "Developer ID Application:"* ]]; then
      printf '\n这张是“%s”，类型选错了。回到网页再来一次，选 Developer ID Application。\n' "$name"
    elif ! field issuer organizationalUnitName "$file" | grep -qx G2; then
      printf '\n这张是旧机构签发的，2027 年 2 月 1 日就作废。回到网页再来一次，选 G2 Sub-CA。\n'
    else
      certificate=$file
      return 0
    fi
    rejected="$rejected|$file|"
  done
  return 1
}

if certificate_is_ready; then
  echo "签名证书已经存好了，跳过。"
else
  [ -f "$key" ] || "$openssl" genrsa -out "$key" 2048 2> /dev/null
  public=$("$openssl" rsa -in "$key" -pubout 2> /dev/null)
  "$openssl" req -new -key "$key" -subj "/CN=OnlyMusic" -out "$request"

  title "第一步：办签名证书"
  cat << 'E'
浏览器会打开苹果开发者网站。登录后：

  1. 点标题 Certificates 旁边的“+”
  2. 在 Software 下面选 Developer ID Application，点 Continue。没有选项可选时，刷新一下网页
  3. 问到中间证书（Intermediary）时，选 G2 Sub-CA (Xcode 11.4.1 or later)
  4. 点 Choose File，选“下载”文件夹里的 OnlyMusic.certSigningRequest，点 Continue
  5. 点 Download

下载好后这里会自动往下走，不用双击那个文件。
E
  # 从列表页进去。直接打开新建页，有时一个选项都不显示。
  open "https://developer.apple.com/account/resources/certificates/list"
  waited=0
  until find_certificate; do
    pause "要是下载到了别的文件夹，把那个 .cer 文件挪到“下载”文件夹里。"
  done

  printf '\n证书办好了。以后别人查官网版的签名，会看到这个名字：\n\n    %s%s%s\n\n' "$bold" "$name" "$plain"
  printf '就用它，按回车。不想显示这个名字，按 Control + C 停下，告诉 Claude。'
  read -r _

  "$openssl" x509 -inform DER -in "$certificate" -out "$folder/certificate.pem"
  curl -fsSL https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer |
    "$openssl" x509 -inform DER -out "$folder/intermediate.pem"
  password=$("$openssl" rand -hex 24)
  P12_PASSWORD=$password "$openssl" pkcs12 -export -name "$name" -out "$folder/certificate.p12" \
    -inkey "$key" -in "$folder/certificate.pem" -certfile "$folder/intermediate.pem" -passout env:P12_PASSWORD
  # 在这台 Mac 的钥匙串里留一份，万一 GitHub 上的丢了还能找回来。
  security import "$folder/certificate.p12" -P "$password" -T /usr/bin/codesign > /dev/null
  base64 < "$folder/certificate.p12" | tr -d '\n' | store DEVELOPER_ID_P12
  printf '%s' "$password" | store DEVELOPER_ID_PASSWORD
  rm -f "$key" "$folder/certificate.p12" "$request"
  mv -f "$certificate" "$folder/"
  echo "签名证书存好了。"
fi

# ---- 第二样：公证用的密钥 ----

find_key() { # “下载”里可能还有以前别的密钥，只要这一步开始以后下载的，取最新的一把
  local file born newest=0 started
  p8=""
  started=$(stat -f %m "$marker")
  for file in "$downloads"/AuthKey_*.p8; do
    [ -f "$file" ] || continue
    born=$(stat -f %B "$file")
    if [ "$born" -ge "$started" ] && [ "$born" -ge "$newest" ]; then
      p8=$file
      newest=$born
    fi
  done
  [ -n "$p8" ] || return 1
  key_id=$(sed -E 's/.*AuthKey_([A-Z0-9]+).*/\1/' <<< "$p8")
}

find_issuer() {
  issuer=$(pbpaste 2> /dev/null | tr -d '[:space:]' | grep -Eix '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}') &&
    [ "$issuer" != "$refused" ]
}

base64url() { "$openssl" base64 -A | tr '+/' '-_' | tr -d '='; }

# 拿这把密钥去问苹果的公证服务，答 200 就是能用。
ask_notary() {
  local now header claims numbers number signature
  now=$(date +%s)
  header=$(printf '{"alg":"ES256","kid":"%s","typ":"JWT"}' "$key_id" | base64url)
  claims=$(printf '{"iss":"%s","iat":%d,"exp":%d,"aud":"appstoreconnect-v1"}' "$issuer" "$now" $((now + 600)) | base64url)
  numbers=$(printf '%s.%s' "$header" "$claims" | "$openssl" dgst -sha256 -sign "$p8" |
    "$openssl" asn1parse -inform DER | sed -n 's/.*INTEGER *://p')
  signature=$(for number in $numbers; do printf '%64s' "$number" | tr ' ' 0; done | xxd -r -p | base64url)
  curl -s -o "$folder/answer.json" -w '%{http_code}' -H "Authorization: Bearer $header.$claims.$signature" \
    https://appstoreconnect.apple.com/notary/v2/submissions || true
}

if is_saved NOTARY_KEY && is_saved NOTARY_KEY_ID && is_saved NOTARY_ISSUER; then
  echo "公证密钥已经存好了，跳过。"
else
  marker="$folder/started"
  [ -f "$marker" ] || touch "$marker"
  title "第二步：办公证密钥"
  cat << 'E'
浏览器会打开 App Store Connect 的“用户和访问 → 集成”。登录后：

  1. 第一次用会看到“请求访问权限”（Request Access），点它并同意
  2. 在“团队密钥”（Team Keys）里点“生成 API 密钥”（Generate API Key）；已经有别的密钥时，点“+”
  3. 名称填 OnlyMusic，访问权限选“开发者”（Developer），点“生成”
  4. 点这把密钥右边的“下载”（Download）。只能下载一次
  5. 点页面上方 Issuer ID 旁边的“拷贝”（Copy）

拷贝好后这里会自动往下走，不用粘贴。
E
  open "https://appstoreconnect.apple.com/access/integrations/api"
  waited=0
  until find_key; do
    pause "要是下载到了别的文件夹，把 AuthKey_ 开头的文件挪到“下载”文件夹里。"
  done
  printf '\n收到密钥 %s。\n' "$key_id"
  waited=0
  refused=""
  while true; do
    until find_issuer; do pause "点页面上方 Issuer ID 旁边的“拷贝”。"; done
    # 刚生成的密钥，苹果那边可能要过一会儿才认，所以多问几次。
    for try in 1 2 3 4 5 6; do
      answer=$(ask_notary)
      case "$answer" in 200 | 403) break ;; esac
      [ "$try" = 6 ] || sleep 5
    done
    case "$answer" in
      200) break ;;
      401)
        refused=$issuer
        printf '\n苹果不认这个组合。看看拷贝的是不是 Issuer ID，再点一次“拷贝”。\n'
        ;;
      403)
        cat "$folder/answer.json"
        stop "苹果说这把密钥权限不够，或者有协议要先同意。把上面几行发给 Claude。"
        ;;
      *) stop "苹果的服务器暂时没有回应（${answer}）。过几分钟再运行一次，会接着做。" ;;
    esac
  done
  store NOTARY_KEY < "$p8"
  printf '%s' "$key_id" | store NOTARY_KEY_ID
  printf '%s' "$issuer" | store NOTARY_ISSUER
  mv -f "$p8" "$folder/"
  rm -f "$marker" "$folder/answer.json"
  echo "公证密钥检查过，能用，已经存好了。"
fi

title "都办好了。回到 Claude，说一声“弄好了”，剩下的交给它。"
