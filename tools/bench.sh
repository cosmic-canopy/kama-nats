#!/bin/sh
# bench.sh — how fast this client is beside nats.go, on one machine: bench/ and `nats bench` of the official CLI, in turn against
# the same server. By hand only; it takes about a minute, and the machine should have nothing else to do.
#
#   tools/bench.sh [--rounds N] [--server VERSION] [--tls] [--rust] [--also PROGRAM] [measurement…]
#
# 3 rounds, on 2.15.4, of core-pub, core-sub, request, js-one, js-batch, js-window and js-read. There are kv-put, kv-get, object-put and
# object-get too (bench/src/main.kama says what each does), and nats.go has no part in the objects and in js-window. BENCH_SIZE (128 bytes),
# BENCH_BATCH (500), BENCH_CLIENTS (1; a connection for each in nats.go's) and BENCH_MSGS change what is measured. --also has another build of
# bench/ take its turn, such as one from before a change.
#
# --rust has async-nats take its turn, the official client for Rust, by bench/rust: once on tokio's usual runtime, with a thread for each core,
# and once on one thread (`async-nats1`). It has no part in the keys, the objects and TLS. `cargo` is $CARGO or the PATH's.
#
# It prints the median of the rounds: messages a second, the microseconds that one call takes in the middle and that one in a hundred
# exceeds (of 500 messages in js-batch), processor time, and the most memory.
#
# `kama` is $KAMA or the PATH's. The CLI is downloaded once, into out/nats-cli.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
KAMA=${KAMA:-kama}
CLI_VERSION=0.5.2

# The CLI's program, pinned by the SHA-256 its release published.
cli() {
    os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
    case "$arch" in x86_64) arch=amd64 ;; aarch64) arch=arm64 ;; esac
    case "$os-$arch" in
    darwin-amd64) want=a42870bd0a6cf6519b7fc62fbb48f158672131698218fdd6ab90bd7ac9dc9154 ;;
    darwin-arm64) want=90a38da1afe0927635c0dd3b61be915dd85cf1b31cf6ff4ea27281b2a60e0435 ;;
    linux-amd64) want=9dddf92072bba154c11a08165718fb6ee42af1f25ce4f1bb284d2fc141abcff2 ;;
    linux-arm64) want=7ecb342d66e67eb236d634cd8e9741ab69c53063dc0020e7e4cde05669533404 ;;
    *) echo "bench.sh: no pinned CLI for $os-$arch" >&2; exit 1 ;;
    esac
    dir=$ROOT/out/nats-cli/$CLI_VERSION
    if [ ! -x "$dir/nats" ]; then
        name=nats-$CLI_VERSION-$os-$arch
        tmp=$(mktemp -d)
        curl -fsSL --retry 3 -o "$tmp/a.zip" "https://github.com/nats-io/natscli/releases/download/v$CLI_VERSION/$name.zip"
        if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum "$tmp/a.zip"); else got=$(shasum -a 256 "$tmp/a.zip"); fi
        [ "${got%% *}" = "$want" ] || { echo "bench.sh: $name.zip is ${got%% *}, not $want: refused" >&2; rm -rf "$tmp"; exit 1; }
        unzip -q "$tmp/a.zip" -d "$tmp/x"
        mkdir -p "$dir"; mv "$tmp/x/$name/nats" "$dir/nats"; rm -rf "$tmp"
    fi
    echo "$dir/nats"
}

if [ -z "${BENCH_INSIDE:-}" ]; then
    rounds=3; version=2.15.4; also=""; tls=""; rust=""
    while [ $# -gt 0 ]; do
        case "$1" in
        --rounds) rounds=${2:?}; shift 2 ;;
        --server) version=${2:?}; shift 2 ;;
        --also) also=${2:?}; shift 2 ;;
        --tls) tls=--tls; shift ;;
        --rust) rust=1; shift ;;
        -*) echo "bench.sh: unknown option $1" >&2; exit 2 ;;
        *) break ;;
        esac
    done
    [ $# -gt 0 ] || set -- core-pub core-sub request js-one js-batch js-window js-read
    out=$ROOT/out/bench; mkdir -p "$out"
    "$KAMA" pkg install "$ROOT/bench/kama.json" >/dev/null
    "$KAMA" build "$ROOT/bench/kama.json" --release -o "$out/bench" >"$out/build.log" 2>&1 || { cat "$out/build.log" >&2; exit 1; }
    if [ -n "$rust" ]; then
        [ -z "$tls" ] || { echo "bench.sh: bench/rust has no TLS" >&2; exit 2; }
        "${CARGO:-cargo}" build --release --locked --manifest-path "$ROOT/bench/rust/Cargo.toml" --target-dir "$out/rust" >"$out/build.log" 2>&1 || { cat "$out/build.log" >&2; exit 1; }
        rust=$out/rust/release/bench-async-nats
    fi
    BENCH_INSIDE=$(cli); export BENCH_INSIDE
    BENCH_RUST=$rust; export BENCH_RUST
    BENCH_ROUNDS=$rounds BENCH_ALSO=$also exec "$ROOT/tools/with-server.sh" --server "$version" $tls "$0" "$@"
fi

# From here on there is a server, at NATS_URL.
out=$ROOT/out/bench
nats=$BENCH_INSIDE
given=${BENCH_MSGS:-}; size=${BENCH_SIZE:-128}; batch=${BENCH_BATCH:-500}; clients=${BENCH_CLIENTS:-1}
rm -rf "$out/home" "$out/results"; mkdir -p "$out/home"; : >"$out/results"
if [ -n "${NATS_TLS_URL:-}" ]; then
    # The login is in the URL, for both.
    NATS_URL=tls://app:secret@${NATS_TLS_URL#tls://}; BENCH_CERTS=$ROOT/out/test-certs
    NATS_CA=$BENCH_CERTS/ca.crt; NATS_CERT=$BENCH_CERTS/client.crt; NATS_KEY=$BENCH_CERTS/client.key
    export NATS_URL BENCH_CERTS NATS_CA NATS_CERT NATS_KEY
fi

# The CLI, with none of the user's own settings.
theirs() { env HOME="$out/home" XDG_CONFIG_HOME="$out/home" "$nats" "$@"; }
quietly() { theirs "$@" >"$out/setup.log" 2>&1 || { cat "$out/setup.log" >&2; exit 1; }; }

case "$(uname -s)" in Darwin) timed="/usr/bin/time -l" ;; *) timed="/usr/bin/time -v" ;; esac
# timed WHO command… — its output into $out/WHO.out, and what it used into $out/WHO.use
timed() { who=$1; shift; env HOME="$out/home" XDG_CONFIG_HOME="$out/home" $timed "$@" >"$out/$who.out" 2>"$out/$who.use" || { echo "bench.sh: $who failed" >&2; cat "$out/$who.out" "$out/$who.use" >&2; exit 1; }; }

# How `nats bench` is told to do the same; nothing when it has no such thing.
same() {
    more="--msgs=$msgs --size=$size --clients=$clients --no-progress"
    case "$1" in
    core-pub) echo "pub plain.x $more" ;;
    core-sub) echo "sub plain.x $more" ;;
    request) echo "service request plain.x $more" ;;
    js-one) echo "js pub sync bench.x --stream=BENCH $more" ;;
    js-batch) echo "js pub async bench.x --stream=BENCH --batch=$batch $more" ;;
    js-read) echo "js consume --stream=BENCH --acks=explicit $more" ;;
    kv-put) echo "kv put --bucket=bench $more" ;;
    kv-get) echo "kv get --bucket=bench $more" ;;
    esac
}

# one WHO WHAT command… — measure once, and write it down: what who rate middle slow cpu memory
one() {
    who=$1; what=$2; shift 2
    case "$what" in
    js-read) theirs consumer rm BENCH bench -f >/dev/null 2>&1 || true; theirs consumer rm BENCH nats-bench -f >/dev/null 2>&1 || true ;;
    js-*)
        quietly stream purge BENCH -f
        # It says that it is done while the server still deletes the files, which delays what comes next when they are large. With small ones a
        # pause does more harm: the processor falls asleep.
        if [ $((size * msgs)) -gt 500000000 ]; then sleep 0.3; fi ;;
    esac
    if [ "$what" = core-sub ]; then
        timed "$who" "$@" & reader=$!
        sleep 0.4
        quietly bench pub plain.x --msgs=$msgs --size=$size --no-progress
        wait $reader || exit 1
    else
        timed "$who" "$@"
    fi
    awk -v what="$what" -v who="$who" '
        { gsub(",", "") }
        FNR == NR && /msgs\/sec/ { if (match($0, /[0-9]+ msgs\/sec/)) rate = substr($0, RSTART) + 0; if (match($0, /P50: [0-9.]+/)) middle = substr($0, RSTART + 5) + 0; if (match($0, /P99: [0-9.]+/)) slow = substr($0, RSTART + 5) + 0 }
        FNR == NR && NF == 3 && /^[0-9. ]+$/ { rate = $1; middle = $2; slow = $3 }
        FNR == NR { next }
        / real .* user .* sys/ { cpu = $3 + $5 }
        /maximum resident set size/ { memory = $1 / 1048576 }
        /User time|System time/ { cpu += $NF }
        /Maximum resident set size/ { memory = $NF / 1024 }
        END { printf "%s %s %d %.1f %.1f %.2f %.0f\n", what, who, rate, middle, slow, cpu, memory }' "$out/$who.out" "$out/$who.use" >>"$out/results"
}

quietly stream add BENCH --subjects=bench.x --storage=file --max-bytes=2GB --defaults
quietly kv add bench
quietly object add bench
responder=""
trap '[ -z "$responder" ] || kill "$responder" 2>/dev/null || true' EXIT

for what in "$@"; do
    case "$what" in core-*) msgs=3000000 ;; request | js-one | kv-*) msgs=20000 ;; js-*) msgs=300000 ;; object-*) msgs=50 ;; *) echo "bench.sh: no measurement $what" >&2; exit 2 ;; esac
    msgs=${given:-$msgs}
    BENCH_WHAT=$what BENCH_MSGS=$msgs BENCH_SIZE=$size BENCH_BATCH=$batch BENCH_CLIENTS=$clients; export BENCH_WHAT BENCH_MSGS BENCH_SIZE BENCH_BATCH BENCH_CLIENTS
    if [ "$what" = request ]; then
        env HOME="$out/home" XDG_CONFIG_HOME="$out/home" "$nats" bench service serve plain.x --size=$size --no-progress >/dev/null 2>&1 & responder=$!
        sleep 0.5
    fi
    if [ "$what" = js-read ]; then quietly stream purge BENCH -f; quietly bench js pub async bench.x --stream=BENCH --batch=$batch --msgs=$msgs --size=$size --no-progress; fi
    round=0
    while [ $round -lt "$BENCH_ROUNDS" ]; do
        command=$(same "$what")
        [ -z "$command" ] || one nats.go "$what" "$nats" bench $command
        one ours "$what" "$out/bench"
        [ -z "$BENCH_ALSO" ] || one also "$what" "$BENCH_ALSO"
        case "$BENCH_RUST $what" in " "* | *" kv-"* | *" object-"*) ;; *) one async-nats "$what" "$BENCH_RUST"; (BENCH_THREADS=1; export BENCH_THREADS; one async-nats1 "$what" "$BENCH_RUST") ;; esac
        round=$((round + 1))
    done
    if [ -n "$responder" ]; then kill "$responder" 2>/dev/null || true; wait "$responder" 2>/dev/null || true; responder=""; fi
done

awk '
    function median(k, col,   i, j, t, v) {
        for (i = 1; i <= n[k]; i++) v[i] = cell[k, i, col]
        for (i = 2; i <= n[k]; i++) { t = v[i]; for (j = i - 1; j > 0 && v[j] > t; j--) v[j + 1] = v[j]; v[j + 1] = t }
        return v[int((n[k] + 1) / 2)]
    }
    BEGIN { printf "%-11s %-11s %12s %10s %10s %8s %7s\n", "", "", "messages/s", "middle us", "slow us", "cpu s", "MB" }
    { k = $1 " " $2; if (!(k in n)) order[++keys] = k; n[k]++; for (c = 3; c <= 7; c++) cell[k, n[k], c] = $c }
    END { for (i = 1; i <= keys; i++) { k = order[i]; split(k, w, " "); printf "%-11s %-11s %12d %10.1f %10.1f %8.2f %7d\n", w[1], w[2], median(k, 3), median(k, 4), median(k, 5), median(k, 6), median(k, 7) } }' "$out/results"
