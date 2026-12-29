#!/bin/sh
# nats.sh — the nats-server binaries the live tests run. Prints the path of one, downloading it first when it is not
# there. Each release's archive is pinned by the SHA-256 its own SHA256SUMS published, so nothing else is ever run.
#
#   tools/nats.sh [version]     2.15.4 unless given; `tools/nats.sh versions` lists them, newest first
#
# They are kept in $NATSTEST_CACHE, or out/nats-server (which git ignores).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VERSIONS="2.15.4 2.14.11 2.12.15 2.11.17"
version=${1:-2.15.4}
if [ "$version" = versions ]; then echo "$VERSIONS"; exit 0; fi

os=$(uname -s | tr '[:upper:]' '[:lower:]')
arch=$(uname -m)
case "$arch" in x86_64) arch=amd64 ;; aarch64) arch=arm64 ;; esac

case "$version-$os-$arch" in
2.15.4-darwin-amd64) want=1242c2f024a838cc4fe3f36150cf02322df8142e718e5e6b801941d0285fd6c4 ;;
2.15.4-darwin-arm64) want=d66e8400b8451259f3908b7098e3df59942de32266503c71ae04132b381de783 ;;
2.15.4-linux-amd64) want=f18e89a0646174fef4eae3ba9f6e8bec96f277657f089f1c2e6b51d3f37b9d85 ;;
2.15.4-linux-arm64) want=8ce448e40add804c5ed7be3fffe6d0e821d62afe4206c3241dad5c1266434d93 ;;
2.14.11-darwin-amd64) want=306a2889f298f3d9e3b1dc5350c90d392f1d444cd729f341c3d799b93ad9045a ;;
2.14.11-darwin-arm64) want=708b837a66977311117f3227abbecc586bfd60490b1d76036fa19b46525d3544 ;;
2.14.11-linux-amd64) want=8f3a687c2bce0c5fb24755ed8ba2538dce7ac55b8d2076749da2660599abe883 ;;
2.14.11-linux-arm64) want=c85b76fab00e8b11471bfed1ad4456ad049977154078ffa7fb6d2c3fb9fe9087 ;;
2.12.15-darwin-amd64) want=1b3e7bfb3cf6d11d2083128d68c53499984922b3f6c33cb6a4b9ee325977eadf ;;
2.12.15-darwin-arm64) want=916ca2c7ca57ae3238c740f2bb7dcfdcc46d0ddc4b0a6c8e80983d8af9c43c3a ;;
2.12.15-linux-amd64) want=58ab8131f819263897e2fc38e503e1b755b63bcafeecc7d12582487df48ca15e ;;
2.12.15-linux-arm64) want=b724db99fefbf8f5c808baa82819ee50350aee9734017e4a478f7e545cef3ab6 ;;
2.11.17-darwin-amd64) want=17511c7bad18aa6b911d83f8907f5fc371369eec30bd9b16d3fba0100d54518c ;;
2.11.17-darwin-arm64) want=e17d11c5e9cb0824e003013304ba3d96ca24adbff9998084c746869c0347be9b ;;
2.11.17-linux-amd64) want=ad608dd0ea8bbfa58c40e3b8f58ed67478eec26166ec49c502db8d17589b51b5 ;;
2.11.17-linux-arm64) want=d21df24f262f34f8bf6d1f0bca557c08429e433fd9f60f6983105539ae517feb ;;
*) echo "nats.sh: no pinned nats-server $version for $os-$arch" >&2; exit 1 ;;
esac

dir=${NATSTEST_CACHE:-$ROOT/out/nats-server}/$version
if [ ! -x "$dir/nats-server" ]; then
    name=nats-server-v$version-$os-$arch
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --retry 3 -o "$tmp/a.tar.gz" "https://github.com/nats-io/nats-server/releases/download/v$version/$name.tar.gz"
    if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum "$tmp/a.tar.gz"); else got=$(shasum -a 256 "$tmp/a.tar.gz"); fi
    got=${got%% *}
    [ "$got" = "$want" ] || { echo "nats.sh: $name.tar.gz is $got, not $want: refused" >&2; exit 1; }
    mkdir "$tmp/x" && tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" "$name/nats-server"
    mkdir -p "$dir"
    # Into place in one step, so that two scripts at once never run a half-written file.
    mv "$tmp/x/$name/nats-server" "$dir/nats-server.$$" && mv "$dir/nats-server.$$" "$dir/nats-server"
fi
echo "$dir/nats-server"
