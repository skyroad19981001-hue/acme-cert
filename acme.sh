#!/bin/bash
# cert.sh - 从 0 开始, 一条链自动签证书, 一个域名一套
# 用法: bash cert.sh
# 按提示填 4 样东西, 后面全自动: 装 acme.sh -> 签 LE ECC 证书 -> 装到 /root/<项目名>/ -> 加续期 cron -> 验签
# 不走菜单, 不做 checkip, 不卸载重装, DNS API 模式小黄云开着也能签
set -euo pipefail
export LANG=en_US.UTF-8

[ "$EUID" -eq 0 ] || { echo "请以 root 运行"; exit 1; }

readp(){ read -p "$1" "$2"; }

readp "请输入域名: " DOMAIN
[ -n "$DOMAIN" ] || { echo "域名不能为空"; exit 1; }

readp "请输入 Cloudflare Account ID: " CF_Account_ID
[ -n "$CF_Account_ID" ] || { echo "Account ID 不能为空"; exit 1; }

readp "请输入 Cloudflare API Token: " CF_Token
[ -n "$CF_Token" ] || { echo "Token 不能为空"; exit 1; }

readp "请输入证书项目名称 [默认 adns]: " CERT_NAME
CERT_NAME="${CERT_NAME:-adns}"
CERT_DIR="/root/${CERT_NAME}"

echo "域名: $DOMAIN"
echo "证书目录: $CERT_DIR"
mkdir -p "$CERT_DIR"

# 1. 每个域名一套独立 acme 家目录, 账号/Token 各存各的
# HY2 的账号存在全局 ~/.acme.sh/account.conf 里, 不能动, 否则它续期就错
# adns 用自己的 $HOME/.acme.sh-$DOMAIN, 第一次装, 以后复用
HOME_DIR="$HOME/.acme.sh-${DOMAIN}"
if [ ! -x "$HOME_DIR/acme.sh" ]; then
  echo "安装 acme.sh 到 $HOME_DIR ..."
  curl -sL https://get.acme.sh | sh -s -- --home "$HOME_DIR" >/dev/null
fi
[ -x "$HOME_DIR/acme.sh" ] || { echo "acme.sh 安装失败"; exit 1; }
ACME="$HOME_DIR/acme.sh"
"$ACME" --home "$HOME_DIR" --set-default-ca --server letsencrypt >/dev/null

# 2. 签发, DNS API 模式, ECC, LE, DNS 生效只等 10 秒 (CF 传播快, 不用默认 120 秒)
echo "签发证书: $DOMAIN"
# 避免低级错误: 上次跑剩的 SAVED_CF_Account_ID / SAVED_CF_Token 会盖掉这次新填的
# 先删掉旧的保存值, 再用这次填的, 签完 acme.sh 会重新保存这次的
if [ -f "$HOME_DIR/account.conf" ]; then
  sed -i "/^SAVED_CF_Token=/d; /^SAVED_CF_Account_ID=/d; /^SAVED_CF_Key=/d; /^SAVED_CF_Email=/d" "$HOME_DIR/account.conf"
fi
export CF_Token CF_Account_ID
"$ACME" --home "$HOME_DIR" --issue --dns dns_cf -d "$DOMAIN" --keylength ec-256 --server letsencrypt --dnssleep 10 --force
# 验一下保存的账号是不是这次填的, 不是就停, 别再拿错账号去找区
SAVED_ID="$(grep '^SAVED_CF_Account_ID=' "$HOME_DIR/account.conf" 2>/dev/null | cut -d"'" -f2)"
[ -z "$SAVED_ID" ] || [ "$SAVED_ID" = "$CF_Account_ID" ] || { echo "账号对不上: 保存的是 $SAVED_ID, 这次填的是 $CF_Account_ID"; exit 1; }

# 3. 安装到项目目录, 续期时 acme.sh 会按这个域名的记录装回同一目录, 不会串到别的项目
echo "安装证书到 $CERT_DIR"
"$ACME" --home "$HOME_DIR" --install-cert -d "$DOMAIN" --ecc \
  --cert-file "$CERT_DIR/cert.crt" \
  --key-file "$CERT_DIR/private.key" \
  --fullchain-file "$CERT_DIR/fullchain.crt"

[ -s "$CERT_DIR/cert.crt" ] && [ -s "$CERT_DIR/private.key" ] || { echo "证书安装失败"; exit 1; }

# 4. 续期 cron, 每天 0 点, 已存在不重复加
CRON_LINE="0 0 * * * $ACME --cron --home $HOME_DIR >/dev/null 2>&1"
crontab -l 2>/dev/null | grep -Fq "$HOME_DIR/acme.sh --cron" || (crontab -l 2>/dev/null; echo "$CRON_LINE") | crontab -

# 5. 验签
echo "证书签发成功"
echo "域名: $DOMAIN"
echo "证书: $CERT_DIR/cert.crt"
echo "私钥: $CERT_DIR/private.key"
echo "全链: $CERT_DIR/fullchain.crt"
openssl x509 -in "$CERT_DIR/cert.crt" -noout -subject -dates
ls -l "$CERT_DIR/"
