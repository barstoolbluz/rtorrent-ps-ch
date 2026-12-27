# rTorrent-PS-CH — rTorrent 0.9.8 + libtorrent-rakshasa 0.13.8 with the
# rTorrent-PS patch set (canvas v2, colours, braille glyphs, sparklines),
# built from the pinned chros73/rtorrent-ps-ch sources.
#
# Mirrors the upstream build.sh (chros73/rtorrent-ps-ch):
#   - libtorrent 0.13.8 + rtorrent 0.9.8 release tarballs from rakshasa
#   - the lt-ps_* / ps-* / backport_* patch sets, then the pyroscope canvas
#   - dependencies come from nixpkgs (openssl, zlib, ncursesw, curl,
#     xmlrpc-c) instead of the bundled c-ares/curl/xmlrpc-c tarballs; the
#     docker image's binary already links OpenSSL 3, so modern TLS is
#     proven to work with this source tree
#   - c-ares is not needed directly: neither configure.ac references it,
#     the image binary only picked it up via the bundled curl
{
  lib,
  stdenv,
  fetchurl,
  fetchgit,
  autoreconfHook,
  pkg-config,
  libtool,
  ncurses,
  openssl,
  zlib,
  curl,
  xmlrpc_c,
  cppunit,
}:

let
  # Pinned to the last upstream commit (2021-09-21). The patch set and the
  # pyroscope UI sources (command_pyroscope.cc, ui_pyroscope.cc/h) live here.
  psSrc = fetchgit {
    url = "https://github.com/chros73/rtorrent-ps-ch";
    rev = "8333842c31593545c6ae64a53844b92a92f33039";
    hash = "sha256-BVoPp+eQvSGzdn/FTGibnUiCjct2EuunTzk7AWt57Vk=";
  };

  libtorrent-rakshasa-ps = stdenv.mkDerivation rec {
    pname = "libtorrent-rakshasa-ps";
    version = "0.13.8";

    src = fetchurl {
      url = "https://github.com/rakshasa/rtorrent/releases/download/v0.9.8/libtorrent-0.13.8.tar.gz";
      hash = "sha256:10z9i1rc41cmmi7nx8k7k1agsx6afv09g9cl7g9zr35fyhl5l4gd";
    };

    # build.sh patch_lt: lt-ps_* core patches, then backport_lt_* fixes.
    patches = [
      "${psSrc}/patches/lt-ps_all_02-better-bencode-errors_all.patch"
      "${psSrc}/patches/backport_lt_all_01-partially_done_and_choke_group_fix.patch"
      "${psSrc}/patches/backport_lt_all_02-honor_system_file_allocate_fix.patch"
    ];
    patchFlags = [ "-p1" ];

    nativeBuildInputs = [ pkg-config ];
    buildInputs = [
      cppunit
      openssl
      zlib
    ];

    enableParallelBuilding = true;

    meta = {
      description = "BitTorrent library (rakshasa/libtorrent 0.13.8) with the rTorrent-PS patch set";
      homepage = "https://github.com/chros73/rtorrent-ps-ch";
      license = lib.licenses.gpl2;
      platforms = lib.platforms.linux;
    };
  };

  rtorrent-ps-ch = stdenv.mkDerivation rec {
    pname = "rtorrent-ps-ch";
    version = "1.8.3-0.9.8";

    src = fetchurl {
      url = "https://github.com/rakshasa/rtorrent/releases/download/v0.9.8/rtorrent-0.9.8.tar.gz";
      hash = "sha256:1bs2fnf4q7mlhkhzp3i1v052v9xn8qa7g845pk9ia8hlpw207pwy";
    };

    # build.sh symlinks the pyroscope UI sources into src/ before applying
    # ui_pyroscope_all.patch; copying them up front is equivalent.
    prePatch = ''
      cp ${psSrc}/patches/command_pyroscope.cc \
         ${psSrc}/patches/ui_pyroscope.cc \
         ${psSrc}/patches/ui_pyroscope.h \
         src/
    '';

    # Patch order mirrors build.sh patch_rt: ps-* core patches, then
    # backport_rt_* fixes, then the pyroscope canvas patches.
    patches = [
      "${psSrc}/patches/ps-include-timestamps_all.patch"
      "${psSrc}/patches/ps-info-pane-is-default_all.patch"
      "${psSrc}/patches/ps-import.return_all.patch"
      "${psSrc}/patches/ps-issue-515_all.patch"
      "${psSrc}/patches/ps-item-stats-human-sizes_all.patch"
      "${psSrc}/patches/ps-log_messages_all.patch"
      "${psSrc}/patches/ps-object_std-map-serialization_all.patch"
      "${psSrc}/patches/ps-silent-catch_all.patch"
      "${psSrc}/patches/ps-ui_pyroscope_all.patch"
      "${psSrc}/patches/backport_rt_all_02-display_throttle_speed.patch"
      "${psSrc}/patches/backport_rt_all_04-partially_done_and_choke_group_fix.patch"
      "${psSrc}/patches/backport_rt_all_05-honor_system_file_allocate_fix.patch"
      "${psSrc}/patches/backport_rt_all_08-info_pane_xb_sizes.patch"
      "${psSrc}/patches/backport_rt_all_09-inotify_mod.patch"
      "${psSrc}/patches/backport_rt_all_80-ps-dl-ui-find.patch"
      "${psSrc}/patches/pyroscope_all.patch"
      "${psSrc}/patches/ui_pyroscope_all.patch"
      # C++20 fix (GCC 15+): std::allocator::rebind is gone; see the
      # patch header. Not an upstream rTorrent-PS-CH patch.
      ./patches/0001-range_map-allocator_traits.patch
    ];
    patchFlags = [ "-p1" ];

    postPatch = ''
      # Version banner (cosmetic; mirrors build.sh patch_rt).
      sed -i 's%rTorrent " VERSION "/"%rTorrent-PS-CH ${version} - "%' src/ui/download_list.cc
      sed -i 's%std::string(torrent::version()) + " - " +%%' src/ui/download_list.cc
    '';

    # build.sh patch_rt adds AC_DEFINE(RT_HEX_VERSION, 0x000908) to
    # configure.ac; ui_pyroscope.cc/command_pyroscope.cc gate on it.
    # Defining it on the command line avoids relying on a configure.ac edit
    # surviving autoreconf.
    env.NIX_CFLAGS_COMPILE = "-DRT_HEX_VERSION=0x000908";

    nativeBuildInputs = [
      autoreconfHook
      pkg-config
      libtool
    ];
    buildInputs = [
      libtorrent-rakshasa-ps
      ncurses
      openssl
      zlib
      curl
      xmlrpc_c
      cppunit
    ];

    configureFlags = [
      "--with-ncursesw"
      "--with-xmlrpc-c=${xmlrpc_c}/bin/xmlrpc-c-config"
    ];

    enableParallelBuilding = true;

    passthru.libtorrent = libtorrent-rakshasa-ps;

    meta = {
      description = "rTorrent with the rTorrent-PS-CH canvas/colour UI (0.9.8 + libtorrent 0.13.8)";
      homepage = "https://github.com/chros73/rtorrent-ps-ch";
      license = lib.licenses.gpl2;
      mainProgram = "rtorrent";
      platforms = lib.platforms.linux;
    };
  };
in
rtorrent-ps-ch