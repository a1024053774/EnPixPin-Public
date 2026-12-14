#!/bin/bash
# Opt in explicitly to make a persistent machine-local release identity.
set -euo pipefail
umask 077
name='EnPixPin Local Release'
directory="$HOME/Library/Application Support/EnPixPin Signing"
chain="$directory/EnPixPin.keychain-db"
if [[ $1 == --create ]]; then
  test ! -e "$chain" || { echo 'Signing identity already exists.'; exit 1; }
  mkdir -p "$directory"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  cat >"$tmp/cert.cnf" <<CONF
[req]
prompt = no
distinguished_name = dn
x509_extensions = signing
[dn]
CN = $name
[signing]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
  /usr/bin/openssl req -newkey rsa:3072 -x509 -days 3650 -nodes -config "$tmp/cert.cnf" \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>"$tmp/generate.log"
  secret=$(/usr/bin/openssl rand -hex 24)
  /usr/bin/openssl pkcs12 -export -name "$name" -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
    -out "$tmp/release.p12" -passout "pass:$secret"
  # A dedicated keychain, accessible to this user only, with a non-exportable key.
  security create-keychain -p "" "$chain"
  security set-keychain-settings "$chain"
  security import "$tmp/release.p12" -x -k "$chain" -P "$secret" -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$chain" >/dev/null
  echo "Created $name"
  exit 0
fi
test -f "$chain" || { echo 'No local signing identity. Create it on the release machine first.' >&2; exit 1; }
security unlock-keychain -p "" "$chain"
codesign --force --timestamp=none --keychain "$chain" --sign "$name" "$1"
codesign --verify --deep --strict "$1"
