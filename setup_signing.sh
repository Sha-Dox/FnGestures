#!/bin/bash
# One-time setup: create a stable self-signed code-signing identity so macOS
# remembers permissions across rebuilds (ad-hoc signatures change every build,
# which makes TCC revoke Input Monitoring/Accessibility each time).
set -e
cd "$(dirname "$0")"
IDENTITY="FnGestures Signing"
if security find-certificate -c "$IDENTITY" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then
    echo "identity '$IDENTITY' already exists"
    exit 0
fi
TMP=$(mktemp -d)
openssl req -new -x509 -days 3650 -nodes -newkey rsa:2048 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -subj "/CN=$IDENTITY" \
    -addext "extendedKeyUsage=codeSigning" -addext "keyUsage=digitalSignature"
openssl pkcs12 -export -out "$TMP/cert.p12" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -passout pass:fngestures -name "$IDENTITY" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
security import "$TMP/cert.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P fngestures -T /usr/bin/codesign
rm -rf "$TMP"
echo "created identity '$IDENTITY'"
