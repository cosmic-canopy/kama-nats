#!/usr/bin/env python3
"""gen-websocket-vectors.py: write tests/unit/websocket_vectors.kama.

RFC 6455's own examples, taken out of its text: the key and what a server answers to it (1.3), and the frames of 5.7.

    python3 -I tools/gen-websocket-vectors.py > tests/unit/websocket_vectors.kama
"""
import re, sys, urllib.request

SOURCE = "https://www.rfc-editor.org/rfc/rfc6455.txt"


def main():
    with urllib.request.urlopen(SOURCE, timeout=30) as r:
        text = r.read(1_000_000).decode()
    keys = set(re.findall(r"^\s+Sec-WebSocket-Key: (\S+)$", text, re.M))
    accepts = set(re.findall(r"^\s+Sec-WebSocket-Accept: (\S+)$", text, re.M))
    section = text[text.index("\n5.7.  Examples"):text.index("\n5.8.  Extensibility")]
    frames = [f.replace("0x", "").replace(" ", "").lower() for f in re.findall(r"^\s+\*  (0x[0-9a-fA-F]{2}(?: 0x[0-9a-fA-F]+)+)", section, re.M)]
    if len(keys) != 1 or len(accepts) != 1 or len(frames) != 8:
        sys.exit("%d keys, %d answers, %d frames: the text is not what it was" % (len(keys), len(accepts), len(frames)))
    names = ["text", "masked", "firstPart", "lastPart", "ping", "maskedPong", "head256", "head65536"]
    print("// Written by tools/gen-websocket-vectors.py: the examples of RFC 6455, in hex. Do not edit.")
    print("export { rfcKey, rfcAccept, rfcFrame };")
    print()
    print('fn string rfcKey() { return "%s"; }' % keys.pop())
    print('fn string rfcAccept() { return "%s"; }' % accepts.pop())
    print("// The frames of 5.7. The last two are headers alone.")
    print("fn string rfcFrame(const ref string name) {")
    for name, frame in zip(names, frames):
        print('    if (name == "%s") { return "%s"; }' % (name, frame))
    print('    panic(msg: "no such frame");')
    print("}")


main()
