#!/usr/bin/env bash
# Build rTorrent-PS-CH, expose it as ~/.local/bin/rtorrent, and run it.
#
# Everything after the bootstrap flags (or after `--`) is passed to
# rtorrent unchanged, e.g.:
#
#   ./bootstrap.sh                 # build + run interactively
#   ./bootstrap.sh -- -o session.path=/srv/rt/session
#
# Note: rTorrent 0.16.x has no daemonize flag (-D enables deprecated
# commands instead). Headless runs use `system.daemon.set=true` in the
# rc — see README.md ("Running in production").
#
# rTorrent reads ~/.rtorrent.rc; see README.md for migrating from the
# docker image.
#
# Prerequisites: Nix with flakes enabled.

set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: bootstrap.sh [--help] [-- rtorrent-args...]

Builds the flake, symlinks the binary to ~/.local/bin/rtorrent, then runs
rtorrent. With no args it runs interactively; with args it passes them
through (use `--` to be explicit). rtorrent's own -h works as usual.
USAGE
}

dir="$(cd "$(dirname "$0")" && pwd)"

passthrough=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h)
            usage
            exit 0
            ;;
        --)
            shift
            passthrough+=("$@")
            break
            ;;
        *)
            passthrough+=("$1")
            shift
            ;;
    esac
done

nix build "$dir" --print-build-logs

mkdir -p "$HOME/.local/bin"
ln -sfn "$dir/result/bin/rtorrent" "$HOME/.local/bin/rtorrent"
echo "rtorrent: $HOME/.local/bin/rtorrent -> $(readlink -f "$dir/result/bin/rtorrent")"

if [[ ${#passthrough[@]} -gt 0 ]]; then
    exec "$dir/result/bin/rtorrent" "${passthrough[@]}"
fi

# No args: run interactively only when we have a TTY; otherwise the
# symlink alone was the point.
if [[ -t 0 && -t 1 ]]; then
    exec "$dir/result/bin/rtorrent"
fi