# rtorrent-ps-ch

> **Status: port complete, merged to `main`.** The rTorrent-PS features
> are ported onto rTorrent 0.16.32 (current stable upstream) — the patch
> series is applied and verified end-to-end. `main` is now the 0.16.32
> build (the drop-in replacement for the `lesterbangs/rtorrent-ps-ch`
> docker image); the finished 0.9.8-based build remains in `main`'s
> history.

## Install

Two deployment modes — pick one:

- **Container** (recommended for seeding boxes): the OCI image under a
  systemd user service (quadlet) — autostart at boot, self-healing,
  memory-capped. Procedure below; mechanism and quirks in *Quadlet
  service*.
- **Bare metal**: the flake's `rtorrent` binary under your own systemd
  unit — see *Running in production* (and *Usage* for a quick local run).

### Container — destination machine, start to finish

Prerequisites: `git`, nix with flakes, podman (rootless is fine; edge
cases — SELinux, sub-1024 ports — in *podman notes*).

**1. Get the image onto the box:**

```bash
git clone https://github.com/barstoolbluz/rtorrent-ps-ch
cd rtorrent-ps-ch
nix build .#dockerImage
podman load < result        # → localhost/rtorrent-ps-ch:0.16.32
```

**2. Decide the data.** A seeder's whole state lives in `~/rtorrent`
(`session/ start/ loaded/ work/`):

- *Carry over an existing volume:* stop the old seeder first (two
  rtorrents writing one session corrupt it), then
  `rsync -a oldbox:~/rtorrent/ ~/rtorrent/`, then **clear the inbox**
  (`rm -rf ~/rtorrent/start/*`) — those torrents are already in
  `session/`, and the watcher would retry them forever because
  `view.size` never rises for an already-loaded torrent. Session files
  from the old image load cleanly into 0.16.32 (verified end-to-end: a
  0.9.x-era session loads fully).
- *Fresh start:* skip this step; the entrypoint creates the layout on
  first start.

**3. Install:**

```bash
./install.sh        # idempotent — safe to re-run; pure no-op when unchanged
```

Installs the quadlet unit, enables linger (prints the sudo one-liner if
polkit blocks it), wires autostart, starts and verifies the service.
Confirm by hand:

```bash
systemctl --user is-active rt                          # active
ss -tln | grep ':56377 ' && ss -uln | grep ':56377 '   # TCP + UDP listeners
podman exec rt pgrep -c rtorrent                      # 1
```

**4. Run it.** systemd owns the container from here — never `podman stop
rt` (`Restart=always` resurrects it):

```bash
systemctl --user status rt       # health
systemctl --user restart rt      # apply unit/image changes
systemctl --user stop rt         # clean shutdown, session saved
journalctl --user -u rt -f       # logs
```

Day-to-day: drop `.torrent` files into `~/rtorrent/start/` — the
baked-in watcher loads them and files confirmed loads into `loaded/`.
Interactive control: `podman exec -it rt tmux attach -t rt` (detach:
`Ctrl-a d`).

**5. Let peers in:** forward **TCP and UDP 56377** on your router to this
machine. If nothing comes in, check CGNAT first — router WAN IP ≠ public
IP means no rule can help (outbound peers and DHT still work).

## Port status

Base: vanilla rTorrent 0.16.32 + libtorrent-rakshasa 0.16.32 (pinned by
commit SHA via `fetchgit`), builds clean under nixpkgs unstable (GCC 16,
OpenSSL 3.5, curl 8). Live key test passed: PgUp/PgDn/Home/End move the
download-list selection by a full page / to the ends.

### Already upstream in 0.16.x — no port needed

- **Navigation keymap**: PgUp/PgDn/Home/End bound by default in the
  download, file, transfer and tracker lists; `ui.keymap.style` (vi/emacs)
  plus a `navigation_key()` indirection for remapping.
- **A `ui.color.*` command set** (title, footer, focus, label, info, alarm,
  complete, seeding, stopped, queued, incomplete, leeching, odd, even)
  with `.set` variants and `Canvas::build_colors()`. (The port extends
  the same machinery with rTorrent-PS's full compiled-in scheme — the
  custom/progress and state/title/footer/label/info colors all default
  to PS's `PS_VARIABLE_COLOR` values, one-for-one; see below.)
- String commands (`string.contains`, `string.starts_with`, ...).
- **Throttle-speed display**: `ui.status.throttle.up.set`/`.down.set`,
  `retrieve_throttle_value` and the statusbar rendering (`[Throttle
  100(|50) / off KB] [Rate ...]`) all landed natively in 0.16.x —
  nothing to port.
- Security fixes: DHT DoS (0.16.32), assorted issues (0.16.29+), DHT IPv6.

### Ported from rTorrent-PS-CH

- [x] **`d.tracker_domain`** — domain of the download's "main" tracker
      (patch: `patches/0001-command-download-tracker-domain.patch`).
      Verified end-to-end: a `by-tracker` view with
      `view.sort_current = by-tracker,"compare=++,d.tracker_domain=,d.name="`
      sorts the list by tracker domain (upstream's `compare` command,
      merged into 0.16.x, handles the string fields). One fix beyond the
      faithful port: upstream rTorrent-PS only stripped `http(s)://`,
      collapsing every `udp://` tracker to the literal domain "udp"; this
      port strips `udp://` too. The production rc ships this view
      collapsed (so the canvas columns render for it) with `%`
      toggling between it and the main view.
- [x] **Canvas v2** — custom columns, collapsed views, PS colors (patch:
      `patches/0008-display-canvas-v2.patch`; the big one,
      `ui_pyroscope.cc` + `ui_pyroscope.h`). The download list becomes
      PS's column canvas: a `ui.column.render` method multi holds
      `sort:len[:Ccolordef]:title` column definitions whose values are
      command strings evaluated per row (the 17 PS default columns ship
      with the port: status flags ⚠, open/active ►, tied ⚓, ignore-commands
      ⚙, scrape ↺⤴⤵, traffic ↕, peers ℞, up/last-active ∆⋮⟲, uploaded Σ⇈,
      down/completion ∇◷, size ⛁, progress ⣿, ratio ☯, priority ✰,
      throttle ⊘, tagged ⚑). `?`-prefixed columns are *sacrificial* and
      dropped in narrow mode. Hiding/showing: `ui.column.hide/show` +
      `ui.column.is_hidden/hidden.list/sacrificial.list/spec`, plus
      `ui.canvas_color(.set)` (the color definition of the last rendered
      cell). Views collapse with `view.collapsed.toggle` — the port
      collapses every built-in view at startup, like PS. Keys: `*`
      toggles collapsed/expanded, `/` toggles the sacrificial columns,
      F3 = `ui.find.next`. Supporting commands ported with it:
      `array.at`, `convert.time_delta`, `convert.magnitude`,
      `d.message.alert`, `d.eta.seconds/time`, `d.tracker_scrape.*`,
      `system.colors.max/enabled/rgb`. Per-item decoration in the
      standard layout adds the right-aligned `{tracker alias}` label and
      the alarm marker (PS's fixed-position info-line recoloring is
      skipped — 0.16.32's info line differs and already shows
      ratio/[TI]/priority/throttle). Deviations: sparklines stay in the
      statusbar (not duplicated in the collapsed canvas); column 800 uses
      `d.size_bytes` (0.16.32 has no `d.selected_size_bytes`); `u8_chop`
      counts leading bytes instead of `std::mbrlen` (PS's version runs
      its pointer off the end of the string in the C locale).
- [x] **Footer sparklines** — `network.history.*` (patch:
      `patches/0007-display-network-sparklines.patch`). Two-line
      up/down rate graphs above the status line: `U ⌈max⌉⌊min⌋↨`
      headers (human_size units) plus a nine-level block-element
      meter, auto-scaled via `network.history.auto_scale`. Enable
      with `network.history.depth.set = 60` and a sampling schedule
      (`schedule = net_history,0,1,"network.history.sample"`); the
      statusbar grows to three lines while enabled.
- [x] **Item search** — `ui.find.*`, Ctrl-F (patch:
      `patches/0005-command-ui-find.patch`). Ctrl-F opens a "find"
      prompt; Enter jumps focus to the next download whose name matches
      (case-insensitive, wraps around; logs the PS not-found message on
      a miss). Note: in the default emacs keymap style ^F doubles as
      RT_KEY_RIGHT (detail view) — like upstream PS it gets repurposed
      for find; arrow-right still opens the detail view.
- [x] **Custom + progress colors** (`ui.color.custom1-9`,
      `ui.color.progress0-120`) — part of patch 0008: the `ColorKind`
      enum and `color_vars` table follow PS's numbering (system colors
      at 70+/90+ are dynamic markers resolved by the column renderer),
      and the progress colors ship with PS's defaults (`red` …
      `bold bright green`); the pre-existing colors keep their vanilla
      defaults. `ui.color.*.index` methods are registered for rc-file
      compatibility.
- [x] **`ui.bind_key`** — runtime key bindings (patch:
      `patches/0002-command-ui-bind-key.patch`). Verified end-to-end:
      `%` rebound to switch to the by-tracker view, rebinding an already
      bound key logs "Replaced key binding", and a four-digit octal
      definition (`0523` = PgUp) overrides the built-in binding. Like
      upstream PS it must be wrapped in `schedule` (see migration notes).
- [x] **`trackers.alias`** — friendly tracker names (patch:
      `patches/0003-command-trackers-alias.patch`). `trackers.alias.set_key`
      maps domains (as reported by `d.tracker_domain`) to aliases;
      `d.tracker_alias` returns the alias or falls back to the domain,
      so it sorts/filters interchangeably with `d.tracker_domain`.
      Verified end-to-end with a by-alias view over six fixture
      torrents.
- [x] **Human-readable sizes** (patch:
      `patches/0004-display-human-sizes.patch`). rTorrent-PS's
      `human_size()` formatter + `convert.human_size` command, applied
      to the download list (full and compact layouts), the detail-view
      status bar, peer-list rates and the info-tab memory/diskspace
      fields (via `convert.xb`, extended up to YB). Verified:
      `0.0K / 2.0G` rows, `1.5M`/`1.0G` command output.
- [x] **log.messages** — timestamped file output of UI-level log
      messages (patch: `patches/0006-core-log-messages.patch`).
      `log.messages = /path/to/file` appends every push_log message
      (`print=` output, UI notices, scheduled-command failures) with
      `YYYY-MM-DD HH:MM:SS` timestamps; an empty argument closes the
      file. 0.16.32's own `log.open_file` covers the libtorrent log
      groups (epoch-stamped) but not these UI-level messages, which
      otherwise only reach the UI log buffers — this fills the gap for
      daemonized runs.

### Migration notes from 0.9.x rcs

- `schedule2` is deprecated in 0.16.x (redirect to `schedule`, only
  registered with `-D`); rename `schedule2 = x,a,b,cmd` to
  `schedule = x,a,b,cmd` (same semantics).
- UI commands (`ui.bind_key`, `ui.current_view.set`, ...) run at rc-parse
  time, before the UI is initialized — a bare `ui.bind_key = ...` fails
  with "UI is not available." Wrap them in `schedule` so they execute
  from the event loop instead:
  `schedule = bind1,2,0,"ui.bind_key=download_list,%,ui.current_view.set=by-tracker"`
  (field 2 = seconds until first run, field 3 = repeat interval; `0` runs
  the command once).
- 0.9.x's `((cmd))` immediate substitution became a *deferred function
  reference* in 0.16.x; immediate substitution in command strings is the
  `$cmd=` prefix (e.g. `print=$convert.human_size=1536000`; the command
  expression after `$` must use the `name=args` form, trailing `=` for
  argument-less commands). Passing a `((...))` object to a command that
  stringifies its argument (like `print`) fails with "Invalid type".
- **Canvas v2 changes the default look**: every built-in view starts
  collapsed (PS behavior), and `*`, `/` and F3 are bound in the
  download list. To start expanded instead, add
  `schedule = ps_expand,0,0,"view.collapsed.toggle="` to your rc, or
  unbind the keys with `ui.bind_key = download_list,*,...`. Column
  definitions live in the `ui.column.render` method multi
  (`method.set_key = ui.column.render, "1000:5C73/5: eta",((d.eta.time))`
  adds one; `ui.column.hide/show` toggles by index).
- `-n` means "don't load rtorrent.rc" (it does not mean "no daemon";
  0.16.x runs in the foreground anyway).

Porting method: each feature lands as a patch under `patches/` applied to
the pinned sources, one build + smoke test at a time.

## Usage

```bash
./bootstrap.sh          # build + symlink ~/.local/bin/rtorrent, then run
nix run .#              # same, straight from the flake
nix develop            # dev shell: rtorrent + test deps (tmux/python3)
                       # + C++ toolchain against the pinned libtorrent
```

rTorrent reads `~/.rtorrent.rc`; session/download state from the 0.9.x
docker image carries over (resume files are 0.9.x/0.16.x compatible).

The compiled-in color defaults match rTorrent-PS out of the box. For the
fuller 256-color look (odd/even row backgrounds, numeric progress
colors, `custom9`), append the bundled example scheme to your rc —
0.16.x has no rc `include` directive:

```bash
cat examples/color_scheme256.rc >> ~/.rtorrent.rc
```

## Running in production

The flake builds a self-contained binary — no docker image needed.
The shipped `rtorrent.rc` defaults to daemon mode OFF (the PS canvas
UI runs in your terminal). Headless runs (systemd, no tty) need daemon
mode on — without it rtorrent starts the curses UI at launch and dies
without a terminal:

    system.daemon.set=true

**Trap:** the classic bare `system.daemon=true` form is a silent no-op
for VAR commands in 0.16.x — the `.set` suffix is required (verified:
the bare form reads back 0, `.set` reads back 1).

With daemon mode on there is no curses and no stdin polling, so the
process runs fine under systemd with plain `/dev/null` stdio. SIGINT
and SIGTERM both shut down cleanly.

```ini
# one-time: install into a profile so the build is kept out of the GC
# (as the service user, e.g. sudo -u rtorrent nix profile install ...)
# /etc/systemd/system/rtorrent.service
[Unit]
Description=rTorrent (rtorrent-ps-ch port)
After=network-online.target
Wants=network-online.target

[Service]
User=rtorrent
ExecStartPre=/bin/mkdir -p /srv/rtorrent/session
ExecStart=/var/lib/rtorrent/.nix-profile/bin/rtorrent \
  -o system.daemon.set=true \
  -o session.path=/srv/rtorrent/session \
  -o directory.default=/srv/rtorrent/download \
  -o network.listen.port.range.set=6895-6895
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/srv/rtorrent

[Install]
WantedBy=multi-user.target
```

Or put `system.daemon.set=true` (plus any other settings) in the
service user's `~/.rtorrent.rc` and drop the `-o` flags (a ready-made
production rc ships at the repo root — `rtorrent.rc`). Remote control
in 0.16.x is via SCGI (`network.scgi.open_port` /
`network.scgi.open_local`; there are no XML-RPC server commands in
0.16.32). Remember: the session directory must exist before the first
run (`mkdir -p`).

### Watching the inbox

`watch-inbox.py` polls `~/rtorrent/start` for new `.torrent` files and
loads them into the running rtorrent over its SCGI unix socket
(`network.scgi.open_local` in `rtorrent.rc`; 0.16.x SCGI speaks
JSON-RPC/XML-RPC only — the old command-string interface is gone).

`load.start` is asynchronous — it returns success before the bencode
is parsed — so the watcher *verifies* each load by polling
`view.size` until the count increases. Confirmed files move to
`~/rtorrent/loaded/` (timestamped on name collision); anything that
can't be confirmed (corrupt torrent, rtorrent down) stays in the
inbox and retries on the next sweep.

    ./watch-inbox.py --once     # single sweep
    ./watch-inbox.py           # daemon loop (5s interval)
    # flags: --inbox --scgi --loaded --view --interval --settle
    #        --verify-timeout --remote-inbox
    #        (defaults match rtorrent.rc)

The OCI image runs this watcher itself (baked in — see "OCI image"), so
for the container there is nothing to set up here. For a *host-side*
watcher against the container's rtorrent, map the inbox — rtorrent only
sees container-side paths, so `load.start` needs:

    ./watch-inbox.py --remote-inbox /root/rtorrent/start

```ini
# systemd unit (paths assume the rtorrent.rc defaults; adjust if you
# run the -o-flag variant of the rtorrent unit above)
[Unit]
Description=rtorrent inbox watcher
After=rtorrent.service
Requires=rtorrent.service

[Service]
User=rtorrent
ExecStart=/srv/rtorrent-ps-ch/watch-inbox.py
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/home/rtorrent/rtorrent

[Install]
WantedBy=multi-user.target
```

## OCI image

`nix build .#dockerImage` produces a self-contained docker-archive
tarball. Load it with docker or podman and run:

```bash
nix build .#dockerImage
podman load < result        # → localhost/rtorrent-ps-ch:0.16.32

mkdir -p ~/rtorrent/{session,start,loaded,work}
podman run -d --name rt -p 56377:56377 -p 56377:56377/udp \
    -v ~/rtorrent:/root/rtorrent localhost/rtorrent-ps-ch:0.16.32

podman exec -it rt tmux attach -t rt    # interact (byobu status bar included)
# detach: Ctrl-a d — rtorrent keeps seeding; reattach anytime
podman stop rt                          # session saved, exit 0
```

rtorrent runs in a **detached tmux session inside the container**,
launched through **byobu** (status bar + F-key bindings: F1 help, F2
new window, F3 previous window; byobu moves the prefix to `Ctrl-a`,
with `F12` as an alternate prefix). That gives interactive control
*and* survival across client disconnects — a plain `podman run -it`
would SIGHUP rtorrent the moment the terminal goes away, which is
fatal for a seeder. The entrypoint creates the `session/start/loaded/
work` layout the rc expects, and on `stop` forwards SIGTERM to
rtorrent and waits for the session save before exiting (exit 0).

On startup the entrypoint also clears a stale `session/rtorrent.lock`:
rtorrent's own stale-detection matches on *hostname*, which changes on
every container start, so a lock left by a force-killed (`podman rm -f`)
or crashed container would otherwise block every restart. A clean
`podman stop` releases the lock itself, so this only matters after `rm
-f` or a crash — and the session data in the volume is never touched.

The container is **fully self-contained**: `watch-inbox.py` and a
stdlib-only python3 are baked into the image, and the entrypoint runs
the watcher as a background process. Drop `.torrent` files into
`~/rtorrent/start/` and they load automatically — confirmed loads move
to `loaded/`, and the watcher's log is at `~/rtorrent/watch-inbox.log`
inside the volume. No host-side process needed. (The SCGI socket is in
the volume too, so host tooling can still drive rtorrent directly —
`--remote-inbox` maps host paths for that case.)

Two image `Env` entries are load-bearing (both verified empirically;
see the comments in docker.nix):

- `BYOBU_TERM=tmux-256color` — byobu's tmux profile does
  `set -g default-terminal "$BYOBU_TERM"`, and the launcher only
  computes it when unset; with no TTY to probe it falls back to
  `screen` (8 colors), and rtorrent refuses to start — its
  `bold bright red` color definition is index 9 ≥ 8.
- `LANG=C.UTF-8` — without a UTF-8 locale the tmux server mangles the
  canvas's multibyte glyphs (`⇳ ⚠ ► …` render as `~`).

### podman notes

- Ownership: under rootless podman the container's uid 0 maps to your
  host uid, so files rtorrent writes into the bind mount are owned by
  you — no chown needed. (Root-owned files only appear under rootful
  podman/docker.)
- Ports: 56377 is unprivileged, so `-p 56377:56377` works as-is under
  rootless; a port below 1024 needs
  `sysctl net.ipv4.ip_unprivileged_port_start` (and the image's
  `ExposedPorts` adjusted to match).
- SELinux: not needed on non-SELinux systems. On an enforcing host
  (Fedora/RHEL), label the mount (`-v ~/rtorrent:/root/rtorrent:z`, or
  `:Z` for private) or rtorrent cannot write into it.
- The artifact is a plain docker-archive: `docker load` / `podman load`
  both accept it; the short name needs the `localhost/` prefix unless
  your registries.conf maps it.

### Quadlet service — boot survival & other machines

`quadlet/rt.container` + `install.sh` run the container as a systemd user
service via quadlet: autostart at boot (linger), `Restart=always` (15 s)
self-heals rtorrent exits, `MemoryMax=2G` keeps a rogue process inside its
cgroup, and **TCP and UDP** 56377 are both published (DHT inbound included).
The full destination-machine procedure is in *Install* above.

Notes: `systemctl enable` refuses generator-produced units on current
systemd, so install.sh wires `default.target` through a wants-symlink into
`/run/user/$UID/systemd/generator/` instead. Linger is enabled
automatically when polkit allows; otherwise the script prints the sudo
one-liner. Data stays in `~/rtorrent` — rsync it to a new machine to seed
the same torrents (the entrypoint recreates the directory layout itself).

## Testing

```bash
./test.sh          # automated checks (needs tmux + python3): builds the
                   # flake, generates three fixture torrents, runs rtorrent
                   # in a tmux pane and asserts the ported features
./test.sh play     # interactive playground: isolated HOME with a feature
                   # rc + fixtures, then drops you into rtorrent (no tmux)
```

`test.sh` covers the collapsed canvas (header glyphs, `{tracker alias}`
labels, human-readable sizes, sparklines), `*` collapse/expand, `/`
sacrificial-column toggle, F3 find, the new command surface
(`ui.column.*`, `convert.time_delta`, `convert.magnitude`,
`system.colors.max`, `ui.canvas_color`), narrow/tiny-terminal behavior,
and the by-tracker view. `RTORRENT_BIN=/path` skips the build; `KEEP=1`
keeps the test directory.