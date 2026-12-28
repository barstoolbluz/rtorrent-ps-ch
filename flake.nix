{
  description = "rTorrent-PS port in progress: rTorrent 0.16.32 base with the PS UI features rebased on top";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f (
            import nixpkgs {
              inherit system;
            }
          )
        );
    in
    {
      packages = forAllSystems (pkgs: let
        rtorrent = pkgs.callPackage ./package.nix { };
      in {
        default = rtorrent;
        dockerImage = pkgs.callPackage ./docker.nix { inherit rtorrent; };
      });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = nixpkgs.lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.default;
          meta.description = "Run rTorrent-PS-CH";
        };
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            # The ported rtorrent binary, plus the tools test.sh needs.
            self.packages.${pkgs.stdenv.hostPlatform.system}.default
            pkgs.git
            pkgs.tmux
            pkgs.python3
          ];
          nativeBuildInputs = [
            pkgs.autoconf
            pkgs.pkg-config
            pkgs.libtool
          ];
          buildInputs = with pkgs; [
            # The exact pinned libtorrent the package builds against
            # (headers + libs for source-level work), and rtorrent's
            # other compile-time deps.
            (callPackage ./libtorrent.nix { })
            ncurses
            openssl
            zlib
            curl
            cppunit
          ];
          shellHook = ''
            echo "rtorrent-ps-ch dev shell"
            echo "  rtorrent         the ported binary (rtorrent -h for options)"
            echo "  ./test.sh         automated checks (tmux + python3 ready)"
            echo "  ./test.sh play    interactive playground"
            echo "  nix build         rebuild after editing patches/ (canonical loop)"
          '';
        };
      });
    };
}