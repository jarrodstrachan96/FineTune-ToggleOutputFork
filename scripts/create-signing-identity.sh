#!/bin/zsh
# Creates a self-signed code-signing certificate, "FinerTune Local Signing", in your
# login keychain. scripts/build-app.sh signs with it when present.
#
# Why: macOS ties FinerTune's Microphone, Audio Capture and Accessibility permissions
# to its signature. An ad-hoc signature changes with every build, so each update
# would lose them; a certificate stays the same, so they're kept. The certificate
# never leaves this Mac and isn't an Apple Developer ID (Gatekeeper still asks the
# first time a downloaded copy is opened on another Mac).
#
# macOS asks for your login password to trust the certificate for code signing.
set -euo pipefail
NAME="FinerTune Local Signing"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "\"$NAME\" already exists."; exit 0
fi
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS=$(openssl rand -hex 16)
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout "pass:$PASS" -legacy 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
       -out "$TMP/id.p12" -passout "pass:$PASS"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
echo "Created \"$NAME\". Rebuild FinerTune with scripts/build-app.sh to use it."
