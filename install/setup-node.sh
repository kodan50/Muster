#!/usr/bin/env bash
# setup-node.sh - get a fresh Linux machine ready to be a Muster node. Run ON the new machine.
#   ./setup-node.sh                          preview: shows what it would do, changes nothing
#   sudo ./setup-node.sh --apply [options]   do it
# Options:
#   --authorize-key KEY|FILE   add this ssh PUBLIC key (text or a .pub file) to the user's authorized_keys, so the
#                              machine you manage things from can log in without a password (e.g. ~/.ssh/id_ed25519.pub)
#   --user NAME                the account Muster logs in as (default: the user who ran sudo)
#   --iface NAME               wired interface for Wake-on-LAN (default: the one with the default route)
#   --no-wol / --wol           this machine will NOT / WILL be woken by Wake-on-LAN (default: asked, with a probed suggestion)
#   --prio N                   Muster priority, higher is picked first (default: asked, with a suggestion from the machine's specs)
#   --poweroff MIN             let the machine power itself off after MIN idle minutes; 0 = never (default: asked; only with WoL)
#   --attended / --unattended  someone regularly works at this machine, or not (asked if it has a desktop); sets the
#                              suggested priority. A desktop alone does not stop idle power-off: only input does
#   --join [USER@]HOST         add this machine to an existing cluster: HOST is the IP address or host name of any
#                              machine already in it (asked, on a machine with no list yet). Its list is fetched, this
#                              machine is added, and the machines that are on are updated. Asks once for HOST's password
#                              unless a key already works. Without --join this machine starts its own list
#   --no-tools                 do not install the programs jobs commonly need (ffmpeg; MUSTER_TOOLS changes the list)
#   --store DIR                root folder for the files of programs that use Muster (asked); --require-store: they may
#                              write nowhere else
#   --yes                      never ask: use the flags and the suggestions. Questions are also skipped without a terminal.
#   --sudo none|poweroff|all   what root access Muster's logins get without a password (default: all):
#                                none      no sudo rule
#                                poweroff  only `systemctl poweroff` (lets Muster power the machine off)
#                                all       full passwordless root for the user: anything Muster runs here (VMs, installs,
#                                          mounts...) can use sudo. Whoever holds this user's ssh key has root on this machine.
#   --fix none|os|bios         what to do about settings that break Wake-on-LAN (default: os; asked):
#                                none      only report them
#                                os        fix operating system settings (TLP turning Wake-on-LAN off)
#                                bios      os, plus BIOS settings (Dell only: Deep Sleep Control, Wake on LAN). Needs no
#                                          BIOS admin password; takes effect at the next reboot
# What it does: installs openssh-server and openssh-client (ssh, ssh-keygen: the machine must reach the others too), rsync, ethtool, python3, flock (util-linux), ip; enables ssh (and opens port
# 22 if ufw or firewalld is active); makes Wake-on-LAN "magic packet" survive reboots (a small systemd unit running
# `ethtool -s IFACE wol g`; the BIOS setting is still yours to enable); stages Muster in ~/muster if this script sits in
# a Muster checkout; then writes this machine's line into ~/muster/nodes.conf (and with --join into the cluster's). It never powers anything off.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
APPLY=0; KEY=""; IFACE=""; WOL=1; WOL_SET=""; SUDO=all; SUDO_SET=""; PRIO=""; PO=""; YES=0; ATT=""; JOIN=""; STORE=""; STOREMODE=prefer; FAILED=0; FIX=os; FIX_SET=""; USER_NAME="${SUDO_USER:-$(id -un)}"
ROOT="${MUSTER_SETUP_ROOT:-}"   # tests write under a temp root and skip the root check
while [ $# -gt 0 ]; do case $1 in
  --no-tools) MUSTER_TOOLS=" "; shift;; --apply) APPLY=1; shift;; --authorize-key) KEY=${2:-}; shift 2;; --user) USER_NAME=${2:-}; shift 2;;
  --iface) IFACE=${2:-}; shift 2;; --no-wol) WOL=0; WOL_SET=1; shift;; --wol) WOL=1; WOL_SET=1; shift;;
  --prio) PRIO=${2:-}; shift 2;; --poweroff) PO=${2:-}; shift 2;; --yes|-y) YES=1; shift;; --attended) ATT=yes; shift;; --unattended) ATT=no; shift;;
  --join) JOIN=${2:-}; [ -n "$JOIN" ] || { echo "--join needs a host name or IP address" >&2; exit 2; }; shift 2;;
  --store) STORE=${2:-}; shift 2;; --require-store) STOREMODE=require; shift;;
  --sudo) SUDO=${2:-}; SUDO_SET=1; shift 2;; --fix) FIX=${2:-}; FIX_SET=1; shift 2;; *) echo "unknown option: $1" >&2; exit 2;; esac; done
case $SUDO in none|poweroff|all) ;; *) echo "--sudo must be none, poweroff or all" >&2; exit 2;; esac
case $FIX in none|os|bios) ;; *) echo "--fix must be none, os or bios" >&2; exit 2;; esac
[[ -z $PRIO || $PRIO =~ ^[0-9]+$ ]] || { echo "--prio must be a whole number" >&2; exit 2; }
[[ -z $PO || $PO =~ ^[0-9]+$ ]] || { echo "--poweroff must be a whole number of minutes (0 = never)" >&2; exit 2; }
good_store(){ [[ $1 =~ ^/[A-Za-z0-9._/+-]+$ ]]; }
[ -z "$STORE" ] || good_store "$STORE" || { echo "--store must be an absolute path of letters, digits and . _ - + /" >&2; exit 2; }
[[ $USER_NAME =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "odd user name: $USER_NAME" >&2; exit 2; }
if [ $APPLY -eq 1 ] && [ -z "$ROOT" ] && [ "$(id -u)" -ne 0 ]; then echo "run with sudo for --apply" >&2; exit 1; fi
getent passwd "$USER_NAME" >/dev/null || { echo "no such user on this machine: $USER_NAME" >&2; exit 2; }
HOME_DIR=$(getent passwd "$USER_NAME" | cut -d: -f6); [ -n "$ROOT" ] && HOME_DIR="$ROOT$HOME_DIR"

say(){ echo "$*"; }
good_join(){ [[ $1 =~ ^([a-z_][a-z0-9_-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; }
[ -z "$JOIN" ] || good_join "$JOIN" || { echo "--join wants HOST or USER@HOST, not: $JOIN" >&2; exit 2; }
# ---- 0. look at this machine and ask how it will be used (answers only decide the steps below and the nodes.conf line)
ASK=0; if [ $YES -eq 0 ] && { { [ -t 0 ] && [ -t 1 ]; } || [ -n "${MUSTER_SETUP_ASK:-}" ]; }; then ASK=1; fi
ask(){ local a=""; read -r -p "$1 [$2]: " a || a=""; REPLY=${a:-$2}; }
[ -n "$IFACE" ] || IFACE=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
THREADS=$(nproc 2>/dev/null || echo 1); RAM_GB=$(awk '/MemTotal/{printf "%d", $2/1048576+0.5}' /proc/meminfo 2>/dev/null || echo 0)
LINK=$(cat "/sys/class/net/$IFACE/speed" 2>/dev/null || true); [[ ${LINK:-} =~ ^[0-9]+$ ]] || LINK=""
DESKTOP=${MUSTER_SETUP_DESKTOP:-}
if [ -z "$DESKTOP" ]; then   # a display manager enabled, or a graphical default target: someone probably sits at this machine
  if [ -e "$ROOT/etc/systemd/system/display-manager.service" ] || readlink "$ROOT/etc/systemd/system/default.target" 2>/dev/null | grep -q graphical; then DESKTOP=yes; else DESKTOP=no; fi
fi
WOLDEF=yes; WOLWHY="no reason found against it"
if [ -n "$IFACE" ] && [ -d "/sys/class/net/$IFACE/wireless" ]; then WOLDEF=no; WOLWHY="$IFACE is wireless; Wake-on-LAN needs a wired connection"
elif [ -z "$IFACE" ]; then WOLDEF=no; WOLWHY="no network interface found (use --iface)"
else
  ET0=$(command -v ethtool || ls /usr/sbin/ethtool /sbin/ethtool 2>/dev/null | head -1 || true)
  if [ -n "$ET0" ]; then
    sup0=$("$ET0" "$IFACE" 2>/dev/null | awk -F: '/Supports Wake-on/{gsub(/ /,"",$2); print $2}')
    case $sup0 in *g*) WOLWHY="the card supports magic-packet wake";; "") WOLWHY="ethtool could not say if the card supports it";; *) WOLDEF=no; WOLWHY="the card does not support magic-packet wake";; esac
  else WOLWHY="ethtool is not installed yet, so support is checked later"; fi
fi
say "== 0. This machine: $THREADS threads, ${RAM_GB} GB RAM, ${IFACE:-no interface}${LINK:+ at $LINK Mb/s}, desktop session: $DESKTOP"
if [ -z "$WOL_SET" ]; then
  WOL=$([ "$WOLDEF" = yes ] && echo 1 || echo 0)
  if [ $ASK -eq 1 ]; then
    say "  Wake-on-LAN: $WOLWHY. (BIOS settings are checked later, on Dell only.)"
    ask "  Will this machine be woken by Wake-on-LAN? (y/n)" "$WOLDEF"; case $REPLY in y|Y|yes|YES|Yes) WOL=1;; *) WOL=0;; esac
  fi
fi
if [ -z "$PRIO" ]; then
  if [ -z "$ATT" ]; then
    ATT=$DESKTOP
    if [ $ASK -eq 1 ] && [ "$DESKTOP" = yes ]; then
      ask "  It has a desktop. Does someone regularly work at this machine? (y/n)" y; case $REPLY in y|Y|yes|YES|Yes) ATT=yes;; *) ATT=no;; esac
    fi
  fi
  if [ "$ATT" = yes ]; then PRIO_S=1; PWHY="someone works at it (workstation)"
  elif [ $WOL -eq 1 ]; then PRIO_S=10; PWHY="nobody works at it and it can be woken on demand (unattended)"
  else PRIO_S=5; PWHY="nobody works at it, but it cannot be woken (always-on server)"; fi
  PRIO=$PRIO_S
  if [ $ASK -eq 1 ]; then
    say "  Suggested priority $PRIO_S: $THREADS threads, ${RAM_GB} GB; $PWHY. (10 = unattended and wakeable, 5 = always-on server, 1 = someone's workstation)"
    ask "  Priority (higher is picked first)" "$PRIO_S"; if [[ $REPLY =~ ^[0-9]+$ ]]; then PRIO=$REPLY; else say "  not a whole number: using $PRIO_S"; fi
  fi
fi
if [ -z "$PO" ]; then
  PO=0
  if [ $ASK -eq 1 ] && [ $WOL -eq 1 ]; then
    ask "  Power this machine off by itself after how many idle minutes? (0 = never)" "0"; if [[ $REPLY =~ ^[0-9]+$ ]]; then PO=$REPLY; else say "  not a number: never"; fi
  fi
fi
if [ -z "$SUDO_SET" ] && [ $ASK -eq 1 ]; then
  ask "  Sudo for Muster's logins: none, poweroff (only systemctl poweroff) or all (full passwordless root)" "$SUDO"
  case $REPLY in none|poweroff|all) SUDO=$REPLY;; *) say "  not one of those: keeping $SUDO";; esac
fi
if [ -z "$FIX_SET" ] && [ $ASK -eq 1 ] && [ $WOL -eq 1 ]; then
  ask "  If settings block Wake-on-LAN: none (only report), os (fix system settings) or bios (also change BIOS settings, Dell)" "$FIX"
  case $REPLY in none|os|bios) FIX=$REPLY;; *) say "  not one of those: keeping $FIX";; esac
fi
if [ -z "$STORE" ] && [ $ASK -eq 1 ]; then
  echo "  Programs that use Muster can keep their files under one root folder, such as on a large drive. Drives here:"
  df -h --output=avail,target -x tmpfs -x devtmpfs -x efivarfs 2>/dev/null | sed 's/^/    /'
  read -r -p "  Root folder for those files (empty = none): " STORE || STORE=""
  STORE=${STORE%/}
  if [ -n "$STORE" ] && ! good_store "$STORE"; then echo "not an absolute path without spaces: $STORE" >&2; exit 2; fi
  if [ -n "$STORE" ]; then ask "  May programs also write elsewhere? (y/n)" y; case $REPLY in n|N|no|NO|No) STOREMODE=require;; esac; fi
fi
if [ -z "$JOIN" ] && [ $ASK -eq 1 ] && [ ! -f "$HOME_DIR/muster/nodes.conf" ]; then
  read -r -p "  Joining an existing cluster? IP or name of a machine in it (empty = this is the first): " JOIN || JOIN=""
  if [ -n "$JOIN" ] && ! good_join "$JOIN"; then echo "not a host or user@host: $JOIN" >&2; exit 2; fi
fi
say
act(){ if [ $APPLY -eq 1 ]; then "$@"; else echo "  would run: $*"; fi; }
own(){ [ $APPLY -eq 1 ] && { chown "$USER_NAME": "$@" 2>/dev/null || [ -n "$ROOT" ]; } || true; }

# ---- 1. packages
if command -v apt-get >/dev/null; then PM=apt; PKGS="openssh-server openssh-client rsync ethtool python3 util-linux iproute2"
elif command -v dnf >/dev/null; then PM=dnf; PKGS="openssh-server openssh-clients rsync ethtool python3 util-linux iproute"
elif command -v pacman >/dev/null; then PM=pacman; PKGS="openssh rsync ethtool python util-linux iproute2"
else PM=none; fi
say "== 1. Packages ($PM): $PKGS"
case $PM in
  apt) act env DEBIAN_FRONTEND=noninteractive apt-get update -qq; act env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $PKGS;;
  dnf) act dnf install -y -q $PKGS;;
  pacman) act pacman -Sy --noconfirm --needed $PKGS;;
  *) say "  no apt, dnf or pacman found: install these yourself: $PKGS";;
esac

if [ "$DESKTOP" = yes ] && [ $PM != none ]; then   # lets idle power-off tell an unused desktop from one in use
  say "  desktop: also xprintidle (keyboard and mouse idle time)"
  case $PM in apt) x="env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq";; dnf) x="dnf install -y -q";; pacman) x="pacman -S --noconfirm --needed";; esac
  act $x xprintidle || say "  could not install xprintidle: this machine will not power itself off while the desktop is logged in"
fi

# ---- 1b. programs that jobs need here (more can be added later from another machine: muster tools --apply)
TOOLS="${MUSTER_TOOLS-ffmpeg}"
for t in $TOOLS; do [[ $t =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || { echo "not a package name: $t" >&2; exit 2; }; done
if [ -n "${TOOLS// /}" ] && [ $PM != none ]; then
  say "== 1b. Job tools: $TOOLS"
  case $PM in apt) x="env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq";; dnf) x="dnf install -y -q";; pacman) x="pacman -S --noconfirm --needed";; esac
  for t in $TOOLS; do act $x "$t" || say "  could not install $t: jobs that need it will leave this machine out"; done
fi

# ---- 2. ssh service and firewall
say "== 2. SSH service"
SVC=""; if command -v systemctl >/dev/null; then
  for u in ssh sshd; do systemctl list-unit-files "$u.service" 2>/dev/null | grep -q "^$u.service" && { SVC=$u; break; }; done
  [ -n "$SVC" ] || { [ $APPLY -eq 0 ] && SVC=ssh; }   # not installed yet in a preview
fi
if [ -n "$SVC" ]; then act systemctl enable --now "$SVC"; else say "  ssh service not found (is the package installed?)"; fi
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then say "  ufw is active: opening 22/tcp"; act ufw allow 22/tcp
elif command -v firewall-cmd >/dev/null && firewall-cmd --state 2>/dev/null | grep -q running; then say "  firewalld is running: opening ssh"; act firewall-cmd --permanent --add-service=ssh; act firewall-cmd --reload
else say "  no active firewall found (ufw/firewalld)"; fi

# ---- 3. login key
say "== 3. Login key"
if [ -n "$KEY" ]; then
  [ -f "$KEY" ] && KEY=$(head -1 "$KEY")
  if [[ $KEY =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256)\ ([A-Za-z0-9+/=]+) ]]; then
    LINE="${BASH_REMATCH[1]} ${BASH_REMATCH[2]} muster-setup"
    if [ -f "$HOME_DIR/.ssh/authorized_keys" ] && grep -qF "${BASH_REMATCH[2]}" "$HOME_DIR/.ssh/authorized_keys"; then say "  key already authorised for $USER_NAME"
    else
      say "  authorising the key for $USER_NAME"
      if [ $APPLY -eq 1 ]; then
        mkdir -p "$HOME_DIR/.ssh"; chmod 700 "$HOME_DIR/.ssh"; touch "$HOME_DIR/.ssh/authorized_keys"; chmod 600 "$HOME_DIR/.ssh/authorized_keys"
        echo "$LINE" >> "$HOME_DIR/.ssh/authorized_keys"; own "$HOME_DIR/.ssh" "$HOME_DIR/.ssh/authorized_keys"
      fi
    fi
  else echo "  --authorize-key: that is not an ssh public key" >&2; exit 2; fi
else say "  none given (--authorize-key ~/.ssh/id_ed25519.pub): without it, copy a key later with ssh-copy-id from the other machine"; fi

# ---- 3b. passwordless sudo for Muster's logins
say "== 3b. Sudo rule ($SUDO)"
SUDOERS="$ROOT/etc/sudoers.d/muster"
case $SUDO in
  none) say "  no rule written (an existing $SUDOERS is left as it is)";;
  poweroff|all)
    SC=$(command -v systemctl || echo /usr/bin/systemctl)
    if [ "$SUDO" = all ]; then RULE="$USER_NAME ALL=(ALL) NOPASSWD: ALL"; else RULE="$USER_NAME ALL=(root) NOPASSWD: $SC poweroff"; fi
    say "  $SUDOERS: $RULE"
    if [ $APPLY -eq 1 ]; then
      mkdir -p "$(dirname "$SUDOERS")"; TMP="$SUDOERS.new"
      printf '# written by Muster setup-node.sh (--sudo %s)\n%s\n' "$SUDO" "$RULE" > "$TMP"; chmod 440 "$TMP"
      if command -v visudo >/dev/null && ! visudo -cf "$TMP" >/dev/null 2>&1; then rm -f "$TMP"; echo "  the sudo rule failed visudo's check: nothing written" >&2; exit 1; fi
      mv "$TMP" "$SUDOERS"
    fi;;
esac

# ---- 4. network facts and Wake-on-LAN
say "== 4. Network and Wake-on-LAN"
[ -n "$IFACE" ] || IFACE=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
MAC=""; IP=""; WOLSTATE=""
if [ -z "$IFACE" ] || [ ! -d "/sys/class/net/$IFACE" ]; then say "  no network interface found (use --iface)"
else
  MAC=$(cat "/sys/class/net/$IFACE/address"); IP=$(ip -4 -o addr show dev "$IFACE" 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}')
  say "  interface $IFACE  MAC $MAC  IP ${IP:-none}"
  if [ -d "/sys/class/net/$IFACE/wireless" ]; then say "  $IFACE is wireless: Wake-on-LAN needs a wired connection"; WOL=0; fi
  if [ $WOL -eq 1 ]; then
    ET=$(command -v ethtool || ls /usr/sbin/ethtool /sbin/ethtool 2>/dev/null | head -1 || true)   # /usr/sbin is not on a normal user's PATH
    if [ -z "$ET" ]; then say "  ethtool not installed yet (a preview before installing): the check happens on --apply"; ET=/usr/sbin/ethtool
    else
      sup=$("$ET" "$IFACE" 2>/dev/null | awk -F: '/Supports Wake-on/{gsub(/ /,"",$2); print $2}'); cur=$("$ET" "$IFACE" 2>/dev/null | awk -F: '/^\s*Wake-on/{gsub(/ /,"",$2); print $2}' | tail -1)
      say "  card supports: ${sup:-unknown}; currently: ${cur:-unknown}"
      case $sup in *g*|"") ;; *) say "  this card does not support magic-packet wake: skipping"; WOL=0;; esac
    fi
    if [ $WOL -eq 1 ]; then
      UNIT="$ROOT/etc/systemd/system/muster-wol.service"
      say "  installing $UNIT (arms Wake-on-LAN at boot) and a shutdown hook (re-arms it as the machine powers off); applying now"
      if [ $APPLY -eq 1 ]; then
        mkdir -p "$(dirname "$UNIT")"
        printf '[Unit]\nDescription=Muster: enable Wake-on-LAN on %s\nAfter=network.target\n\n[Service]\nType=oneshot\nExecStart=%s -s %s wol g\n\n[Install]\nWantedBy=multi-user.target\n' "$IFACE" "$ET" "$IFACE" > "$UNIT"
        # also re-arm as the very last step of shutdown: network managers and drivers can switch it off while the machine goes down
        HOOKDIR="$ROOT/usr/lib/systemd/system-shutdown"; mkdir -p "$HOOKDIR"
        printf '#!/bin/sh\n# Muster: leave Wake-on-LAN armed when the machine powers off (arg1 = poweroff, reboot, halt, kexec)\n%s -s %s wol g >/dev/null 2>&1 || true\n' "$ET" "$IFACE" > "$HOOKDIR/muster-wol"
        chmod 755 "$HOOKDIR/muster-wol"
        if [ -z "$ROOT" ]; then systemctl daemon-reload; systemctl enable --now muster-wol.service; fi
        WOLSTATE=$("$ET" "$IFACE" 2>/dev/null | awk -F: '/^\s*Wake-on/{gsub(/ /,"",$2); print $2}' | tail -1)
        say "  Wake-on now: ${WOLSTATE:-unknown} (g = magic packet)"
      fi
      say "  Reminder: the BIOS/UEFI setting must be on as well, and the machine must be shut down cleanly (not unplugged)."
    fi
  fi
fi

# ---- 4b. settings known to break Wake-on-LAN (checked always; changed only as far as --fix allows)
tlp_value(){ { [ -f "$1" ] && sed -n 's/^[[:space:]]*WOL_DISABLE="\{0,1\}\([YN]\).*/\1/p' "$1" | tail -1; } || true; }
if [ $WOL -eq 1 ]; then
  say "== 4b. Wake-on-LAN blockers (--fix $FIX)"
  # TLP disables Wake-on-LAN unless told not to. /etc/tlp.conf overrides the files in /etc/tlp.d.
  if [ -f "$ROOT/etc/tlp.conf" ] || [ -d "$ROOT/etc/tlp.d" ]; then
    main=$(tlp_value "$ROOT/etc/tlp.conf"); v=$main
    if [ -z "$v" ]; then for f in "$ROOT"/etc/tlp.d/*.conf; do x=$(tlp_value "$f"); v=${x:-$v}; done; fi
    if [ "${v:-Y}" = N ]; then say "  TLP: ok (leaves Wake-on-LAN alone)"
    elif [ $FIX = none ]; then say "  TLP: PROBLEM: it turns Wake-on-LAN off. Set WOL_DISABLE=N, or re-run with --fix os"
    else
      say "  TLP turns Wake-on-LAN off: setting WOL_DISABLE=N"
      if [ $APPLY -eq 1 ]; then
        mkdir -p "$ROOT/etc/tlp.d"; printf '# Muster: leave Wake-on-LAN alone\nWOL_DISABLE=N\n' > "$ROOT/etc/tlp.d/50-muster-wol.conf"
        [ -z "$main" ] || sed -i.muster-bak 's/^[[:space:]]*WOL_DISABLE=.*/WOL_DISABLE=N/' "$ROOT/etc/tlp.conf"
        if [ -z "$ROOT" ]; then tlp start >/dev/null 2>&1 || true; "${ET:-/usr/sbin/ethtool}" -s "$IFACE" wol g 2>/dev/null || true; fi
      fi
    fi
  else say "  TLP: not installed"; fi
  # BIOS settings, readable and writable from Linux on Dell machines (dell-wmi-sysman)
  [ -n "$ROOT" ] || [ $(id -u) -ne 0 ] || modprobe dell_wmi_sysman 2>/dev/null || true
  FW="$ROOT/sys/class/firmware-attributes/dell-wmi-sysman"
  if [ ! -d "$FW/attributes" ]; then
    say "  BIOS: cannot be checked here. Look in setup: Wake on LAN on; Deep Sleep / ErP / power saving when off: disabled"
  else
    for spec in DeepSleepCtrl:Disabled WakeOnLan:LanOnly; do
      a=${spec%:*}; want=${spec#*:}; f="$FW/attributes/$a/current_value"
      [ -e "$f" ] || continue
      cur=$(cat "$f" 2>/dev/null) || cur=""
      if [ -z "$cur" ]; then say "  BIOS $a: cannot be read (run with sudo)"; continue; fi
      bad=0; if [ $a = DeepSleepCtrl ]; then [ "$cur" = Disabled ] || bad=1; else case $cur in Disabled|WlanOnly) bad=1;; esac; fi
      if [ $bad -eq 0 ]; then say "  BIOS $a: ok ($cur)"
      elif [ $FIX != bios ]; then say "  BIOS $a: PROBLEM: $cur, should be $want. Change it in BIOS setup, or re-run with --fix bios"
      elif [ "$(cat "$FW/authentication/Admin/is_enabled" 2>/dev/null)" = 1 ]; then say "  BIOS $a: PROBLEM: $cur. A BIOS admin password is set: change it to $want in BIOS setup"
      elif [ $APPLY -eq 0 ]; then say "  BIOS $a: would change $cur to $want"
      elif echo "$want" 2>/dev/null > "$f"; then say "  BIOS $a: changed $cur to $want (takes effect after a reboot)"
      else say "  BIOS $a: PROBLEM: could not change $cur; set $want in BIOS setup"; fi
    done
  fi
fi

# ---- 5. stage Muster
say "== 5. Muster"
if [ -f "$HERE/../muster" ]; then
  say "  copying muster, muster_client.py and nodes.conf.example to $HOME_DIR/muster"
  if [ $APPLY -eq 1 ]; then
    mkdir -p "$HOME_DIR/muster"
    for f in muster muster_client.py nodes.conf.example; do   # -ef: cloned straight into ~/muster, nothing to copy
      [ ! -f "$HERE/../$f" ] || [ "$HERE/../$f" -ef "$HOME_DIR/muster/$f" ] || cp "$HERE/../$f" "$HOME_DIR/muster/$f"
    done
    t=$(git -c safe.directory="$HERE/.." -C "$HERE/.." log -1 --format=%ct -- muster muster_client.py install 2>/dev/null) || t=""
    if [ -n "$t" ]; then echo "$t" > "$HOME_DIR/muster/muster.version"
      { echo "repo=$(git -c safe.directory="$HERE/.." -C "$HERE/.." remote get-url origin 2>/dev/null)"
        b=$(git -c safe.directory="$HERE/.." -C "$HERE/.." branch --show-current 2>/dev/null) || b=""; [ -z "$b" ] || echo "branch=$b"
      } > "$HOME_DIR/muster/muster.source"; fi
    chmod +x "$HOME_DIR/muster/muster"; own "$HOME_DIR/muster" "$HOME_DIR/muster/"*
  fi
else say "  this script is not inside a Muster checkout: from a machine that has Muster, run: muster sync --code"; fi

# ---- 6. the machine list
[ $WOL -eq 1 ] || PO=0   # idle power-off needs a way to wake the machine again
HN=$(hostname | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-')
OPTS="prio=$PRIO wol=$([ $WOL -eq 1 ] && echo yes || echo no)"; [ "$PO" -gt 0 ] && OPTS="$OPTS poweroff=$PO"
if [ -n "$STORE" ]; then
  OPTS="$OPTS store=$STORE"; [ $STOREMODE = require ] && OPTS="$OPTS store-mode=require"
  STORE_AT="$ROOT$STORE"
  # only the folder itself is made: a missing parent usually means the drive is not mounted
  if [ ! -d "$STORE_AT" ] && [ ! -d "$(dirname "$STORE_AT")" ]; then say "  store: $(dirname "$STORE") is not there (is the drive mounted?): folder not made"; FAILED=1
  elif [ $APPLY -eq 1 ]; then mkdir -p "$STORE_AT" && touch "$STORE_AT/.muster-store" && own "$STORE_AT" "$STORE_AT/.muster-store"; say "  store: $STORE is ready"
  else say "  would make $STORE for programs' files"; fi
fi
LINE="$HN  ${MAC:-<mac>}  ${IP:-<ip>}  $USER_NAME  $OPTS"
CONF="$HOME_DIR/muster/nodes.conf"; RD="${MUSTER_REMOTE_DIR:-muster}"
DEST=""; [ -z "$JOIN" ] || case $JOIN in *@*) DEST=$JOIN;; *) DEST="$USER_NAME@$JOIN";; esac
asuser(){ if [ "$(id -un)" = "$USER_NAME" ]; then "$@"; else sudo -u "$USER_NAME" -H "$@"; fi; }
rsh(){ asuser ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new "$DEST" "$@"; }
# merge FILE: the list with this machine's line replaced (same name or MAC; `down` is kept) or added
merge(){ awk -v n="$HN" -v m="$MAC" -v line="$LINE" '
  $1!~/^#/ && NF && ($1==n || tolower($2)==tolower(m)) { if(!done){ d=""; for(i=5;i<=NF;i++) if($i=="down") d=" down"; print line d; done=1 }; next }
  { print } END { if(!done) print line }' "$1"; }
clash(){ awk -v n="$HN" -v m="$MAC" '$1==n && tolower($2)!=tolower(m){f=1} END{exit !f}' "$1"; }
save(){ # save NEWFILE: install it as this machine's list, keeping the old one as nodes.conf.bak
  if [ -f "$CONF" ]; then cmp -s "$1" "$CONF" && return 0; cp -p "$CONF" "$CONF.bak"; fi
  cp "$1" "$CONF"; chmod 644 "$CONF"; own "$CONF"; }
join_cluster(){
  local key="$HOME_DIR/.ssh/id_ed25519" theirs
  if [ ! -f "$key" ]; then
    asuser mkdir -p -m 700 "$HOME_DIR/.ssh" && asuser ssh-keygen -q -t ed25519 -N "" -C "muster:$HN" -f "$key" || return 1
  fi
  if ! rsh -o BatchMode=yes true 2>/dev/null; then
    say "  $DEST does not accept this machine's key yet: enter its password once"
    asuser ssh-copy-id -o StrictHostKeyChecking=accept-new -i "$key.pub" "$DEST" || return 1
  fi
  rsh "cat $RD/nodes.conf" > "$TMPD/theirs" || { say "  $DEST has no $RD/nodes.conf: run setup-node.sh on that machine first"; return 1; }
  if clash "$TMPD/theirs"; then say "  the cluster already has another machine called $HN: rename this one, or delete the old line there"; return 1; fi
  # let that machine log in here, so it can set up the logins between all the others
  theirs=$(rsh 'f=~/.ssh/id_ed25519.pub; [ -f $f ] || ssh-keygen -q -t ed25519 -N "" -C muster -f ~/.ssh/id_ed25519; cat $f') || return 1
  [[ $theirs =~ ^ssh-ed25519\ ([A-Za-z0-9+/=]+) ]] || { say "  $DEST sent no usable ssh key"; return 1; }
  theirs=${BASH_REMATCH[1]}
  grep -qsF "$theirs" "$HOME_DIR/.ssh/authorized_keys" || echo "ssh-ed25519 $theirs muster:${DEST#*@}" >> "$HOME_DIR/.ssh/authorized_keys"
  chmod 600 "$HOME_DIR/.ssh/authorized_keys"; own "$HOME_DIR/.ssh" "$HOME_DIR/.ssh/authorized_keys"
  merge "$TMPD/theirs" > "$TMPD/new"
  rsh "cd $RD && cat > nodes.conf.new && cp -p nodes.conf nodes.conf.bak && mv nodes.conf.new nodes.conf" < "$TMPD/new" || return 1
  save "$TMPD/new"
  say "  added to the cluster list here and on $DEST; now sharing logins and the list with the machines that are on"
  rsh "$RD/muster keys --apply" || say "  some logins are not set up yet (above): on $DEST run '$RD/muster keys --apply' when those machines are on"
  rsh "$RD/muster sync" || say "  some machines did not get the list: on $DEST run '$RD/muster sync' when they are on"
}

say "== 6. Machine list"
JOINED=0
if [ -z "$MAC" ] || [ -z "$IP" ]; then
  say "  no MAC or IP address found (use --iface): nothing written. Line to complete: $LINE"
  [ $APPLY -eq 0 ] || FAILED=1
elif [ $APPLY -eq 0 ]; then
  say "  this machine's line: $LINE"
  if [ -n "$DEST" ]; then say "  would fetch the list from $DEST, add this line, and send it back"; else say "  would write it to $CONF"; fi
else
  mkdir -p "$HOME_DIR/muster"; own "$HOME_DIR/muster"; TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
  say "  $LINE"
  if [ -n "$DEST" ]; then
    if join_cluster; then JOINED=1
    else say "  NOT joined. Fix the problem above and run again with --join $JOIN"; FAILED=1; fi
  else
    if [ -f "$CONF" ]; then cp "$CONF" "$TMPD/old"; else echo "# name   mac   host   ssh-user   [options]" > "$TMPD/old"; fi
    if clash "$TMPD/old"; then say "  $CONF has another machine called $HN: left unchanged"; FAILED=1
    else merge "$TMPD/old" > "$TMPD/new"; save "$TMPD/new"; say "  written to $CONF"; fi
  fi
fi

# ---- report
say; say "== Done$([ $APPLY -eq 0 ] && echo ' (preview only: nothing was changed; add --apply to do it)')"
if [ $APPLY -eq 1 ] && [ -z "$DEST" ] && [ $FAILED -eq 0 ]; then
  say "To add another machine, run this setup on it with:  --join $USER_NAME@${IP:-<ip>}"
elif [ $JOINED -eq 1 ]; then say "This machine is in the cluster. Check it from any machine with: ~/$RD/muster doctor"; fi
if [ "$PO" -gt 0 ] && [ "$SUDO" = none ]; then say "  Note: poweroff=$PO needs a sudo rule for 'systemctl poweroff' (re-run with --sudo poweroff or all). Muster only powers it off after a verified wake."; fi
say "To let the image-repair worker pool use it, run this from the toolkit folder on the machine that has it:"
say "  python3 pool_probe.py ${IP:-<ip>} --user $USER_NAME --add"
say "Give this machine a fixed address (router DHCP reservation), or the IP above can change."
exit $FAILED
