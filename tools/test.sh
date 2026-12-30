#!/bin/sh
# test.sh — build and run the hermetic unit tests, debug and release. No server and no network.
#
# The tests reach modules the package keeps to itself, so they are compiled as part of it: out/unit is a copy of src/
# with tests/unit beside it as one more module, under this package's own manifest turned into a program's. A message
# about out/unit/src/unit/x.kama is about tests/unit/x.kama. What needs a server is tools/test-integration.sh's.
#
# `kama` is $KAMA or the PATH's.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
KAMA=${KAMA:-kama}

# What CONNECT says of the client is the package's version.
want=$(sed -n 's/^  "version": "\([^"]*\)",$/\1/p' "$ROOT/kama.json")
got=$(sed -n 's/^comptime string VERSION = "\([^"]*\)";$/\1/p' "$ROOT/src/wire/opener.kama")
[ -n "$want" ] && [ "$want" = "$got" ] || { echo "test.sh: VERSION in src/wire/opener.kama is \"$got\", kama.json's \"$want\"" >&2; exit 1; }

unit=$ROOT/out/unit
rm -rf "$unit/src"; mkdir -p "$unit/src"

# On GitHub, say what failed where it can be read without the log: annotate <title> <file>.
annotate() {
    [ -n "${GITHUB_ACTIONS:-}" ] || return 0
    echo "::error title=$1::$(tail -n 20 "$2" | cut -c1-300 | sed 's/%/%25/g' | awk '{ printf "%s%%0A", $0 }')"
}

# A fresh checkout has no .kama/deps: install what kama.lock pins before anything reads the manifest.
"$KAMA" pkg install "$ROOT/kama.json" >/dev/null
"$KAMA" check "$ROOT/kama.json" >"$unit/check.log" 2>&1 || { cat "$unit/check.log"; annotate "kama check" "$unit/check.log"; echo "test.sh: FAILED" >&2; exit 1; }
cat "$unit/check.log"

cp -R "$ROOT/src/." "$unit/src/"
cp -R "$ROOT/tests/unit/." "$unit/src/unit/"
# tests/unit/pull_test.kama makes a Client over a connection that is played.
sed 's/^    friend nats::Connection::client\[make\];$/&\
    friend nats::unit::fakeClient[make];/' "$ROOT/src/client.kama" >"$unit/src/client.kama"
sed -e 's/"kind": "library"/"kind": "executable",\
  "entry": "src\/unit\/main.kama"/' -e 's/^    "wire": /    "unit": { "visibility": "internal" },\
&/' "$ROOT/kama.json" >"$unit/kama.json"
cp "$ROOT/kama.lock" "$unit/kama.lock"
"$KAMA" pkg install "$unit/kama.json" >/dev/null

run() { "$KAMA" build "$unit/kama.json" "--$1" -o "$unit/tests-$1" >"$unit/$1.log" 2>&1 && "$unit/tests-$1" >>"$unit/$1.log" 2>&1; }
run debug & debug=$!
run release & release=$!
bad=0
wait "$debug" || bad=1
wait "$release" || bad=1
for mode in debug release; do sed "s/\$/ [$mode]/" "$unit/$mode.log"; done
if [ "$bad" != 0 ]; then
    for mode in debug release; do grep -q '^unit tests: OK$' "$unit/$mode.log" || annotate "unit tests ($mode)" "$unit/$mode.log"; done
    echo "test.sh: FAILED" >&2; exit 1
fi
echo "test.sh: OK"
