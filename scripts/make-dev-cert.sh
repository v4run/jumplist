#!/usr/bin/env bash
# Creates a self-signed "Jumplist Dev" code-signing identity so the app keeps a
# stable signature across rebuilds (Accessibility permission survives).
set -euo pipefail
NAME="Jumplist Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo "Valid code-signing identity '$NAME' already exists; nothing to do."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

trust_cert() {
  echo
  echo "A password prompt follows: macOS needs your login password once to trust"
  echo "the certificate for code signing (security add-trusted-cert)."
  security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$1"
  echo "Done. Identity '$NAME' is ready:"
  security find-identity -v -p codesigning | grep "$NAME" || true
}

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Certificate '$NAME' exists but is not a trusted identity; retrying trust step only."
  security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$TMP/existing.pem"
  trust_cert "$TMP/existing.pem"
  exit 0
fi

cat > "$TMP/openssl.cnf" <<CNF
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

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/openssl.cnf"
PW="jumplist-$$"
# -legacy keeps the p12 readable by macOS `security` with OpenSSL 3.
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/id.p12" -passout "pass:$PW" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
       -out "$TMP/id.p12" -passout "pass:$PW"

security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PW" -T /usr/bin/codesign

trust_cert "$TMP/cert.pem"
