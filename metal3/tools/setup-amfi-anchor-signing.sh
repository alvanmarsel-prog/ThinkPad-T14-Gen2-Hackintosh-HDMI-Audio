#!/bin/bash
# Generates this Mac's private AMFIAnchor signing key in /Library/Application Support/XeGfx Setup Signing
# (exact profile from rodgod-rr/XeGfx-intel-drivers Signer.swift), then re-signs XeGfx 0.3.1 with AMFI ON!
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

RCODESIGN="${1:?Usage: $0 <path-to-rcodesign> <path-to-XeGfx-0.3.1-dir>}"
PKG="${2:?Usage: $0 <path-to-rcodesign> <path-to-XeGfx-0.3.1-dir>}"
HOME_DIR="/Library/Application Support/XeGfx Setup Signing"
EXPECT_SUM="21588902f0698182c21b14d9623c424eb32595f675ace5b31dc1c3f3b0223ec1"

[ "$(id -u)" = "0" ] || { echo "Run as root"; exit 1; }
[ "$(shasum -a 256 "$RCODESIGN" | awk '{print $1}')" = "$EXPECT_SUM" ] || { echo "rcodesign checksum mismatch!"; exit 1; }

if [ ! -e "$HOME_DIR/sign.sh" ]; then
  umask 022
  TAG="$(openssl rand -hex 4)"
  D="$(mktemp -d "${HOME_DIR}.XXXXXX")"
  trap 'rm -rf "$D"' EXIT
  mkdir -m 700 "$D/private"
  cd "$D"
  cp "$RCODESIGN" rcodesign
  chmod 755 rcodesign

  for n in root:Root:4096 intermediate:Intermediate:4096 leaf:Software:2048; do
    IFS=: read -r f c b <<< "$n"
    cat <<EOF > "private/$f.cnf"
[req]
prompt = no
distinguished_name = subject
[root_ca]
basicConstraints = critical,CA:TRUE
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
keyUsage = critical,keyCertSign,cRLSign
[intermediate_ca]
basicConstraints = critical,CA:TRUE,pathlen:0
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
keyUsage = critical,digitalSignature,keyCertSign,cRLSign
extendedKeyUsage = critical,codeSigning
1.2.840.113635.100.6.22 = DER:05:00
[code_signing]
basicConstraints = critical,CA:FALSE
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
1.2.840.113635.100.6.22 = DER:05:00
[subject]
CN = XeGfx Setup $TAG $c
EOF
    openssl genpkey -algorithm RSA -pkeyopt "rsa_keygen_bits:$b" -out "private/$f.key" 2>/dev/null
    openssl req -new -sha256 -key "private/$f.key" -config "private/$f.cnf" -out "private/$f.csr"
  done

  openssl req -new -x509 -sha256 -days 3650 -key private/root.key -config private/root.cnf -extensions root_ca -out root.pem
  openssl x509 -req -sha256 -days 3650 -in private/intermediate.csr -CA root.pem -CAkey private/root.key -set_serial 2 -extfile private/intermediate.cnf -extensions intermediate_ca -out intermediate.pem 2>/dev/null
  openssl x509 -req -sha256 -days 3650 -in private/leaf.csr -CA intermediate.pem -CAkey private/intermediate.key -set_serial 3 -extfile private/leaf.cnf -extensions code_signing -out leaf.pem 2>/dev/null
  openssl verify -CAfile root.pem -untrusted intermediate.pem leaf.pem

  cat <<'SIGN' > sign.sh
#!/bin/bash
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
H=$(cd "$(dirname "$0")" && pwd)
K=$H/private
L=$(mktemp); trap 'rm -f "$L"' EXIT
[ $# -gt 0 ] || { echo "nothing to sign"; exit 2; }
for f in "$@"; do
  "$H/rcodesign" sign -C /dev/null --timestamp-url none \
    --pem-file "$K/leaf.key" --pem-file "$H/leaf.pem" --pem-file "$H/intermediate.pem" --pem-file "$H/root.pem" \
    "$f" "$f" >"$L" 2>&1 \
    && codesign --verify --strict "$f" 2>>"$L" \
    && codesign -dv --verbose=2 "$f" 2>&1 | grep -q '^Authority=XeGfx Setup' \
    || { echo "could not sign $f"; tail -5 "$L"; exit 1; }
done
SIGN
  chmod 755 sign.sh "$D"
  chmod 600 private/*
  rm -f private/*.csr private/*.cnf

  cp rcodesign private/trial
  /bin/bash sign.sh private/trial
  rm -f private/trial
  mv "$D" "$HOME_DIR"
  trap - EXIT
  echo "[ OK ] Local AMFIAnchor signing key generated at $HOME_DIR"
else
  echo "[ OK ] Existing signing key reused at $HOME_DIR"
fi

echo "[INFO] Re-installing & signing XeGfx 0.3.1 with local AMFIAnchor key..."
ASSINA="$HOME_DIR/sign.sh" bash "$PKG/instalar.sh" instalar
echo "[ OK ] XeGfx 0.3.1 signed with local AMFIAnchor authority!"
