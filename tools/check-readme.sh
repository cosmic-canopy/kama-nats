#!/bin/sh
# check-readme.sh — build every complete program in README.md (each ```kama block with a `fn uint8 main()`) against this
# package, and run it against live servers (tools/with-server.sh --tls). Only addresses are changed: the test server's for
# nats://127.0.0.1:4222 and ws://127.0.0.1:8080, its TLS server's for tls://localhost:4223, and the test certificates' directory for
# /etc/nats/, where there is a token for a gateway too. One that does not build, or exits other than 0, fails.
#
#   tools/check-readme.sh [--server VERSION]
#
# `kama` is $KAMA or the PATH's. The programs are built under out/readme/, inside the repository, because a path
# dependency is relative to its manifest. What this package itself depends on is what kama.lock pins.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
KAMA=${KAMA:-kama}
if [ -z "${NATS_TLS_URL:-}" ]; then
    [ $# = 0 ] || [ "$1" = --server ] || { echo "check-readme.sh: unknown argument '$1'" >&2; exit 2; }
    exec "$ROOT/tools/with-server.sh" "$@" --tls "$0"
fi
work=$ROOT/out/readme
rm -rf "$work"; mkdir -p "$work"
echo a-token >"$ROOT/out/test-certs/gateway-token"
CERTS=$ROOT/out/test-certs perl -e '
    my ($readme, $dir) = @ARGV;
    open my $f, "<", $readme or die "$readme: $!\n";
    local $/; my $text = <$f>; my $n = 0;
    while ($text =~ /```kama\n(.*?)```/gs) {
        my $code = $1;
        next unless $code =~ /fn uint8 main\(\)/;
        $n++; mkdir "$dir/ex$n"; mkdir "$dir/ex$n/src";
        $code =~ s{nats://127\.0\.0\.1:4222}{$ENV{NATS_URL}}g;
        $code =~ s{ws://127\.0\.0\.1:8080}{$ENV{NATS_WS_URL}}g;
        $code =~ s{tls://localhost:4223}{$ENV{NATS_TLS_URL}}g;
        $code =~ s{/etc/nats/}{$ENV{CERTS}/}g;
        open my $o, ">", "$dir/ex$n/src/main.kama" or die; print $o $code; close $o;
    }
    die "check-readme.sh: no complete program in $readme\n" unless $n;
' "$ROOT/README.md" "$work"

one() {
    name=$(basename "$1")
    cat > "$1/kama.json" <<EOF
{ "name": "readme_$name", "version": "0.1.0", "kind": "executable", "kama": ">=0.9.1392",
  "entry": "src/main.kama", "dependencies": { "@kama/nats": { "path": "../../.." } },
  "modules": { ".": { "visibility": "internal" } } }
EOF
    cp "$ROOT/kama.lock" "$1/kama.lock"
    if "$KAMA" pkg install "$1/kama.json" && "$KAMA" build "$1/kama.json" --debug -o "$1/run" && perl -e 'alarm 60; exec @ARGV' "$1/run"; then echo ok >"$1/result"; fi >"$1/output" 2>&1
}
for ex in "$work"/ex*; do one "$ex" & done
wait
bad=0
for ex in "$work"/ex*; do
    name=$(basename "$ex")
    sed "s/^/$name: /" "$ex/output"
    [ -f "$ex/result" ] || { echo "FAILED: README program $name" >&2; bad=1; }
done
[ "$bad" = 0 ] || exit 1
echo "check-readme.sh: OK"
