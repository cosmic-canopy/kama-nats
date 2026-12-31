#!/bin/sh
# test-integration.sh — build the live tests, debug and release, and run them against every nats-server in the matrix
# (tools/nats.sh). Each group of tests starts its own servers on its own ports, so groups run side by side.
#
#   tools/test-integration.sh [--server VERSION]… [--mode debug|release] [--over ws|wss] [--jobs N] [group…]
#
# With --over the tests reach their servers over WebSocket instead of over the port for NATS, and the results are in directories of
# their own (…-ws, …-wss). The groups that are about TLS on that port, or about WebSocket itself, are the same either way and left out.
#
# A group that takes longer than NATSTEST_LIMIT seconds (90) is stopped, and fails.
#
# `kama` is $KAMA or the PATH's. A server's log is in out/natstest/<version>-<mode>-<group>/server-<port>/log.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
KAMA=${KAMA:-kama}
out=$ROOT/out/natstest

if [ "${1:-}" = --one ]; then  # --one <version> <mode> <group>: how this script runs each of its jobs
    dir=${out:?}/${2:?}-${3:?}-${4:?}${NATSTEST_OVER:+-$NATSTEST_OVER}
    rm -rf "$dir"; mkdir -p "$dir"
    # Here the tests' own CA is one that the system trusts.
    if [ "$4" = tls-cluster ]; then SSL_CERT_FILE=$ROOT/out/test-certs/ca.crt; export SSL_CERT_FILE; fi
    if NATSTEST_VERSION=$2 NATSTEST_GROUP=$4 NATSTEST_DIR=$dir NATSTEST_SERVER=$("$ROOT/tools/nats.sh" "$2") NATSTEST_CERTDIR=$ROOT/out/test-certs \
        perl -e 'alarm shift; exec @ARGV' "${NATSTEST_LIMIT:-90}" "$out/tests-$3" >"$dir/output" 2>&1; then echo ok >"$dir/result"; else echo "exit $?" >"$dir/result"; fi
    # A program that was stopped leaves its servers running, each with its pid beside its log.
    for p in "$dir"/server-*/pid; do [ -f "$p" ] && kill -9 "$(cat "$p")" 2>/dev/null || true; done
    sed "s/\$/ [$3${NATSTEST_OVER:+, over $NATSTEST_OVER}]/" "$dir/output"
    exit 0
fi

# The longest first, so that no job is left running alone at the end.
GROUPS_ALL="stream-cluster soak priority-cluster batch-cluster schedule schedule-cluster priority stream-restart mirror object kv consume cluster core service reconnect auth websocket tls tls-cluster streams batch"
servers= modes= groups= jobs=6 NATSTEST_OVER=
while [ $# -gt 0 ]; do
    case "$1" in
    --server) servers="$servers $2"; shift 2 ;;
    --mode) modes="$modes $2"; shift 2 ;;
    --jobs) jobs=$2; shift 2 ;;
    --over) case "${2:-}" in ws|wss) NATSTEST_OVER=$2 ;; *) echo "test-integration.sh: --over is ws or wss" >&2; exit 2 ;; esac; shift 2 ;;
    -*) echo "test-integration.sh: unknown option $1" >&2; exit 2 ;;
    *) groups="$groups $1"; shift ;;
    esac
done
[ -n "$servers" ] || servers=$("$ROOT/tools/nats.sh" versions)
[ -n "$modes" ] || modes="debug release"
export NATSTEST_OVER
own="websocket tls tls-cluster"
if [ -z "$NATSTEST_OVER" ]; then [ -n "$groups" ] || groups=$GROUPS_ALL
elif [ -z "$groups" ]; then for g in $GROUPS_ALL; do case " $own " in *" $g "*) ;; *) groups="$groups $g" ;; esac; done
else for g in $groups; do case " $own " in *" $g "*) echo "test-integration.sh: $g chooses its own ports: run it without --over" >&2; exit 2 ;; esac; done; fi
at=${NATSTEST_OVER:+-$NATSTEST_OVER}

"$ROOT/tools/gen-test-certs.sh" >/dev/null
"$KAMA" pkg install "$ROOT/tests/integration/kama.json" >/dev/null
mkdir -p "$out"
builds=
for mode in $modes; do "$KAMA" build "$ROOT/tests/integration/kama.json" "--$mode" -o "$out/tests-$mode" >/dev/null & builds="$builds $!"; done
for b in $builds; do wait "$b" || { echo "test-integration.sh: the tests do not build" >&2; exit 1; }; done
for v in $servers; do "$ROOT/tools/nats.sh" "$v" >/dev/null; done

# A result left by an earlier run must not count for this one.
for v in $servers; do for mode in $modes; do for g in $groups; do
    mkdir -p "$out/$v-$mode-$g$at"; echo "not run" >"$out/$v-$mode-$g$at/result"
    echo "$v $mode $g"
done; done; done | xargs -P "$jobs" -L 1 sh "$ROOT/tools/test-integration.sh" --one
bad=0
for v in $servers; do for mode in $modes; do for g in $groups; do
    d=$out/$v-$mode-$g$at
    r=$(cat "$d/result" 2>/dev/null || echo "no result")
    [ "$r" = ok ] && continue
    echo "FAILED: $g on $v, $mode ($r): $d" >&2; bad=1
    # On GitHub, say what failed where it can be read without the log.
    [ -z "${GITHUB_ACTIONS:-}" ] || echo "::error title=$g on $v $mode ($r)::$(tail -n 20 "$d/output" | cut -c1-300 | sed 's/%/%25/g' | awk '{ printf "%s%%0A", $0 }')"
done; done; done
[ "$bad" = 0 ] || exit 1
echo "test-integration.sh: OK"
