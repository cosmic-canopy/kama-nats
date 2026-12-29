#!/usr/bin/env python3
"""gen-object-vectors.py: write tests/unit/object_vectors.kama.

The texts are nats.go's own test data, and the digests are those its test wants of them (TestGetObjectDigestValue in
jetstream/test/object_test.go, of the version named here). They are checked with hashlib before they are written.

    python3 -I tools/gen-object-vectors.py > tests/unit/object_vectors.kama
"""
import base64, hashlib, sys, urllib.request

BASE = "https://raw.githubusercontent.com/nats-io/nats.go/v1.56.0/jetstream/test/testdata/"
WANT = [
    ("digester_test_bytes_000100.txt", 100, "SHA-256=IdgP4UYMGt47rgecOqFoLrd24AXukHf5-SVzqQ5Psg8="),
    ("digester_test_bytes_001000.txt", 1000, "SHA-256=DZj4RnBpuEukzFIY0ueZ-xjnHY4Rt9XWn4Dh8nkNfnI="),
]


def main():
    rows = []
    for name, size, digest in WANT:
        with urllib.request.urlopen(BASE + name, timeout=30) as r:
            data = r.read(100_000)
        have = "SHA-256=" + base64.urlsafe_b64encode(hashlib.sha256(data).digest()).decode()
        if len(data) != size or have != digest:
            sys.exit("%s: %d bytes with %s" % (name, len(data), have))
        rows.append((base64.b64encode(data).decode(), digest))
    print("// Written by tools/gen-object-vectors.py: nats.go's own test data, and the digests its test wants. Do not edit.")
    print("import { std::collections::DynamicArray };")
    print("export { objectVectors };")
    print()
    print("// The bytes in base64, and their digest: two to a vector.")
    print("fn DynamicArray<string> objectVectors() {")
    print("    DynamicArray<string> v = DynamicArray.empty();")
    for row in rows:
        print("    " + " ".join('v.add(item: "%s");' % c for c in row))
    print("    return give v;")
    print("}")


main()
