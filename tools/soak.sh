#!/bin/sh
# soak.sh — the live test `soak` (tests/integration/src/soak_test.kama) for hours: a cluster of three and everything at once,
# while one server after another is killed, frozen or told to leave. By hand only.
#
#   tools/soak.sh [--hours N | --minutes N] [--pause SECONDS] [--server VERSION] [--over ws|wss]     8 hours, 300 s, 2.15.4
#   tools/soak.sh --stop               end the one that runs, in good order, with its verdict
#   tools/soak.sh --verdict DIR        say again what became of one
#
# All of it is in out/soak/<when>/, which `out/soak/last` points to: `status`, a few lines that are renewed each minute;
# `samples.csv`, a line for each minute; `output`, each trouble and all that was wrong; `verdict`; and the servers' logs. It has a
# program of its own there, so the sources may be changed meanwhile.
#
# It ends by itself when ten things were wrong, when it says nothing for 5 minutes, when the program takes more than 500 MB or a
# server more than 1.5 GB, and when the disk has less than 15 GB left. A Mac is kept awake for as long as it runs.
#
# `kama` is $KAMA or the PATH's.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
KAMA=${KAMA:-kama}
base=$ROOT/out/soak
MOST_KB=512000; MOST_SERVER_KB=1572864; LEAST_FREE_KB=15728640; SILENT=300

# What rose: the median of the second eighth of the time against that of the last, so of 8 hours the second against the last.
verdict() {
    awk -F, -v code="$2" '
    function median(col, from, to,   n, i, j, t, v) {
        n = 0
        for (i = from; i <= to; i++) v[++n] = cell[i, col]
        for (i = 2; i <= n; i++) { t = v[i]; for (j = i - 1; j > 0 && v[j] > t; j--) v[j + 1] = v[j]; v[j + 1] = t }
        return v[int((n + 1) / 2)]
    }
    function compare(col, name, slack, counts,   a, b, word) {
        a = median(col, e + 1, 2 * e); b = median(col, rows - e + 1, rows); word = "steady"
        if (b > a * 1.1 + slack) { word = "ROSE"; if (counts) rose = 1 }
        printf "  %-22s %9d then %9d   %s\n", name, a, b, word
    }
    NR == 1 { next }
    { rows++; for (i = 1; i <= NF; i++) cell[rows, i] = $i; if ($6 > slow) slow = $6 }
    END {
        if (rows == 0) { print "no samples: it ended before the first"; exit 1 }
        r = rows
        printf "%d min, %d troubles, %d wrong; the program ended with %s\n", cell[r, 1] / 60, cell[r, 19], cell[r, 20], code
        printf "stored %d, read %d and %d again; core %d sent, %d seen; %d requests, the slowest %d ms\n", cell[r, 7], cell[r, 8], cell[r, 9], cell[r, 10], cell[r, 11], cell[r, 12], slow
        printf "%d keys put, %d changes seen; %d objects; %d visits; %d calls failed; %d reconnects\n", cell[r, 13], cell[r, 14], cell[r, 15], cell[r, 16], cell[r, 17], cell[r, 18]
        e = int(rows / 8)
        if (e < 2) print "too short to say whether anything rises"
        else {
            print "the second eighth of the time, and the last:"
            compare(2, "memory, KB", 2048, 1); compare(3, "open files", 2, 1); compare(4, "threads", 2, 1)
            compare(21, "server a, KB", 20480, 0); compare(22, "server b, KB", 20480, 0); compare(23, "server c, KB", 20480, 0)
        }
        if (code == "0" && !rose) print "GOOD"; else print "NOT GOOD"
    }' "$1/samples.csv" 2>/dev/null || echo "NOT GOOD: there is nothing to go by in $1"
    grep -h "WRONG\|FAIL\|panic" "$1/output" | head -20 || true
    if [ -f "$1/why" ]; then cat "$1/why"; fi
}

# The whole of it is read before it begins, so that this file may be changed while one runs.
main() {
minutes=480; pause=300; version=2.15.4; over=
while [ $# -gt 0 ]; do
    case "$1" in
    --hours) minutes=$((${2:?} * 60)); shift 2 ;;
    --minutes) minutes=${2:?}; shift 2 ;;
    --pause) pause=${2:?}; shift 2 ;;
    --server) version=${2:?}; shift 2 ;;
    --over) case "${2:-}" in ws|wss) over=$2 ;; *) echo "soak.sh: --over is ws or wss" >&2; exit 2 ;; esac; shift 2 ;;
    --stop) [ -f "$base/last/running" ] || { echo "soak.sh: none runs" >&2; exit 1; }; touch "$base/last/stop"; echo "soak.sh: it ends within 2 minutes, and its verdict is in $base/last/verdict"; exit 0 ;;
    --verdict) verdict "${2:?}" "$(cat "$2/code" 2>/dev/null || echo "no word")"; exit 0 ;;
    *) echo "soak.sh: unknown option $1" >&2; exit 2 ;;
    esac
done
if [ -f "$base/last/running" ] && kill -0 "$(cat "$base/last/running")" 2>/dev/null; then echo "soak.sh: one runs already: $base/last" >&2; exit 1; fi

dir=$base/$(date +%Y%m%d-%H%M%S)
mkdir -p "$dir"; rm -f "$base/last"; ln -s "$dir" "$base/last"
"$KAMA" pkg install "$ROOT/tests/integration/kama.json" >/dev/null
"$KAMA" build "$ROOT/tests/integration/kama.json" --release -o "$dir/soak" >"$dir/build.log" 2>&1 || { cat "$dir/build.log" >&2; exit 1; }
server=$("$ROOT/tools/nats.sh" "$version")
"$ROOT/tools/gen-test-certs.sh" >/dev/null

# Go's own collector keeps each server near this; three of them and the program are to leave the machine usable.
GOMEMLIMIT=512MiB NATSTEST_GROUP=soak NATSTEST_VERSION=$version NATSTEST_DIR=$dir NATSTEST_SERVER=$server NATSTEST_CERTDIR=$ROOT/out/test-certs NATSTEST_OVER=$over \
    NATSTEST_SOAK_SECONDS=$((minutes * 60)) NATSTEST_SOAK_PAUSE=$pause NATSTEST_SOAK_EVERY=60 "$dir/soak" >"$dir/output" 2>&1 &
program=$!
echo "$program" >"$dir/running"
if command -v caffeinate >/dev/null 2>&1; then caffeinate -i -w "$program" & fi

# The servers' processes: only those whose command names this run, as a number may be another's by now.
servers() { for f in "$dir"/server-*/pid; do [ -f "$f" ] || continue; p=$(cat "$f"); case "$(ps -o command= -p "$p" 2>/dev/null)" in *"$dir"*) echo "$p" ;; esac; done; }
end() {
    echo "$1" >>"$dir/why"; touch "$dir/stop"
    n=0
    while kill -0 "$program" 2>/dev/null && [ "$n" -lt 130 ]; do sleep 1; n=$((n + 1)); done
    kill -9 "$program" 2>/dev/null || true
}
trap 'end "stopped by a signal"' INT TERM

echo "soak.sh: $minutes min on nats-server $version${over:+ over $over}, in $dir"
began=$(date +%s)
while kill -0 "$program" 2>/dev/null; do
    sleep 10
    now=$(date +%s)
    if [ -f "$dir/status" ]; then said=$(stat -f %m "$dir/status" 2>/dev/null || stat -c %Y "$dir/status"); else said=$began; fi
    [ $((now - said)) -lt "$SILENT" ] || { end "it has said nothing for $SILENT s"; break; }
    [ $((now - began)) -lt $((minutes * 60 + pause + 900)) ] || { end "it does not end by itself"; break; }
    kb=$(ps -o rss= -p "$program" 2>/dev/null || echo 0)
    [ "${kb:-0}" -lt "$MOST_KB" ] || { end "the program takes $kb KB"; break; }
    for p in $(servers); do
        kb=$(ps -o rss= -p "$p" 2>/dev/null || echo 0)
        [ "${kb:-0}" -lt "$MOST_SERVER_KB" ] || { end "server process $p takes $kb KB"; break 2; }
    done
    free=$(df -k "$dir" | awk 'NR == 2 { print $4 }')
    [ "$free" -gt "$LEAST_FREE_KB" ] || { end "the disk has $free KB left"; break; }
done
code=0; wait "$program" || code=$?
echo "$code" >"$dir/code"
for p in $(servers); do kill -9 "$p" 2>/dev/null || true; done
# What the servers stored is of no use afterwards, and large.
rm -rf "$dir"/server-*/js "$dir/running"
verdict "$dir" "$code" | tee "$dir/verdict"
grep -q "^GOOD$" "$dir/verdict"
}
main "$@"; exit
