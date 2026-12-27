# rTorrent-PS port, in progress (branch: port-0.16).
#
# Base: vanilla rTorrent 0.16.32 + libtorrent-rakshasa 0.16.32 — the
# current stable upstream line (v0.16.32 carries the DHT DoS fix).
# Derivations forked from nixpkgs (pkgs/by-name/rt/rtorrent,
# pkgs/by-name/li/libtorrent-rakshasa), simplified to a single output.
#
# The rTorrent-PS features (canvas v2 columns, sparklines, item search,
# custom/progress colors, ...) get ported on top as patches, one at a
# time; see the repo README for the porting plan. Note that upstream
# 0.16.x already absorbed: the navigation keymap (PgUp/PgDn/Home/End,
# ui.keymap.style) and a ui.color.* set — those are NOT ported again.
{
  lib,
  stdenv,
  fetchgit,
  autoreconfHook,
  pkg-config,
  libtool,
  ncurses,
  openssl,
  zlib,
  curl,
  cppunit,
  writableTmpDirAsHomeHook,
}:

let
  libtorrent-rakshasa = stdenv.mkDerivation rec {
    pname = "libtorrent-rakshasa";
    version = "0.16.32";

    src = fetchgit {
      url = "https://github.com/rakshasa/libtorrent";
      rev = "ec16aea3c7770278ce22381096ec0513fe51d00d"; # tag v0.16.32
      hash = "sha256-Yf6UkOSKftihLX7F7XObsnX9/yTZBeHAHapbNs0r4mQ=";
    };

    strictDeps = true;

    nativeBuildInputs = [
      autoreconfHook
      pkg-config
    ];
    buildInputs = [
      cppunit
      curl
      openssl
      zlib
    ];

    configureFlags = [ "--enable-aligned=yes" ];

    enableParallelBuilding = true;

    meta = {
      description = "BitTorrent library written in C++ (rakshasa/libtorrent 0.16.32)";
      homepage = "https://github.com/rakshasa/libtorrent";
      license = lib.licenses.gpl2Plus;
      platforms = lib.platforms.linux;
    };
  };

  rtorrent = stdenv.mkDerivation rec {
    pname = "rtorrent";
    version = "0.16.32";

    src = fetchgit {
      url = "https://github.com/rakshasa/rtorrent";
      rev = "e622107c094cc00a77f3910a92b40fa72dfe5a5a"; # tag v0.16.32
      hash = "sha256-Dn3Fm9SFPJVJDF4TKPCpf9EaTlood7tthia1uVgLT1c=";
    };

    # rTorrent-PS ports land here, one patch per feature. Currently:
    # d.tracker_domain (view sorting/filtering by tracker), ui.bind_key
    # (runtime key bindings), trackers.alias (friendly tracker names),
    # human-readable sizes, item search (ui.find.*, Ctrl-F),
    # log.messages, network history sparklines and canvas v2 (custom
    # columns, collapsed views, PS colors).
    patches = [
      ./patches/0001-command-download-tracker-domain.patch
      ./patches/0002-command-ui-bind-key.patch
      ./patches/0003-command-trackers-alias.patch
      ./patches/0004-display-human-sizes.patch
      ./patches/0005-command-ui-find.patch
      ./patches/0006-core-log-messages.patch
      ./patches/0007-display-network-sparklines.patch
      ./patches/0008-display-canvas-v2.patch
    ];
    patchFlags = [ "-p1" ];

    strictDeps = true;

    nativeBuildInputs = [
      autoreconfHook
      pkg-config
      writableTmpDirAsHomeHook
    ];
    buildInputs = [
      cppunit
      curl
      libtool
      libtorrent-rakshasa
      ncurses
      openssl
      zlib
    ];

    configureFlags = [
      "--with-xmlrpc-tinyxml2"
      "--with-posix-fallocate"
    ];

    enableParallelBuilding = true;

    meta = {
      description = "Ncurses client for libtorrent (0.16.32), base for the rTorrent-PS port";
      homepage = "https://rakshasa.github.io/rtorrent/";
      license = lib.licenses.gpl2Plus;
      mainProgram = "rtorrent";
      platforms = lib.platforms.linux;
    };
  };
in
rtorrent