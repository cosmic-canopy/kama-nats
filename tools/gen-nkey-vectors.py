#!/usr/bin/env python3
"""gen-nkey-vectors.py: write tests/unit/nkey_vectors.kama.

The keys and signatures are OpenSSL's (Ed25519), and the text form is written out here from github.com/nats-io/nkeys'
description of it, apart from the client's own code: base32 of prefix, key and CRC-16/XMODEM.

    python3 tools/gen-nkey-vectors.py > tests/unit/nkey_vectors.kama        (OPENSSL names another openssl)
"""
import base64, hashlib, os, subprocess, sys, tempfile

OPENSSL = os.environ.get("OPENSSL", "openssl")
KINDS = [("User", 20 << 3), ("Account", 0), ("Operator", 14 << 3), ("Server", 13 << 3), ("Cluster", 2 << 3)]


def crc16(data):
    crc = 0
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021 if crc & 0x8000 else crc << 1) & 0xFFFF
    return crc


def text(raw):
    return base64.b32encode(raw + crc16(raw).to_bytes(2, "little")).decode().rstrip("=")


def openssl(*args):
    return subprocess.run([OPENSSL, *args], check=True, stdout=subprocess.PIPE).stdout


def main():
    rows = []
    with tempfile.TemporaryDirectory() as d:
        key, msg = os.path.join(d, "key.der"), os.path.join(d, "msg")
        for i, (kind, prefix) in enumerate(KINDS * 2):
            seed = hashlib.sha256(b"kama-nats test vector %d" % i).digest()
            with open(key, "wb") as f:
                f.write(bytes.fromhex("302e020100300506032b657004220420") + seed)
            public = openssl("pkey", "-inform", "DER", "-in", key, "-pubout", "-outform", "DER")[-32:]
            nonce = base64.urlsafe_b64encode(hashlib.sha256(b"nonce %d" % i).digest()[:11]).decode().rstrip("=")
            with open(msg, "w") as f:
                f.write(nonce)
            sig = openssl("pkeyutl", "-sign", "-rawin", "-keyform", "DER", "-inkey", key, "-in", msg)
            assert len(sig) == 64
            first = bytes([(18 << 3) | (prefix >> 5), (prefix & 31) << 3])
            rows.append((kind, text(first + seed), text(bytes([prefix]) + public), nonce, base64.urlsafe_b64encode(sig).decode().rstrip("=")))
    print("// Written by tools/gen-nkey-vectors.py: keys and signatures by OpenSSL. Do not edit.")
    print("// These seeds are public, and guard nothing.")
    print("import { std::collections::DynamicArray };")
    print("export { nkeyVectors };")
    print()
    print("// kind, seed, public key, nonce, signature: five to a vector.")
    print("fn DynamicArray<string> nkeyVectors() {")
    print("    DynamicArray<string> v = DynamicArray.empty();")
    for row in rows:
        print("    " + " ".join('v.add(item: "%s");' % c for c in row))
    print("    return give v;")
    print("}")


if __name__ == "__main__":
    sys.exit(main())
