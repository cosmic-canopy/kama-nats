#!/bin/sh
# with-server.sh — run a command with nats-servers of its own.
#
#   tools/with-server.sh [--server VERSION] [--tls] command [argument…]
#
# NATS_URL is a server with JetStream on, and NATS_WS_URL its port for WebSocket. With --tls, NATS_TLS_URL is a second one, with JetStream too, that takes only TLS, wants a client
# certificate (out/test-certs) and the login app/secret. Both listen on free ports of 127.0.0.1, keep what they store in a
# temporary directory, and are stopped when the command ends.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=2.15.4; tls=0
while :; do
    case "${1:-}" in
        --server) version=${2:?--server needs a version}; shift 2 ;;
        --tls) tls=1; shift ;;
        *) break ;;
    esac
done
[ $# -gt 0 ] || { echo "with-server.sh: no command" >&2; exit 2; }
server=$("$ROOT/tools/nats.sh" "$version")
dir=$(mktemp -d)
pids=""
stop() { for p in $pids; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done; rm -rf "$dir"; }
trap stop EXIT
trap 'exit 130' INT TERM

# start NAME argument… — sets `port` to where it listens.
start() {
    name=$1; shift
    mkdir "$dir/$name"
    "$server" -a 127.0.0.1 -p -1 --ports_file_dir "$dir/$name" -l "$dir/$name/log" "$@" & pids="$pids $!"
    n=0
    while :; do
        port=$(cat "$dir/$name"/*.ports 2>/dev/null | tr -d ' \n\t' | sed -n 's/.*"nats":\["[a-z]*:\/\/[^"]*:\([0-9]*\)".*/\1/p')
        [ -z "$port" ] || return 0
        n=$((n + 1)); [ "$n" -lt 100 ] || { echo "with-server.sh: the $name server did not start" >&2; cat "$dir/$name/log" >&2; exit 1; }
        sleep 0.1
    done
}

echo 'websocket { listen: "127.0.0.1:-1", no_tls: true }' >"$dir/plain.conf"
start plain -c "$dir/plain.conf" -js -sd "$dir/js"
NATS_URL=nats://127.0.0.1:$port; export NATS_URL
NATS_WS_URL=$(sed -n 's/.*"websocket":\["\([^"]*\)".*/\1/p' "$dir/plain"/*.ports); export NATS_WS_URL
[ -n "$NATS_WS_URL" ] || { echo "with-server.sh: the server has no port for WebSocket" >&2; exit 1; }
if [ "$tls" = 1 ]; then
    "$ROOT/tools/gen-test-certs.sh" >/dev/null
    certs=$ROOT/out/test-certs
    start tls -js -sd "$dir/js-tls" --user app --pass secret --tlsverify --tlscert "$certs/server.crt" --tlskey "$certs/server.key" --tlscacert "$certs/ca.crt"
    NATS_TLS_URL=tls://localhost:$port; export NATS_TLS_URL
fi
"$@"
