#!/usr/bin/env bash
# Installs the idle power-off timer and the narrow sudo rule on THIS machine. Preview by default.
#   ./install/install-reap.sh             show what would be written
#   sudo ./install/install-reap.sh --apply  write it and enable the timer
#   sudo ./install/install-reap.sh --remove undo it
#   add --sudo-only to install/remove ONLY the sudo rule (for machines that Muster powers off from outside, no idle timer)
# Needs root only for --apply/--remove. Run it on each machine that should power itself off. Nothing is powered off by
# installing: reap still needs poweroff=<minutes> for this machine in nodes.conf and a verified wake (muster wol-ok).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; MUSTER_DIR="$(dirname "$HERE")"
USER_NAME="${MUSTER_USER:-${SUDO_USER:-$(id -un)}}"
SYSTEMCTL="$(command -v systemctl || true)"; [ -n "$SYSTEMCTL" ] || { echo "systemctl not found" >&2; exit 1; }
ROOT="${MUSTER_INSTALL_ROOT:-}"   # tests write under a temp root
UNITS="$ROOT/etc/systemd/system"; SUDOERS="$ROOT/etc/sudoers.d/muster-poweroff"
mode=preview; SUDO_ONLY=0
for arg in "$@"; do case "$arg" in --apply) mode=apply;; --remove) mode=remove;; --sudo-only) SUDO_ONLY=1;; *) echo "usage: $0 [--apply|--remove] [--sudo-only]" >&2; exit 2;; esac; done
fill(){ sed -e "s|@USER@|$USER_NAME|g" -e "s|@MUSTER_DIR@|$MUSTER_DIR|g" -e "s|@SYSTEMCTL@|$SYSTEMCTL|g" "$1"; }
[[ $USER_NAME =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "odd user name: $USER_NAME" >&2; exit 1; }
if [ $mode = preview ]; then
  echo "Machine user: $USER_NAME   muster: $MUSTER_DIR/muster"; echo
  [ $SUDO_ONLY -eq 1 ] || for f in muster-reap.service muster-reap.timer; do echo "== $UNITS/$f"; fill "$HERE/$f"; echo; done
  echo "== $SUDOERS"; fill "$HERE/muster-poweroff.sudoers"; echo
  echo "Run with sudo and --apply to install."; exit 0
fi
[ -n "$ROOT" ] || [ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
if [ $mode = remove ]; then
  if [ $SUDO_ONLY -eq 0 ]; then
    [ -n "$ROOT" ] || "$SYSTEMCTL" disable --now muster-reap.timer 2>/dev/null || true
    rm -f "$UNITS/muster-reap.service" "$UNITS/muster-reap.timer"; [ -n "$ROOT" ] || "$SYSTEMCTL" daemon-reload
  fi
  rm -f "$SUDOERS"; echo removed; exit 0
fi
mkdir -p "$(dirname "$SUDOERS")"; [ $SUDO_ONLY -eq 1 ] || mkdir -p "$UNITS"
tmp="$(mktemp)"; fill "$HERE/muster-poweroff.sudoers" > "$tmp"
if command -v visudo >/dev/null; then visudo -cf "$tmp" >/dev/null || { echo "sudoers rule did not validate; nothing installed" >&2; rm -f "$tmp"; exit 1; }; fi
install -m 0440 "$tmp" "$SUDOERS"; rm -f "$tmp"
if [ $SUDO_ONLY -eq 1 ]; then echo "installed: $SUDOERS"; exit 0; fi
fill "$HERE/muster-reap.service" > "$UNITS/muster-reap.service"; fill "$HERE/muster-reap.timer" > "$UNITS/muster-reap.timer"
if [ -z "$ROOT" ]; then "$SYSTEMCTL" daemon-reload; "$SYSTEMCTL" enable --now muster-reap.timer; fi
echo "installed: $UNITS/muster-reap.{service,timer}, $SUDOERS"
