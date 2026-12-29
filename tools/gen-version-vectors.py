#!/usr/bin/env python3
"""gen-version-vectors.py: write tests/unit/version_vectors.kama.

Which texts are semantic versions, as the regular expression says that nats.go's micro package has from semver.org. It is
read out of nats.go's source, of the version named here, and judges every text that the parts below make.

    python3 -I tools/gen-version-vectors.py > tests/unit/version_vectors.kama
"""
import re, sys, urllib.request

SOURCE = "https://raw.githubusercontent.com/nats-io/nats.go/v1.56.0/micro/service.go"
CORES = ["1.2.3", "0.0.0", "10.20.30", "99999999999999999999.0.1", "01.2.3", "1.02.3", "1.2.03", "1.2", "1", "", "1.2.3.4", "v1.2.3",
         "1.2.", ".1.2", "1..2", "a.b.c", "-1.2.3", "1.2.3 ", " 1.2.3", "1.2.3\n", "1.2.x", "1,2,3"]
ENDS = ["", "-", "-alpha", "-0", "-01", "-0a", "-00a", "-1.0.x", "-a.01", "-a..b", "-a.", "-.a", "--", "-a-b", "-a_b", "-\u00e4", "-1+2", "-+b", "-a+b.c",
        "+", "+b", "+001", "+a..b", "+a.", "+a+b", "+a-b", "+a_b", "+a.01.-", "-rc.1+build.5", "-x-y-z.-", "+ "]


def main():
    with urllib.request.urlopen(SOURCE, timeout=30) as r:
        source = r.read(1_000_000).decode()
    found = re.findall(r"semVerRegexp\s*=\s*regexp\.MustCompile\(`\^(.*)\$`\)", source)
    if len(found) != 1:
        sys.exit("no semVerRegexp in " + SOURCE)
    rule = re.compile(found[0], re.ASCII)
    texts = [c + e for c in CORES[:4] for e in ENDS] + CORES[4:]
    good = [t for t in texts if rule.fullmatch(t)]
    bad = [t for t in texts if not rule.fullmatch(t)]
    if len(good) < 40 or len(bad) < 40:
        sys.exit("%d good and %d bad: the parts are not what they were" % (len(good), len(bad)))
    print("// Written by tools/gen-version-vectors.py, as nats.go's regular expression judges them. Do not edit.")
    print("import { std::collections::DynamicArray };")
    print("export { goodVersions, badVersions };")
    for name, rows in (("goodVersions", good), ("badVersions", bad)):
        print()
        print("fn DynamicArray<string> %s() {" % name)
        print("    DynamicArray<string> v = DynamicArray.empty();")
        for t in rows:
            print('    v.add(item: "%s");' % t.replace("\n", "\\n"))
        print("    return give v;")
        print("}")


main()
