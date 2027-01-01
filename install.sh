#!/usr/bin/env bash
# install.sh — idempotently install the rtorrent-ps-ch seeder as a systemd
# user service (quadlet). Safe to re-run at any time; on a machine where
# the service is already up and the unit is unchanged, it is a pure no-op.
#
# Prerequisite — load the image first:
#   nix build .#dockerImage && podman load < result
#
# What it does:
#   1. installs quadlet/rt.container into ~/.config/containers/systemd/
#   2. daemon-reload (podman's quadlet generator produces rt.service)
#   3. enables linger, so the user manager (and the seeder) start at boot
#   4. wires default.target -> rt.service with a wants-symlink, because
#      `systemctl enable` refuses generator-produced units
#   5. starts — or restarts, if the unit changed — the service
#   6. verifies: service active, container up, TCP+UDP listeners on 56377
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")" && pwd)
unit_src=$repo/quadlet/rt.container
unit_dst=$HOME/.config/containers/systemd/rt.container
wants_dir=$HOME/.config/systemd/user/default.target.wants
uid=$(id -u)
gen_unit=/run/user/$uid/systemd/generator/rt.service
image=localhost/rtorrent-ps-ch:0.16.32

echo "== rtorrent-ps-ch seeder installer =="

# --- prerequisites ----------------------------------------------------------
command -v podman    >/dev/null || { echo "ERROR: podman not found"     >&2; exit 1; }
command -v systemctl >/dev/null || { echo "ERROR: systemctl not found"  >&2; exit 1; }
podman image exists "$image" || {
  echo "ERROR: image $image not loaded." >&2
  echo "       build and load it first:" >&2
  echo "         nix build .#dockerImage && podman load < result" >&2
  exit 1
}

# a hand-run container of the same name would block the service
if podman container exists rt && ! systemctl --user is-active --quiet rt.service; then
  echo "ERROR: container 'rt' exists but rt.service is not active." >&2
  echo "       If it was a manual test run, remove it:  podman rm -f rt" >&2
  exit 1
fi

# --- 1. install the unit (hash first, to know whether a restart is needed) --
old_hash=none
[ -f "$unit_dst" ] && old_hash=$(sha256sum "$unit_dst" | cut -d' ' -f1)
new_hash=$(sha256sum "$unit_src" | cut -d' ' -f1)

mkdir -p "$HOME/.config/containers/systemd"
install -m 644 "$unit_src" "$unit_dst"
echo "  unit:    $unit_dst"

# --- 2. regenerate (also proves the user manager is reachable) --------------
systemctl --user daemon-reload || {
  echo "ERROR: 'systemctl --user daemon-reload' failed — no systemd user" >&2
  echo "       manager in this session?" >&2
  exit 1
}
systemctl --user cat rt.service >/dev/null 2>&1 || {
  echo "ERROR: systemd did not generate rt.service from the quadlet file." >&2
  echo "       Does your podman ship the quadlet generator?" >&2
  echo "         ls /usr/lib/systemd/user-generators/ | grep -i podman" >&2
  exit 1
}
echo "  service: rt.service generated"

# --- 3. linger (boot-time start without a login) -----------------------------
user=$(id -un)
if [ "$(loginctl show-user "$user" -p Linger --value 2>/dev/null || echo no)" = yes ]; then
  echo "  linger:  already enabled"
elif loginctl enable-linger "$user" 2>/dev/null &&
     [ "$(loginctl show-user "$user" -p Linger --value)" = yes ]; then
  echo "  linger:  enabled"
else
  echo "  WARN:    could not enable linger automatically." >&2
  echo "           the service then starts at login, not at boot." >&2
  echo "           fix once with:  sudo loginctl enable-linger $user" >&2
fi

# --- 4. wants-symlink (enable refuses generator-produced units) -------------
mkdir -p "$wants_dir"
ln -sfn "$gen_unit" "$wants_dir/rt.service"
echo "  wants:   default.target -> rt.service"

# --- 5. start / restart -------------------------------------------------------
was_active=no
systemctl --user is-active --quiet rt.service && was_active=yes
if [ "$old_hash" != "$new_hash" ] || [ "$was_active" = no ]; then
  # Unit changed, or the service is not running: (re)start. The generated
  # ExecStart carries --replace, so this recreates the container from the
  # current unit file.
  systemctl --user restart rt.service
  echo "  action:  service restarted/started"
else
  echo "  action:  none (unit unchanged, service already active)"
fi

# --- 6. verify ----------------------------------------------------------------
echo "== status =="
for _ in 1 2 3 4 5; do
  ss -tln 2>/dev/null | grep -q ':56377 ' && break
  sleep 2
done
echo "  service:   $(systemctl --user is-active rt.service)"
podman ps --filter name=rt --format '  container: {{.Names}} {{.Status}}'
if command -v ss >/dev/null; then
  ss -tln | grep ':56377 ' | sed 's/^/  TCP listener: /' || echo "  TCP listener: NONE!"
  ss -uln | grep ':56377 ' | sed 's/^/  UDP listener: /' || echo "  UDP listener: NONE!"
fi
echo
echo "Done. Manage with:  systemctl --user {status,stop,restart} rt"
echo "  (never 'podman stop rt' — Restart=always resurrects it)"
echo "Data: ~/rtorrent  (inbox: start/, archive: loaded/, session: session/)"