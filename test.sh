#!/usr/bin/env bash
# test.sh — local test harness for the rTorrent-PS port (branch: port-0.16).
#
# Usage:
#   ./test.sh          automated checks: builds the flake, generates three
#                      fixture torrents, runs rtorrent in a tmux pane and
#                      asserts the ported features (needs tmux + python3)
#   ./test.sh play     interactive playground: isolated HOME with a feature
#                      rc and the same fixtures, then drops you into
#                      rtorrent in your own terminal (no tmux needed)
#
# Environment:
#   RTORRENT_BIN=/path   skip the nix build, use this binary instead
#   KEEP=1              keep the test directory after check mode
#
# Keys (both modes):  * collapse/expand · / sacrificial columns ·
#   F3 find (ui.find.term=g2) · % by-tracker view · Ctrl-c quit
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-check}"
[[ "$MODE" == "check" || "$MODE" == "play" ]] || { echo "usage: $0 [check|play]" >&2; exit 2; }

die() { echo "test.sh: $*" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rttest.XXXXXX")"
mkdir -p "$WORK"/{session,download,home}

# ---------- binary ----------
if [[ -n "${RTORRENT_BIN:-}" ]]; then
  RT="$RTORRENT_BIN"
  [[ -x "$RT" ]] || die "RTORRENT_BIN=$RTORRENT_BIN is not executable"
else
  command -v nix >/dev/null || die "nix not found — build with nix or set RTORRENT_BIN"
  if ! (cd "$REPO" && nix build --print-build-logs) >"$WORK/build.log" 2>&1; then
    tail -n 15 "$WORK/build.log" >&2
    die "nix build failed"
  fi
  RT="$REPO/result/bin/rtorrent"
  [[ -x "$RT" ]] || die "result/bin/rtorrent missing after build"
fi

# ---------- fixtures + rc ----------
# Three single-file torrents with fake announce domains (alpha.test,
# gamma.example); "Could not resolve hostname" in the status line is
# expected and irrelevant to the UI checks.
gen_fixtures() {
  command -v python3 >/dev/null || die "python3 not found (needed for fixtures)"
  python3 - "$1" <<'EOF'
import hashlib, os, sys

outdir = sys.argv[1]

def enc(v):
    if isinstance(v, int): return b"i" + str(v).encode() + b"e"
    if isinstance(v, bytes): return str(len(v)).encode() + b":" + v
    if isinstance(v, dict): return b"d" + b"".join(enc(k) + enc(v[k]) for k in sorted(v)) + b"e"
    raise TypeError(v)

fixtures = [
    (b"t-g1", b"http://alpha.test/announce"),
    (b"t-g2", b"http://gamma.example/announce"),
    (b"t-g3", b"http://alpha.test/announce"),
]

for name, announce in fixtures:
    data = name * 64
    info = {b"length": len(data), b"name": name, b"piece length": 32768,
            b"pieces": hashlib.sha1(data).digest()}
    t = enc({b"announce": announce, b"info": info, b"created by": b"rtorrent-ps-ch test.sh"})
    with open(os.path.join(outdir, name.decode() + ".torrent"), "wb") as f:
        f.write(t)
print("wrote 3 fixture torrents")
EOF
}

# $1: yes|no — include the print=$cmd= command-check schedules
gen_rc() {
  cat > "$WORK/home/.rtorrent.rc" <<'EOF'
trackers.alias.set_key = alpha.test,my-alpha
ui.find.term.set=g2
network.history.depth.set=60
# argument-less commands need the trailing '=' in command strings
schedule = nethist,0,1,"network.history.sample="
view.add = by-tracker
view.sort_current = by-tracker,"compare=++,d.tracker_domain=,d.name="
# ui.bind_key needs the UI, which does not exist yet at rc-parse time —
# schedule it as a one-shot (absolute=0 fires on the first post-UI tick).
schedule = bindpct,0,0,"ui.bind_key=download_list,%,ui.current_view.set=by-tracker"
EOF
  if [[ "$1" == "yes" ]]; then
    cat >> "$WORK/home/.rtorrent.rc" <<'EOF'
schedule = p1,1,0,"print=$ui.column.spec=900"
schedule = p2,2,0,"print=$ui.column.is_hidden=900"
schedule = p3,3,0,"print=\"$array.at={10,20,30},1\""
schedule = p4,4,0,"print=$convert.time_delta=3661"
schedule = p5,5,0,"print=$convert.magnitude=4200"
schedule = p6,6,0,"print=$system.colors.max="
schedule = p7,7,0,"print=$ui.column.hidden.list="
schedule = p8,8,0,"print=$ui.canvas_color="
schedule = c1,9,0,"print=$ui.color.title="
schedule = c2,10,0,"print=$ui.color.complete="
EOF
  fi
}

gen_fixtures "$WORK"

# ---------- play mode ----------
if [[ "$MODE" == "play" ]]; then
  gen_rc no
  cat <<EOF

rTorrent-PS port — interactive playground
  test dir : $WORK   (kept; remove later with: rm -rf "$WORK")
  torrents : t-g1..t-g3, fake trackers — hostname errors are expected
  keys     : * collapse/expand · / sacrificial columns · F3 find "g2"
             % by-tracker view · Ctrl-c quit
  starting rtorrent...

EOF
  cd "$WORK"
  sleep 1.5
  exec env -u XDG_CONFIG_HOME HOME="$WORK/home" "$RT" \
    -o session.path="$WORK/session" \
    -o directory.default="$WORK/download" \
    "$WORK"/t-g*.torrent
fi

# ---------- check mode ----------
command -v tmux >/dev/null || die "tmux not found (check mode needs it; try: $0 play)"

SESS="rtpsk-$$"
gen_rc yes

cleanup() {
  tmux kill-session -t "$SESS" 2>/dev/null || true
  [[ -n "${KEEP:-}" ]] || rm -rf "$WORK"
}
trap cleanup EXIT

tmux kill-session -t "$SESS" 2>/dev/null || true
cd "$WORK"   # pane CWD: data-file preallocation follows it
tmux new-session -d -s "$SESS" \
  "env -u XDG_CONFIG_HOME HOME=$WORK/home $RT -o session.path=$WORK/session -o directory.default=$WORK/download $WORK/t-g*.torrent" \
  || die "tmux new-session failed"
tmux resize-window -t "$SESS" -x 120 -y 24   # -x/-y on new-session are ignored here

PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
cap() { tmux capture-pane -p -t "$SESS" > "$WORK/pane.txt" 2>/dev/null || true; }
# chk <name> <ERE>            — pattern must appear
# no  <name> <ERE>           — pattern must NOT appear
# cnt <name> <ERE> <n>       — pattern must occur exactly n times
# ge  <name> <ERE> <min>     — pattern must occur at least min times
chk() { if grep -qE "$2" "$WORK/pane.txt"; then ok "$1"; else bad "$1"; fi; }
no()  { if grep -qE "$2" "$WORK/pane.txt"; then bad "$1"; else ok "$1"; fi; }
cnt() { local c; c=$(grep -oE "$2" "$WORK/pane.txt" | wc -l)
        if [[ "$c" == "$3" ]]; then ok "$1 ($c)"; else bad "$1 (got $c, want $3)"; fi; }
ge()  { local c; c=$(grep -oE "$2" "$WORK/pane.txt" | wc -l)
        if ((c >= $3)); then ok "$1 ($c)"; else bad "$1 (got $c, want >=$3)"; fi; }

echo "== phase 1: collapsed canvas (the port's default layout) =="
sleep 4; cap
chk "collapsed header marker"        "⇳"
chk "column header (Name)"           "Name"
chk "tracker alias label {my-alpha}" "\{my-alpha\}"
chk "human-readable size (0.2K)"     "0\.2K"
chk "sparkline rows (U/D)"           "^[UD] ⌈"

echo "== phase 1b: DOWN focuses the first item (no focus at startup) =="
tmux send-keys -t "$SESS" DOWN; sleep 1.5; cap
chk "focus marker on first row (t-g1)" "^> .*t-g1"

echo "== phase 2: '*' expands to the standard layout =="
tmux send-keys -t "$SESS" '*'; sleep 2.5; cap
no  "collapsed marker gone"          "⇳"
chk "expanded focus char (* row)"   "^\* "
chk "per-item info line (Rate:)"    "Rate:"

echo "== phase 3: '*' collapses again =="
tmux send-keys -t "$SESS" '*'; sleep 3.5; cap
chk "collapsed marker back"          "⇳"
ge  "sacrificial column ☢ visible"   "☢" 1

echo "== phase 4: command surface (p1-p8 + c1-c2 print schedules, fired t+1..t+10) =="
chk "p1 ui.column.spec=900"          "^\([0-9:]+\) 900:1C94/1:⣿"
chk "p2 ui.column.is_hidden=900"      "^\([0-9:]+\) 0[[:space:]]*$"
chk "p3 array.at={10,20,30},1"       "^\([0-9:]+\) 20[[:space:]]*$"
chk "p4 convert.time_delta=3661"     "^\([0-9:]+\) *57y[[:space:]]*$"
chk "p5 convert.magnitude=4200"      "^\([0-9:]+\) 4m[[:space:]]*$"
chk "p6 system.colors.max"           "^\([0-9:]+\) 256[[:space:]]*$"
chk "p8 ui.canvas_color"             "^\([0-9:]+\) C16/1"
chk "c1 PS color default (title)"   "^\([0-9:]+\) bold bright white on blue[[:space:]]*$"
chk "c2 PS color default (complete)" "^\([0-9:]+\) bright green[[:space:]]*$"

echo "== phase 5: '/' toggles sacrificial columns (both ways) =="
tmux send-keys -t "$SESS" '/'; sleep 1.5; cap
cnt "☢ hidden after /"                "☢" 0
tmux send-keys -t "$SESS" '/'; sleep 1.5; cap
ge  "☢ back after second /"          "☢" 1

echo "== phase 6: F3 jumps to the next find-term match =="
tmux send-keys -t "$SESS" F3; sleep 1.5; cap
chk "focus on t-g2 (ui.find.term=g2)" "^> .*t-g2"

echo "== phase 7: narrow terminal drops sacrificial columns =="
tmux resize-window -t "$SESS" -x 60 -y 24; sleep 1.5; cap
cnt "☢ gone at 60 cols"               "☢" 0
chk "⛁ (non-sacrificial) still shown" "⛁"
chk "header still rendered"           "⇳"
tmux resize-window -t "$SESS" -x 120 -y 24; sleep 1

echo "== phase 8: tiny terminal (80x8) stays alive =="
tmux resize-window -t "$SESS" -x 80 -y 8; sleep 1.5; cap
chk "statusbar rendered at 8 rows"   "Throttle|Rate"
tmux resize-window -t "$SESS" -x 120 -y 24; sleep 1

echo "== phase 9: '%' switches to the by-tracker view =="
tmux send-keys -t "$SESS" '%'; sleep 1.5; cap
chk "view switched"                   "\[View: by-tracker\]"
# sorted by tracker domain: alpha.test (t-g1,t-g3) before gamma.example (t-g2)
l1=$(grep -n "t-g1" "$WORK/pane.txt" | head -1 | cut -d: -f1)
l3=$(grep -n "t-g3" "$WORK/pane.txt" | head -1 | cut -d: -f1)
l2=$(grep -n "t-g2" "$WORK/pane.txt" | head -1 | cut -d: -f1)
if [[ -n "$l1" && -n "$l3" && -n "$l2" ]] && ((l1 < l3 && l3 < l2)); then
  ok "sorted by tracker domain (g1,g3 before g2)"
else
  bad "sorted by tracker domain (lines: g1=$l1 g3=$l3 g2=$l2)"
fi

echo "== final =="
if tmux has-session -t "$SESS" 2>/dev/null; then
  ok "rtorrent still running after all phases"
else
  bad "rtorrent died"
fi
cap
chk "statusbar present at end" "Throttle|Rate"

echo
echo "==============================="
echo " PASS: $PASS   FAIL: $FAIL"
[[ -z "${KEEP:-}" ]] || echo " test dir kept: $WORK"
[[ "$FAIL" -eq 0 ]] || exit 1