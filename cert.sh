#!/bin/bash
# cert.sh - 类似 acme.sh 的交互式发证脚本, 一个域名一套独立证书
# 用法: bash cert.sh
# 然后按提示输入域名、Cloudflare Token、Account ID、证书安装目录即可
# 证书、Token、续期都按域名分开, 不动全局 ~/.acme.sh, 不动 /root/skyca
set -euo pipefail
export LANG=en_US.UTF-8

readp(){ read -p "$1" "$2"; }

[ "$EUID" -eq 0 ] || { echo "请以 root 运行"; exit 1; }

readp "请输入域名: " DOMAIN
[ -n "$DOMAIN" ] || { echo "域名不能为空"; exit 1; }

readp "请输入 Cloudflare Account ID: " CF_Account_ID
[ -n "$CF_Account_ID" ] || { echo "Account ID 不能为空"; exit 1; }

readp "请输入 Cloudflare API Token: " CF_Token
[ -n "$CF_Token" ] || { echo "Token 不能为空"; exit 1; }

readp "请输入证书安装目录 [默认 /root/adns]: " INSTALL_DIR
INSTALL_DIR="${INSTALL_DIR:-/root/adns}"

HOME_DIR="$HOME/.acme.sh-${DOMAIN}"
ACME="$HOME_DIR/acme.sh"

if [ ! -x "$ACME" ]; then
  echo "安装 acme.sh 到 $HOME_DIR ..."
  curl -sL https://get.acme.sh | sh -s -- --home "$HOME_DIR" >/dev/null
fi
[ -x "$ACME" ] || { echo "acme.sh 安装失败"; exit 1; }

"$ACME" --home "$HOME_DIR" --set-default-ca --server letsencrypt >/dev/null

echo "签发证书: $DOMAIN"
export CF_Token CF_Account_ID
"$ACME" --home "$HOME_DIR" --issue --dns dns_cf -d "$DOMAIN" --keylength ec-256 --server letsencrypt

mkdir -p "$INSTALL_DIR"
"$ACME" --home "$HOME_DIR" --install-cert -d "$DOMAIN" --ecc \
  --cert-file "$INSTALL_DIR/cert.crt" \
  --key-file "$INSTALL_DIR/private.key" \
  --fullchain-file "$INSTALL_DIR/fullchain.crt"

[ -s "$INSTALL_DIR/cert.crt" ] && [ -s "$INSTALL_DIR/private.key" ] || { echo "证书安装失败"; exit 1; }

CRON_LINE="0 0 * * * $ACME --cron --home $HOME_DIR >/dev/null 2>&1"
crontab -l 2>/dev/null | grep -Fq "$HOME_DIR/acme.sh --cron" || (crontab -l 2>/dev/null; echo "$CRON_LINE") | crontab -

echo "证书签发成功"
echo "域名: $DOMAIN"
echo "证书: $INSTALL_DIR/cert.crt"
echo "私钥: $INSTALL_DIR/private.key"
echo "全链: $INSTALL_DIR/fullchain.crt"
openssl x509 -in "$INSTALL_DIR/cert.crt" -noout -subject -dates
