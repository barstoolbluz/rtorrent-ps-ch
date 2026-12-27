# rtorrent-ps-ch

rTorrent with the rTorrent-PS-CH UI — the canvas v2, colours, braille
glyphs, collapsible rows and footer sparklines — built as a Nix flake
instead of the `docker.io/lesterbangs/rtorrent-ps-ch` Ubuntu 22.04 image.

## What this is

- **rTorrent-PS-CH 1.8.3** = rTorrent 0.9.8 + libtorrent-rakshasa 0.13.8
  with the rTorrent-PS patch set, from
  [`chros73/rtorrent-ps-ch`](https://github.com/chros73/rtorrent-ps-ch)
  (pinned to its last commit, `8333842c`, 2021-09-21).
- The visual features (themes, canvas, braille, sparklines) are compiled
  into the C++ binary — **no Python 2, no pyrocore, no rtcontrol** needed
  to run it. The docker image only carried pyrocore for the optional
  `rtcontrol`/`pyrotorque` CLI tools; if you ever want those, the modern
  Python 3 successor is
  [`kannibalox/pyrosimple`](https://github.com/kannibalox/pyrosimple).
- Dependencies come from nixpkgs (OpenSSL 3.5, curl 8.x, ncursesw 6.6,
  xmlrpc-c 1.60) instead of the image's bundled curl 7.61/c-ares 1.14/
  xmlrpc-c 1.43 and its Ubuntu 22.04 base. The image's binary already
  linked OpenSSL 3, so this source tree is proven against modern TLS.
- One local patch is added on top of upstream:
  `patches/0001-range_map-allocator_traits.patch`, which replaces the
  removed `std::allocator::rebind` with `std::allocator_traits::
  rebind_alloc` so the 2018-era code builds under a default C++20
  toolchain (GCC 15/16). Upstream's build.sh predates this and was only
  ever compiled with older compilers (e.g. GCC 11 on Ubuntu 22.04).

## Usage

```bash
./bootstrap.sh          # build + symlink ~/.local/bin/rtorrent, then run
./bootstrap.sh -D       # any args pass through to rtorrent (daemon mode, ...)
nix run .#              # same as running it straight from the flake
nix build               # just build; result -> ./result/bin/rtorrent
```

rTorrent reads `~/.rtorrent.rc` and needs session/download directories;
the docker image's `~/rtorrent/{session,download,start}` tree can be
copied over as-is (session files are version-tolerant within 0.9.x).

## Known caveats (inherited from rTorrent 0.9.8, not from Nix)

- HTTPS trackers: rTorrent 0.9.8 has a long-standing CPU-burn bug with
  unresponsive HTTPS trackers ([rakshasa/rtorrent#457](https://github.com/rakshasa/rtorrent/issues/457));
  prefer HTTP trackers or a newer client if that matters to you.
- Upstream is frozen (last commit 2021). The flake pins the exact tree,
  so builds are reproducible; `nix flake update` only moves nixpkgs.

## Files

| File | Purpose |
|------|---------|
| `flake.nix` | flake entry: `packages.default`, `apps.default` |
| `package.nix` | the two derivations: `libtorrent-rakshasa-ps` 0.13.8 + `rtorrent-ps-ch` 1.8.3-0.9.8 |
| `patches/0001-range_map-allocator_traits.patch` | C++20 fix (see above) |
| `bootstrap.sh` | build, symlink into `~/.local/bin`, run |