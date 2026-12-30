#!/usr/bin/env bash
# Tests install/setup-wsl.sh with stand-ins for Windows and setup-node.sh (nothing real changes): ./test/wsl-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/install" "$T/root/etc" "$T/win" "$T/temp" "$T/bin"
cp "$HERE/../install/setup-wsl.sh" "$T/install/"; S="$T/install/setup-wsl.sh"
printf '#!/bin/sh\necho "setup-node $*" >> "%s/calls"\n' "$T" > "$T/install/setup-node.sh"
cat > "$T/bin/ps" <<E
#!/bin/sh
for a; do c="\$a"; done
case "\$c" in
  *OSVersion*) cat "$T/build";;
  *WindowsIdentity*) echo 'PC\\Dan';;
  *Get-Service*) cat "$T/sshd";;
  *Start-Process*) echo elevate >> "$T/calls"; [ -e "$T/deny" ] || printf 'firewall ok\r\ntask ok\r\n' > "$T/temp/muster-wsl-result.txt";;
esac
E
chmod +x "$T/install/setup-node.sh" "$T/bin/ps" "$S"; echo 26100 > "$T/build"; : > "$T/sshd"
export MUSTER_SETUP_ROOT="$T/root" MUSTER_WSL_PS="$T/bin/ps" MUSTER_WSL_WINHOME="$T/win" MUSTER_WSL_WINTEMP="$T/temp"
export MUSTER_WSL_KERNEL=5.15.167.4-microsoft-standard-WSL2 MUSTER_WSL_SYSTEMD=yes WSL_DISTRO_NAME=Ubuntu-24.04
pass=0; fail=0; ok(){ if [ "$2" = 0 ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
printf '[wsl2]\r\nmemory=8GB\r\nnetworkingMode=nat\r\n[experimental]\r\nx=1\r\n' > "$T/win/.wslconfig"
printf '[user]\ndefault=dan\n' > "$T/root/etc/wsl.conf"; cp "$T/win/.wslconfig" "$T/orig"

"$S" > "$T/prev" 2>&1; cmp -s "$T/orig" "$T/win/.wslconfig" && ! grep -q elevate "$T/calls" 2>/dev/null && ! grep -q systemd "$T/root/etc/wsl.conf" && ! grep -q -- --apply "$T/calls"; ok "preview changes nothing" $?
MUSTER_WSL_KERNEL=6.12.0-amd64 "$S" >/dev/null 2>&1; [ $? -eq 1 ]; ok "refuses a normal Linux machine" $?
MUSTER_WSL_KERNEL=4.4.0-19041-Microsoft "$S" >/dev/null 2>&1; [ $? -eq 1 ]; ok "refuses WSL 1" $?
MUSTER_WSL_SYSTEMD=no "$S" --apply > "$T/o1" 2>&1; [ $? -eq 3 ] && grep -q "wsl --shutdown" "$T/o1"; ok "without systemd: enables it, then stops and says to restart" $?
grep -q '^default=dan' "$T/root/etc/wsl.conf" && grep -A1 '^\[boot\]' "$T/root/etc/wsl.conf" | grep -q systemd=true; ok "wsl.conf keeps what was there" $?
"$S" --apply > "$T/o2" 2>&1; ok "--apply succeeds" $?
grep -q "setup-node --apply --no-wol --yes --prio 1 --sudo all" "$T/calls"; ok "runs setup-node without Wake-on-LAN" $?
W=$(tr -d '\r' < "$T/win/.wslconfig"); grep -qx networkingMode=mirrored <<<"$W" && ! grep -q =nat <<<"$W" && grep -qx memory=8GB <<<"$W" && grep -qx x=1 <<<"$W" && grep -qx vmIdleTimeout=-1 <<<"$W"; ok "sets mirrored networking and keeps other settings" $?
[ "$(sed -n '/experimental/,$p' <<<"$W" | grep -c Idle)" = 0 ]; ok "...in the [wsl2] section" $?
cmp -s "$T/orig" "$T/win/.wslconfig.before-muster"; ok "keeps the old .wslconfig" $?
P=$(cat "$T/temp/muster-wsl-admin.ps1"); grep -q "LocalPorts 22" <<<"$P" && grep -q "wsl.exe -d Ubuntu-24.04 --exec sleep infinity" <<<"$P" && grep -qF "'PC\\Dan'" <<<"$P"; ok "admin script has the firewall rule and keep-running task" $?
grep -q "wsl --shutdown" "$T/o2" && grep -q "wol=no" "$T/o2" && ! grep -q "poweroff=" "$T/o2"; ok "lists what is left to do; cluster list line has wol=no and no poweroff" $?
"$S" --apply > "$T/o3" 2>&1; ! grep -q "Restart WSL so" "$T/o3"; ok "running again changes nothing in .wslconfig" $?
touch "$T/deny"; echo Running > "$T/sshd"; "$S" --apply > "$T/o4" 2>&1
grep -q "permission was not given" "$T/o4" && grep -q "OpenSSH Server is running" "$T/o4"; ok "says so when permission is refused or Windows sshd is in the way" $?
rm "$T/deny"; echo 19045 > "$T/build"; cp "$T/orig" "$T/win/.wslconfig"; "$S" --apply > "$T/o5" 2>&1
grep -q "Update Windows" "$T/o5" && ! grep -q mirrored "$T/win/.wslconfig"; ok "older Windows: no mirrored mode, and says why" $?
"$S" --apply --user bob > "$T/o6" 2>&1; grep -q -- "--user bob" "$T/calls" && grep -q "ssh-copy-id bob@" "$T/o6"; ok "--user sets the account everywhere" $?
"$S" --user root >/dev/null 2>&1; [ $? -eq 1 ]; ok "refuses root as the Muster account" $?
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
