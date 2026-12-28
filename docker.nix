# docker.nix — OCI image for interactive rtorrent-ps-ch.
#
# Pattern: rtorrent lives in a DETACHED tmux session inside the
# container, started through byobu so the session carries byobu's
# status bar and F-key bindings. That gives interactive control
# (attach/detach at will) AND survival across client disconnects — a
# plain `docker run -it` would kill rtorrent with SIGHUP the moment
# the terminal goes away, which is fatal for a seeder.
#
#   docker run -d --name rt -p 56377:56377 \
#       -v ~/rtorrent:/root/rtorrent rtorrent-ps-ch:0.16.32
#   docker exec -it rt tmux attach -t rt   # interact (byobu status
#                                          # bar included; or: byobu)
#   # detach: Ctrl-a d — rtorrent keeps running; reattach anytime
#   docker stop rt                         # clean shutdown
#
# Works the same under podman (this repo's docker CLI is podman);
# see README for the rootless/SELinux notes.
#
# The entrypoint creates the directory layout rtorrent.rc expects (the
# session dir must pre-exist or rtorrent refuses to start), runs
# watch-inbox.py in the background — the image is self-contained: drop
# .torrent files into ~/rtorrent/start and they load automatically
# (log: ~/rtorrent/watch-inbox.log) — and forwards SIGTERM/SIGINT to
# rtorrent, waiting for it to save session state before the container
# exits.
{
  pkgs,
  rtorrent,
}:
let
  # Rootfs overlay: the shipped production rc at /root/.rtorrent.rc,
  # plus the bits the image is missing on its own — a passwd entry for
  # uid 0 (byobu calls whoami) and /bin/sh.
  rootfs = pkgs.runCommandNoCC "rtorrent-ps-ch-rootfs" { } ''
    mkdir -p $out/root $out/etc $out/bin $out/usr/bin
    install -D ${./rtorrent.rc} $out/root/.rtorrent.rc
    # The inbox watcher, baked in so the container is self-contained.
    # Its shebang needs python3 on PATH — see the PATH Env below.
    install -Dm755 ${./watch-inbox.py} $out/bin/watch-inbox.py
    printf 'root:x:0:0:root:/root:/bin/sh\n' > $out/etc/passwd
    printf 'root:x:0:\n' > $out/etc/group
    ln -s ${pkgs.bash}/bin/bash $out/bin/sh
    # watch-inbox.py's "#!/usr/bin/env python3" needs /usr/bin/env; the
    # Nix image has no /usr, so link coreutils' env there.
    ln -s ${pkgs.coreutils}/bin/env $out/usr/bin/env
    # tmux puts its socket under /tmp (world-writable, sticky).
    install -d -m 1777 $out/tmp
    install -d -m 1777 $out/var/tmp
  '';

  entrypoint = pkgs.writeShellScriptBin "rt-entrypoint" ''
    set -eu
    sess=rt
    watcher_pid=

    # The rc expects this layout; the session dir must pre-exist.
    install -d "$HOME"/rtorrent/{session,start,loaded,work}

    # A clean `podman stop` lets rtorrent release its session lock, but a
    # forced kill (`podman rm -f`) or a crash leaves it behind — and since
    # every container start gets a new hostname, rtorrent's own stale-lock
    # detection (which matches on hostname) can never reclaim it. This
    # container owns the session volume exclusively, so any lock present
    # at startup is from a previous, dead lifetime: clear it.
    if [ -e "$HOME"/rtorrent/session/rtorrent.lock ]; then
      echo "rt-entrypoint: clearing stale session lock from a previous start" >&2
      rm -f "$HOME"/rtorrent/session/rtorrent.lock
    fi

    # Forward docker's stop signals to rtorrent and wait for it to
    # finish (it saves session state on SIGTERM/SIGHUP) before the
    # container goes away. Stop the inbox watcher too.
    trap '
      if [ -n "$watcher_pid" ]; then kill "$watcher_pid" 2>/dev/null || true; fi
      pid=$(tmux list-panes -t "$sess" -F "#{pane_pid}" 2>/dev/null || true)
      if [ -n "$pid" ]; then kill -TERM "$pid" 2>/dev/null || true; fi
      while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.5; done
      exit 0
    ' TERM INT

    tmux kill-session -t "$sess" 2>/dev/null || true
    # Detached session via byobu (so it carries byobu's status bar and
    # key bindings); survives disconnects; attach with
    #   docker exec -it <container> tmux attach -t rt
    byobu new-session -d -s "$sess" "$@"

    # Inbox watcher, fully container-side: HOME=/root, so the watcher's
    # defaults (inbox ~/rtorrent/start, socket ~/rtorrent/scgi.sock,
    # loaded ~/rtorrent/loaded) are exactly the paths rtorrent sees —
    # no --remote-inbox needed. It retries gracefully until the SCGI
    # socket appears. Log inside the volume so the host can tail it.
    watch-inbox.py >>"$HOME"/rtorrent/watch-inbox.log 2>&1 &
    watcher_pid=$!

    # Stay alive while rtorrent lives, so the container tracks it.
    while tmux has-session -t "$sess" 2>/dev/null; do sleep 2; done
  '';
in
pkgs.dockerTools.buildLayeredImage {
  name = "rtorrent-ps-ch";
  tag = "0.16.32";

  contents = [
    rtorrent        # the ported binary (+ closure: ncurses, openssl, ...)
    rootfs          # /root/.rtorrent.rc, /etc/passwd, /bin/sh
    entrypoint
    pkgs.bash
    pkgs.coreutils  # install, sleep, expr, wc, tr, date, ...
    pkgs.tmux       # byobu does NOT bundle it (verified: not in its closure)
    pkgs.byobu      # status bar + F-key bindings on top of tmux
    # Tools byobu's scripts invoke but does not declare:
    pkgs.gnugrep
    pkgs.gnused
    pkgs.findutils
    pkgs.procps     # free(1) — byobu's memory widget
    pkgs.nettools   # hostname(1) — byobu's host widget
    pkgs.ncurses    # terminfo database for the curses UI
    # Stdlib-only python for the baked-in inbox watcher (~29 MB closure;
    # watch-inbox.py imports nothing outside the standard library).
    pkgs.python3Minimal
  ];

  config = {
    Entrypoint = [ "${entrypoint}/bin/rt-entrypoint" ];
    Cmd = [ "${rtorrent}/bin/rtorrent" ];
    Env = [
      "HOME=/root"
      "PATH=${pkgs.byobu}/bin:${rtorrent}/bin:${pkgs.tmux}/bin:${pkgs.coreutils}/bin:${pkgs.python3Minimal}/bin:${pkgs.bash}/bin:/bin:/usr/bin:/sbin:/usr/sbin"
      # UTF-8 locale: without it the tmux server starts in the C locale and
      # mangles the canvas's multibyte glyphs (⇳ ❢ ☢ … come out as ~),
      # verified empirically. C.UTF-8 is glibc-built-in (no locale-gen).
      "LANG=C.UTF-8"
      # byobu's tmux profile does `set -g default-terminal "$BYOBU_TERM"`,
      # and the launcher only computes BYOBU_TERM when it is unset — with no
      # TTY in a container it falls back to "screen" (8 colors). rtorrent's
      # build_colors() then rejects the bright color definitions ("bold
      # bright red" = index 9 >= 8) and dies at startup. Pin the 256-color
      # terminfo entry so the pane — and rtorrent's initscr() — stay on
      # tmux-256color. This also fixes interactive `byobu` use inside the
      # container, since Env applies to every exec.
      "BYOBU_TERM=tmux-256color"
    ];
    # Image-config schema requires maps, not lists:
    ExposedPorts = { "56377/tcp" = { }; };
    Volumes = { "/root/rtorrent" = { }; };
    WorkingDir = "/root";
  };
}