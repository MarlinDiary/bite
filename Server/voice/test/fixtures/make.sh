#!/bin/zsh
# Makes attestation.json: an App Attest attestation as Apple would make one, but from a test root,
# for test/attest.test.mjs. A root and an intermediate (P-384) and the key's certificate (P-256),
# its nonce extension made for the authenticator data and challenge kept beside them, and the
# key itself, to sign assertions with. Needs OpenSSL 3 or later.
set -euo pipefail
here=${0:A:h}
openssl=${OPENSSL:-/opt/homebrew/bin/openssl}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

$openssl ecparam -name secp384r1 -genkey -noout -out root.key
$openssl req -new -x509 -key root.key -sha384 -days 36500 -subj "/CN=Test App Attestation Root CA/O=Bite tests" \
  -addext "basicConstraints=critical,CA:true" -out root.pem
$openssl ecparam -name secp384r1 -genkey -noout -out intermediate.key
$openssl req -new -key intermediate.key -subj "/CN=Test App Attestation CA 1/O=Bite tests" -out intermediate.csr
print "basicConstraints=critical,CA:true,pathlen:0" > intermediate.ext
$openssl x509 -req -in intermediate.csr -CA root.pem -CAkey root.key -sha384 -days 36500 -set_serial 2 \
  -extfile intermediate.ext -out intermediate.pem
$openssl ecparam -name prime256v1 -genkey -noout -out leaf.key
$openssl pkcs8 -topk8 -nocrypt -in leaf.key -outform DER -out leaf.p8
$openssl ec -in leaf.key -pubout -outform DER -out leaf.spki 2>/dev/null

# The authenticator data name Bite and the key, and count nothing; the nonce is what the key's
# certificate says it was attested for.
/usr/bin/python3 -I - <<'PY'
import hashlib
spki = open("leaf.spki", "rb").read()
key_id = hashlib.sha256(spki[-65:]).digest()
challenge = bytes(range(40))
auth_data = (hashlib.sha256(b"33G9D6C5H4.com.chenyeni.bite").digest() + b"\x40" + (0).to_bytes(4, "big")
             + b"appattestdevelop" + len(key_id).to_bytes(2, "big") + key_id + b"\xa0")
nonce = hashlib.sha256(auth_data + hashlib.sha256(challenge).digest()).digest()
open("key_id", "wb").write(key_id)
open("challenge", "wb").write(challenge)
open("auth_data", "wb").write(auth_data)
open("leaf.ext", "w").write("1.2.840.113635.100.8.2=DER:3024a1220420" + nonce.hex() + "\n")
PY
$openssl req -new -key leaf.key -subj "/CN=$(xxd -p -c 64 key_id)/O=Bite tests" -out leaf.csr
$openssl x509 -req -in leaf.csr -CA intermediate.pem -CAkey intermediate.key -sha256 -days 36500 -set_serial 3 \
  -extfile leaf.ext -out leaf.pem
for name in root intermediate leaf; do $openssl x509 -in $name.pem -outform DER -out $name.der; done

/usr/bin/python3 -I - "$here/attestation.json" <<'PY'
import base64, json, sys
b64 = lambda name: base64.b64encode(open(name, "rb").read()).decode()
json.dump({name: b64(file) for name, file in [
    ("root", "root.der"), ("intermediate", "intermediate.der"), ("leaf", "leaf.der"),
    ("leafKey", "leaf.p8"), ("keyId", "key_id"), ("challenge", "challenge"), ("authData", "auth_data"),
]}, open(sys.argv[1], "w"), indent=2)
PY
print "Wrote $here/attestation.json"
