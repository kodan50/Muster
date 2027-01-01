#!/usr/bin/env bash
# uninstall-node.sh - strip Muster off THIS machine. Preview by default.
#   ./uninstall-node.sh                   shows what it would remove, changes nothing
#   sudo ./uninstall-node.sh --apply      remove it
# --user NAME  whose files (default: the user who ran sudo)    --force  even if the machine is claimed
# Left alone: installed packages, the ssh server, ssh keys this user owns, and any Muster folder
# with uncommitted changes. To also drop the machine from nodes.conf, use remove-node.sh.
set -eu
APPLY=0; FORCE=0; USER_NAME="${SUDO_USER:-$(id -un)}"
ROOT="${MUSTER_SETUP_ROOT:-}"   # tests work under a temp root and skip the root check
while [ $# -gt 0 ]; do case $1 in
  --apply) APPLY=1; shift;; --force) FORCE=1; shift;; --user) USER_NAME=${2:-}; shift 2;;
  *) echo "unknown option: $1" >&2; exit 2;; esac; done
[[ $USER_NAME =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "odd user name: $USER_NAME" >&2; exit 2; }
getent passwd "$USER_NAME" >/dev/null || { echo "no such user: $USER_NAME" >&2; exit 2; }
HOME_DIR="$ROOT$(getent passwd "$USER_NAME" | cut -d: -f6)"
if [ $APPLY -eq 1 ] && [ -z "$ROOT" ] && [ "$(id -u)" -ne 0 ]; then echo "run with sudo for --apply" >&2; exit 1; fi
if [ -d "$ROOT/tmp/muster.claim" ] && [ $FORCE -eq 0 ]; then
  echo "this machine is claimed by a job (--force to remove anyway)" >&2; [ $APPLY -eq 0 ] || exit 1; fi

drop(){   # remove a file or folder, if it is there
  [ -e "$1" ] || return 0
  if [ $APPLY -eq 1 ]; then rm -rf -- "$1"; echo "removed $1"; else echo "would remove $1"; fi; }

if [ -z "$ROOT" ] && [ $APPLY -eq 1 ]; then
  for unit in muster-reap.timer muster-wol.service; do systemctl disable --now "$unit" 2>/dev/null || true; done
fi
for f in etc/systemd/system/muster-wol.service etc/systemd/system/muster-reap.service \
         etc/systemd/system/muster-reap.timer usr/lib/systemd/system-shutdown/muster-wol \
         etc/sudoers.d/muster etc/sudoers.d/muster-poweroff; do drop "$ROOT/$f"; done
if [ -z "$ROOT" ] && [ $APPLY -eq 1 ]; then systemctl daemon-reload || true; fi

# TLP: take back setup-node.sh's Wake-on-LAN setting
drop "$ROOT/etc/tlp.d/50-muster-wol.conf"
if [ -f "$ROOT/etc/tlp.conf.muster-bak" ]; then
  if [ $APPLY -eq 1 ]; then
    was=$(grep -E '^[[:space:]]*WOL_DISABLE=' "$ROOT/etc/tlp.conf.muster-bak" | tail -1 || true)
    [ -z "$was" ] || sed -i "s/^WOL_DISABLE=N$/$(printf '%s' "$was" | sed 's/[\/&]/\\&/g')/" "$ROOT/etc/tlp.conf"
    rm -f "$ROOT/etc/tlp.conf.muster-bak"; echo "restored WOL_DISABLE in $ROOT/etc/tlp.conf"
  else echo "would restore WOL_DISABLE in $ROOT/etc/tlp.conf"; fi
fi

downloaded=(); for d in "$HOME_DIR"/Downloads/Muster-*; do [ -d "$d" ] && [ -f "$d/muster" ] && downloaded+=("$d"); done
for folder in "$HOME_DIR/muster" "$HOME_DIR/muster-src" "$HOME_DIR/Downloads/Muster" ${downloaded[@]+"${downloaded[@]}"}; do
  if [ -e "$folder/.git" ] && [ -n "$(git -c safe.directory="$folder" -C "$folder" status --porcelain 2>&1)" ]; then
    echo "KEPT $folder: it has uncommitted changes"
  elif [ -e "$folder/.git" ] && [ -n "$(git -c safe.directory="$folder" -C "$folder" log --branches --not --remotes --oneline 2>&1)" ]; then
    echo "KEPT $folder: it has commits that were never pushed"
  else drop "$folder"; fi
done
for d in "$HOME_DIR"/.cache/muster-src*; do drop "$d"; done   # one per branch
drop "$HOME_DIR/.cache/muster-cluster"; drop "$HOME_DIR/.cache/muster-roll"
drop "$HOME_DIR/.muster"; drop "$ROOT/tmp/muster.claim"; drop "$ROOT/tmp/muster.lock"

# the "muster" command link
LINK="$HOME_DIR/.local/bin/muster"
if [ -L "$LINK" ]; then case $(readlink "$LINK") in */muster)
  if [ $APPLY -eq 1 ]; then rm -f -- "$LINK"; echo "removed $LINK"; else echo "would remove $LINK"; fi;; esac; fi

# Login keys that Muster added (they are marked), last so a failure above leaves you a way in.
AUTH="$HOME_DIR/.ssh/authorized_keys"; MARKED=' (muster-setup|muster:[^ ]*)$'
if [ -f "$AUTH" ] && grep -qE "$MARKED" "$AUTH"; then
  n=$(grep -cE "$MARKED" "$AUTH")
  if [ $APPLY -eq 1 ]; then sed -i -E "/$MARKED/d" "$AUTH"; echo "removed $n Muster login key(s); password login is unaffected"
  else echo "would remove $n Muster login key(s) from $AUTH"; fi
fi
echo "Left as they are: installed packages and any BIOS settings changed for Wake-on-LAN."
echo "To take this machine out of the cluster list too, run on another Muster machine: install/remove-node.sh $(hostname | tr 'A-Z' 'a-z') --offline --apply"
[ $APPLY -eq 1 ] || echo "(preview: nothing was changed; add --apply)"
