#!/bin/sh
# check-examples.sh — build every program under examples/ and run it against a live server (tools/with-server.sh). Each
# checks its own results: one that does not build, or exits other than 0, fails.
#
#   tools/check-examples.sh [--server VERSION]
#
# `kama` is $KAMA or the PATH's.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
KAMA=${KAMA:-kama}
if [ -z "${NATS_URL:-}" ]; then
    [ $# = 0 ] || [ "$1" = --server ] || { echo "check-examples.sh: unknown argument '$1'" >&2; exit 2; }
    exec "$ROOT/tools/with-server.sh" "$@" "$0"
fi
out=$ROOT/out/examples
rm -rf "$out"; mkdir -p "$out"
one() {
    name=$(basename "$(dirname "$1")")
    if "$KAMA" pkg install "$1" >/dev/null && "$KAMA" build "$1" --debug -o "$out/$name" >/dev/null && perl -e 'alarm 60; exec @ARGV' "$out/$name"; then echo ok >"$out/$name.result"; fi >"$out/$name.output" 2>&1
}
for manifest in "$ROOT"/examples/*/kama.json; do one "$manifest" & done
wait
bad=0
for manifest in "$ROOT"/examples/*/kama.json; do
    name=$(basename "$(dirname "$manifest")")
    sed "s/^/$name: /" "$out/$name.output"
    [ -f "$out/$name.result" ] || { echo "FAILED: example $name" >&2; bad=1; }
done
[ "$bad" = 0 ] || exit 1
echo "check-examples.sh: OK"
