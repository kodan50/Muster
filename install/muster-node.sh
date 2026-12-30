# muster-node.sh - sourced, not run. Makes MSYS2's bash on a Windows PC answer what Muster asks of a Linux machine.
# Used by muster-native.sh (this PC calling) and muster-shell.sh (other machines logging in to this PC).
export PATH="/usr/bin:$PATH:/c/Windows/System32/OpenSSH"

# Windows' ssh fails without a word if these are not set, and MSYS2 does not always pass them on
[ -n "${PROGRAMDATA:-}" ] || export PROGRAMDATA="$(cygpath -w -F 35)"
[ -n "${USERPROFILE:-}" ] || export USERPROFILE="$(cygpath -w -F 40)"
# without these, Windows' Python launcher can install a second Python into whatever folder it is run from
[ -n "${LOCALAPPDATA:-}" ] || export LOCALAPPDATA="$(cygpath -w -F 28)"
[ -n "${APPDATA:-}" ] || export APPDATA="$(cygpath -w -F 26)"
export HOME="$(cygpath -u "$USERPROFILE")"      # ~/.muster, ~/.ssh and ~/muster are the Windows ones
export MUSTER_WINROOT="$(cygpath -u "${SYSTEMROOT:-C:\\Windows}")"
export MUSTER_WINSSH="$MUSTER_WINROOT/System32/OpenSSH/ssh.exe"

# MSYS2_ARG_CONV_EXCL: without it MSYS2 rewrites /paths inside the commands sent to the Linux machines.
# -n at a keyboard: Windows' ssh otherwise waits for Enter after the remote command has ended.
ssh(){ if [ -t 0 ]; then MSYS2_ARG_CONV_EXCL='*' "$MUSTER_WINSSH" -n "$@"; else MSYS2_ARG_CONV_EXCL='*' "$MUSTER_WINSSH" "$@"; fi; }
export -f ssh

# Never the WindowsApps "python" entries: they are Store shortcuts that hang or do nothing under MSYS2.
MUSTER_WINPY=""
while IFS= read -r w; do
  [[ $w != */WindowsApps/* ]] && timeout -k 2 10 "$w" -c '' </dev/null >/dev/null 2>&1 && { MUSTER_WINPY=$w; break; }
done < <(type -aP python3 python)
export MUSTER_WINPY
# defined even with no Python found, so that the Store shortcut can never be run by name (wake needs Python)
python3(){
  [ -n "$MUSTER_WINPY" ] || { echo "muster: no Python found on this PC (install it from python.org)" >&2; return 127; }
  ( set -o pipefail; "$MUSTER_WINPY" "$@" | tr -d '\r' )   # Windows Python ends lines with CR LF
}
export -f python3

muster_ps(){ "$MUSTER_WINROOT/System32/WindowsPowerShell/v1.0/powershell.exe" -NoProfile -NonInteractive -Command "$1" </dev/null | tr -d '\r'; }
# Windows has no load average: CPU use now, as "number of busy processors", so MUSTER_BUSY_LOAD means the same
muster_load(){
  local p; p=$(muster_ps '[int](Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average')
  [[ $p =~ ^[0-9]+$ ]] || return 1
  awk -v p="$p" -v n="$(nproc)" 'BEGIN{printf "%.2f\n", p*n/100}'
}
muster_os(){ muster_ps '(Get-CimInstance Win32_OperatingSystem).Caption'; }
lscpu(){ echo "Model name: $(sed -n 's/^model name[^:]*: *//p' /proc/cpuinfo | head -1)"; }
export -f muster_ps muster_load muster_os lscpu
