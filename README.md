# rtorrent-ps-ch

> **Branch `port-0.16` (in progress):** porting the rTorrent-PS features
> onto rTorrent 0.16.32 (current stable upstream). The `main` branch holds
> the finished 0.9.8-based build — the drop-in replacement for the
> `lesterbangs/rtorrent-ps-ch` docker image.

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
  with `.set` variants and `Canvas::build_colors()`.
- String commands (`string.contains`, `string.starts_with`, ...).
- Security fixes: DHT DoS (0.16.32), assorted issues (0.16.29+), DHT IPv6.

### Still to port from rTorrent-PS-CH

- [ ] Canvas v2: responsive custom columns (`ui.column.render/hide/show`,
      `ui.canvas_color`, collapsed views) — the big one (`ui_pyroscope.cc`)
- [ ] Footer sparklines (`network.history.*`, braille rate graphs)
- [ ] Item search (`ui.find.*`, Ctrl-F)
- [ ] Custom + progress colors (`ui.color.custom1-9`, `ui.color.progress0-120`)
- [ ] Small features: log timestamps, human-readable sizes, throttle-speed
      display, tracker aliases, `convert.human_size`, ...

Porting method: each feature lands as a patch under `patches/` applied to
the pinned sources, one build + smoke test at a time.

## Usage (once the port lands)

```bash
./bootstrap.sh          # build + symlink ~/.local/bin/rtorrent, then run
nix run .#              # same, straight from the flake
```

rTorrent reads `~/.rtorrent.rc`; session/download state from the 0.9.x
docker image carries over (resume files are 0.9.x/0.16.x compatible).