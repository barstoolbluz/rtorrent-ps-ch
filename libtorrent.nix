# libtorrent-rakshasa 0.16.32, pinned by commit SHA (tarball hashes
# proved byte-unstable). Extracted from package.nix so the dev shell
# (flake.nix devShells) reuses the exact same derivation — nixpkgs
# unstable only carries 0.16.30.
{
  lib,
  stdenv,
  fetchgit,
  autoreconfHook,
  pkg-config,
  cppunit,
  curl,
  openssl,
  zlib,
}:
stdenv.mkDerivation rec {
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
}