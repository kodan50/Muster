#!/usr/bin/env bash
# setup-wsl.sh - make a WSL 2 distro a Muster node. Run INSIDE WSL, as your normal user (not with sudo).
#   ./install/setup-wsl.sh             preview: shows what it would do, changes nothing
#   ./install/setup-wsl.sh --apply     do it (asks for your sudo password, and Windows asks for permission once)
# Options: --authorize-key KEY|FILE  --prio N (default 1: a Windows PC is usually someone's workstation)
#          --sudo none|poweroff|all (default all; this is root inside WSL only, never on Windows)
#          --user NAME  the WSL account Muster logs in as (needed when run as root, as setup-wsl.cmd does)
# On Windows you can just double-click setup-wsl.cmd, which runs this for you (no sudo password needed).
# No Wake-on-LAN and no power-off for WSL machines: Windows owns the network card and the power button.
# Whatever a script cannot do is listed at the end. It is safe to run again (and needed after `wsl --shutdown`).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
APPLY=0; KEY=""; PRIO=1; SUDO=all; RUN_USER=""
while [ $# -gt 0 ]; do case $1 in
  --apply) APPLY=1; shift;; --authorize-key) KEY=${2:-}; shift 2;; --prio) PRIO=${2:-}; shift 2;; --sudo) SUDO=${2:-}; shift 2;; --user) RUN_USER=${2:-}; shift 2;;
  *) echo "unknown option: $1" >&2; exit 2;; esac; done
[[ $PRIO =~ ^[0-9]+$ ]] || { echo "--prio must be a whole number" >&2; exit 2; }
case $SUDO in none|poweroff|all) ;; *) echo "--sudo must be none, poweroff or all" >&2; exit 2;; esac

ROOT="${MUSTER_SETUP_ROOT:-}"   # tests: files are written under this root, no real sudo
KERNEL="${MUSTER_WSL_KERNEL:-$(uname -r)}"
PS="${MUSTER_WSL_PS:-/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}"
TODO=(); todo(){ TODO+=("$1"); }
say(){ echo "$*"; }

case ${KERNEL,,} in
  *microsoft-standard*|*wsl2*) ;;
  *microsoft*) echo "This is WSL 1. Muster needs WSL 2. In Windows PowerShell run:  wsl --set-version ${WSL_DISTRO_NAME:-<distro>} 2" >&2; exit 1;;
  *) echo "This is not WSL. Use install/setup-node.sh on a normal Linux machine." >&2; exit 1;;
esac
if [ -z "$RUN_USER" ]; then
  [ "$(id -u)" -ne 0 ] || [ -n "$ROOT" ] || { echo "run this as your normal user, without sudo (or name the account with --user)" >&2; exit 1; }
  RUN_USER=$(id -un)
fi
[[ $RUN_USER =~ ^[a-z_][a-z0-9_-]*$ ]] && [ "$RUN_USER" != root ] || { echo "Muster needs a normal WSL user, not '$RUN_USER'" >&2; exit 1; }
DISTRO="${WSL_DISTRO_NAME:-}"
[[ $DISTRO =~ ^[A-Za-z0-9._-]+$ ]] || { echo "cannot tell which WSL distro this is (WSL_DISTRO_NAME='$DISTRO')" >&2; exit 1; }
root(){ if [ -n "$ROOT" ] || [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
winps(){ "$PS" -NoProfile -NonInteractive -Command "$1" 2>/dev/null | tr -d '\r'; }

# set_ini <file> <section> <key> <value>: prints the file with that one setting; everything else is kept
set_ini(){
  awk -v s="[$2]" -v k="$3" -v v="$4" '
    { sub(/\r$/,"") }
    /^[ \t]*\[/ { if (in_s && !done) { print k "=" v; done=1 }; h=$0; gsub(/[ \t]/,"",h); in_s=(tolower(h)==tolower(s)); if (in_s) seen=1; print; next }
    in_s { l=$0; sub(/^[ \t]*/,"",l); split(l,p,/[ \t]*=/); if (tolower(p[1])==tolower(k)) { if (!done) print k "=" v; done=1; next } }
    { print }
    END { if (!done) { if (!seen) print s; print k "=" v } }' "$1"
}

[ -x "$PS" ] || command -v "$PS" >/dev/null 2>&1 || { echo "cannot run Windows PowerShell from here ($PS). Is Windows interop turned off in /etc/wsl.conf?" >&2; exit 1; }

# ---- 1. systemd (ssh needs it to start by itself)
say "== 1. systemd in WSL"
WC="$ROOT/etc/wsl.conf"; CUR=$(cat "$WC" 2>/dev/null || true)
NEW=$(set_ini <(printf '%s' "${CUR:+$CUR$'\n'}") boot systemd true)
SYSTEMD=${MUSTER_WSL_SYSTEMD:-$([ -d /run/systemd/system ] && echo yes || echo no)}
if [ "$NEW" != "$CUR" ]; then
  say "  turning on systemd in /etc/wsl.conf"
  if [ $APPLY -eq 1 ]; then root mkdir -p "$(dirname "$WC")"; printf '%s\n' "$NEW" | root tee "$WC" >/dev/null || exit 1; fi
else say "  already set"; fi
if [ "$SYSTEMD" != yes ]; then
  if [ $APPLY -eq 1 ]; then
    say; say "== STOP: WSL must be restarted before anything else can be set up."
    say "  1. In Windows PowerShell:  wsl --shutdown"
    say "  2. Open WSL again and run this script again with --apply."
    exit 3
  fi
  say "  (systemd is not running yet: --apply stops here and asks you to restart WSL)"
fi

# ---- 2. the Linux side, same as any node, without Wake-on-LAN
say "== 2. Linux side (setup-node.sh, no Wake-on-LAN)"
ARGS=(--no-wol --yes --prio "$PRIO" --sudo "$SUDO"); [ -n "$KEY" ] && ARGS+=(--authorize-key "$KEY")
if [ $APPLY -eq 1 ]; then
  root bash "$HERE/setup-node.sh" --apply "${ARGS[@]}" --user "$RUN_USER" || { echo "setup-node.sh failed: see above" >&2; exit 1; }
else bash "$HERE/setup-node.sh" "${ARGS[@]}" --user "$RUN_USER" || true; fi

# ---- 3. Windows: .wslconfig
say "== 3. Windows settings file (.wslconfig)"
BUILD=$(winps '[Environment]::OSVersion.Version.Build' | tail -1)
if ! [[ $BUILD =~ ^[0-9]+$ ]] || [ "$BUILD" -lt 22621 ]; then
  say "  Windows build ${BUILD:-unknown}: mirrored networking needs Windows 11 22H2 (build 22621) or newer"
  todo "Update Windows to 11 22H2 or newer. Until then other machines cannot reach this one, so do not add it to the cluster."
  MIRROR=0
else MIRROR=1; fi
WINHOME="${MUSTER_WSL_WINHOME:-}"
[ -n "$WINHOME" ] || WINHOME=$(wslpath -u "$(winps '$env:USERPROFILE' | tail -1)" 2>/dev/null || true)
CHANGED=0
if [ -z "$WINHOME" ] || [ ! -d "$WINHOME" ]; then
  say "  cannot find your Windows user folder"
  todo "In %UserProfile%\\.wslconfig, under [wsl2], add:  networkingMode=mirrored  and  vmIdleTimeout=-1"
else
  F="$WINHOME/.wslconfig"; CUR=$(tr -d '\r' < "$F" 2>/dev/null || true)
  T=$(mktemp); printf '%s' "${CUR:+$CUR$'\n'}" > "$T"
  if [ $MIRROR -eq 1 ]; then set_ini "$T" wsl2 networkingMode mirrored > "$T.2"; mv "$T.2" "$T"; fi
  set_ini "$T" wsl2 vmIdleTimeout -1 > "$T.2"; mv "$T.2" "$T"
  if [ "$(cat "$T")" != "$CUR" ]; then
    CHANGED=1; say "  updating $F (the old one is kept as .wslconfig.before-muster)"
    if [ $APPLY -eq 1 ]; then
      [ -f "$F" ] && [ ! -f "$F.before-muster" ] && cp "$F" "$F.before-muster"
      sed 's/$/\r/' "$T" > "$F"
    fi
  else say "  already set"; fi
  rm -f "$T"
fi

# ---- 4. Windows: firewall and keep-running task (needs Windows administrator permission)
say "== 4. Windows firewall rule and keep-running task"
WINUSER=$(winps '[System.Security.Principal.WindowsIdentity]::GetCurrent().Name' | tail -1)
WINUSER=${WINUSER//\'/\'\'}
ADMIN_PS=$(cat <<PS1
\$ErrorActionPreference = 'Stop'
\$log = Join-Path \$PSScriptRoot 'muster-wsl-result.txt'
'' | Set-Content \$log
try {
  if (-not (Get-NetFirewallHyperVRule -Name 'MusterSSH' -ErrorAction SilentlyContinue)) {
    New-NetFirewallHyperVRule -Name 'MusterSSH' -DisplayName 'Muster SSH into WSL' -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol TCP -LocalPorts 22 | Out-Null
  }
  'firewall ok' | Add-Content \$log
} catch { "firewall failed: \$_" | Add-Content \$log }
try {
  \$a = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless wsl.exe -d $DISTRO --exec sleep infinity'
  \$t = New-ScheduledTaskTrigger -AtLogOn -User '$WINUSER'
  \$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
  Register-ScheduledTask -TaskName 'Muster keep WSL running ($DISTRO)' -Action \$a -Trigger \$t -Settings \$s -User '$WINUSER' -Force | Out-Null
  Start-ScheduledTask -TaskName 'Muster keep WSL running ($DISTRO)'
  'task ok' | Add-Content \$log
} catch { "task failed: \$_" | Add-Content \$log }
PS1
)
say "  allow SSH (TCP 22) into WSL, and start '$DISTRO' when you sign in to Windows"
if [ $APPLY -eq 1 ]; then
  WT="${MUSTER_WSL_WINTEMP:-}"; [ -n "$WT" ] || WT=$(wslpath -u "$(winps '$env:TEMP' | tail -1)" 2>/dev/null || true)
  if [ -z "$WT" ] || [ ! -d "$WT" ]; then
    todo "Could not reach the Windows temp folder, so the firewall rule and keep-running task were NOT set up."
  else
    printf '%s\n' "$ADMIN_PS" | sed 's/$/\r/' > "$WT/muster-wsl-admin.ps1"; rm -f "$WT/muster-wsl-result.txt"
    WP=$(wslpath -w "$WT/muster-wsl-admin.ps1" 2>/dev/null || echo "$WT/muster-wsl-admin.ps1")
    say "  Windows will now ask for permission: choose Yes"
    winps "Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"${WP//\'/\'\'}\"'" >/dev/null
    RES=$(tr -d '\r' < "$WT/muster-wsl-result.txt" 2>/dev/null || true)
    if [ -z "$RES" ]; then todo "Windows permission was not given. Run this in an administrator PowerShell:  powershell -ExecutionPolicy Bypass -File \"$WP\""
    else
      echo "$RES" | sed '/^$/d; s/^/  /'
      grep -q '^firewall ok' <<<"$RES" || todo "The firewall rule failed. Allow inbound TCP 22 to WSL in Windows (Hyper-V firewall)."
      grep -q '^task ok' <<<"$RES" || todo "The keep-running task failed. Without it WSL stops when you close its window, and Muster sees the machine as off."
    fi
  fi
fi

# ---- 5. things to look at, and what only you can do
[ "$(winps "(Get-Service sshd -ErrorAction SilentlyContinue).Status" | tail -1)" = Running ] && \
  todo "Windows' own OpenSSH Server is running and will take port 22. In administrator PowerShell:  Stop-Service sshd; Set-Service sshd -StartupType Disabled"
[ $CHANGED -eq 1 ] && todo "Restart WSL so the new .wslconfig applies: in PowerShell run  wsl --shutdown , then  Start-ScheduledTask -TaskName 'Muster keep WSL running ($DISTRO)'"
todo "Stop Windows from sleeping while plugged in (Settings > System > Power), or the machine drops off the network."
todo "After a Windows restart, someone has to sign in before WSL starts."
todo "Give this PC a fixed address (router DHCP reservation)."
IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
IF=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
MAC=$(cat "/sys/class/net/$IF/address" 2>/dev/null || true)
NAME=$(hostname | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-')
todo "On a machine that already has Muster, add this line to the cluster (take the address and MAC from ipconfig /all if they look wrong; an address starting 172. means mirrored mode is not on yet):
       $NAME  ${MAC:-<mac>}  ${IP:-<ip>}  $RUN_USER  prio=$PRIO wol=no
     then, on that machine:  ssh-copy-id $RUN_USER@${IP:-<ip>}   muster keys --apply   muster sync --code"

say; say "== Done$([ $APPLY -eq 0 ] && echo ' (preview only: nothing was changed; add --apply to do it)')"
say "Wake-on-LAN and power-off are not used on WSL machines."
say; say "== What you still need to do"
i=1; for t in "${TODO[@]}"; do say "  $i. $t"; i=$((i+1)); done
