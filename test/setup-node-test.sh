#!/usr/bin/env bash
# Tests install/setup-node.sh --apply with stubbed apt-get/systemctl/ethtool under a temp root (nothing real changes).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; S="$HERE/../install/setup-node.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/home"
printf '#!/bin/sh\necho "$0 $*" >> "%s/calls"\nexit 0\n' "$T" > "$T/bin/apt-get"
printf '#!/bin/sh\n[ "$1" = list-unit-files ] && { echo "ssh.service enabled enabled"; exit 0; }\necho "$0 $*" >> "%s/calls"\nexit 0\n' "$T" > "$T/bin/systemctl"
chmod +x "$T/bin/apt-get" "$T/bin/systemctl"
cat > "$T/bin/ethtool" <<'E'
#!/bin/sh
[ "$1" = "-s" ] && echo "$0 $*" >> "$(dirname "$0")/../calls"
printf 'Settings for %s:\n\tSupports Wake-on: pumbg\n\tWake-on: g\n' "$2"
E
chmod +x "$T/bin/ethtool"
export PATH="$T/bin:$PATH" MUSTER_SETUP_ROOT="$T"
IF=$(ip route show default | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
ssh-keygen -q -t ed25519 -N "" -f "$T/k"
pass=0; fail=0; ok(){ if [ "$2" = 0 ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
U=$(id -un); H=$(getent passwd "$U" | cut -d: -f6)
mkdir -p "$T$H"
"$S" > "$T/prev.txt" 2>&1; [ ! -e "$T/calls" ] && [ ! -e "$T/etc" ]; ok "preview changes nothing and runs nothing" $?
"$S" --apply --authorize-key "$T/k.pub" > "$T/out.txt" 2>&1; ok "--apply succeeds" $?
grep -q "apt-get install -y -qq ffmpeg" "$T/calls"; ok "installs the job tools (ffmpeg)" $?
: > "$T/c2"; cp "$T/calls" "$T/c2"; : > "$T/calls"; "$S" --apply --yes --no-tools >/dev/null 2>&1; ! grep -q ffmpeg "$T/calls"; ok "--no-tools skips them" $?; cp "$T/c2" "$T/calls"
grep -q "apt-get install.*openssh-server.*openssh-client.*ethtool" "$T/calls"; ok "installs packages, including the ssh client and ethtool" $?
grep -q "systemctl enable --now ssh" "$T/calls"; ok "enables the ssh service" $?
grep -q "^ExecStart=.*ethtool -s $IF wol g" "$T/etc/systemd/system/muster-wol.service"; ok "writes the Wake-on-LAN unit" $?
[ -x "$T/usr/lib/systemd/system-shutdown/muster-wol" ] && grep -q "wol g" "$T/usr/lib/systemd/system-shutdown/muster-wol"; ok "installs the shutdown hook that re-arms Wake-on-LAN" $?
grep -qF "$(cut -d' ' -f2 "$T/k.pub")" "$T$H/.ssh/authorized_keys" && [ "$(stat -c %a "$T$H/.ssh/authorized_keys")" = 600 ]; ok "authorises the key with mode 600" $?
[ -x "$T$H/muster/muster" ] && [ -f "$T$H/muster/muster_client.py" ]; ok "stages Muster" $?
"$S" --apply --authorize-key "$T/k.pub" >/dev/null 2>&1; [ "$(wc -l < "$T$H/.ssh/authorized_keys")" = 1 ]; ok "running again does not duplicate the key" $?
"$S" --apply --authorize-key "not a key; touch $T/pwned" >/dev/null 2>&1; [ $? -eq 2 ] && [ ! -e "$T/pwned" ]; ok "a bad key is rejected" $?
grep -q "wol=yes" "$T/out.txt"; ok "prints the nodes.conf line" $?
"$S" --apply --no-wol > "$T/o2.txt" 2>&1; ! grep -q "installing .*muster-wol" "$T/o2.txt"; ok "--no-wol skips Wake-on-LAN" $?
grep -qx "$U ALL=(ALL) NOPASSWD: ALL" "$T/etc/sudoers.d/muster" && [ "$(stat -c %a "$T/etc/sudoers.d/muster")" = 440 ]; ok "default sudo rule is full passwordless root, mode 440" $?
"$S" --apply --sudo poweroff >/dev/null 2>&1; grep -q "NOPASSWD: .*systemctl poweroff" "$T/etc/sudoers.d/muster" && ! grep -q "NOPASSWD: ALL" "$T/etc/sudoers.d/muster"; ok "--sudo poweroff narrows it to poweroff only" $?
[ ! -e "$T/etc/sudoers.d/muster.new" ]; ok "no temp sudoers file left behind" $?
rm -f "$T/etc/sudoers.d/muster"; "$S" --apply --sudo none >/dev/null 2>&1; [ ! -e "$T/etc/sudoers.d/muster" ]; ok "--sudo none writes no rule" $?
"$S" --apply --sudo bogus >/dev/null 2>&1; [ $? -eq 2 ]; ok "a bad --sudo value is rejected" $?
C="$T$H/muster/nodes.conf"; HN=$(hostname | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-')
rm -f "$C"; "$S" --apply --yes >/dev/null 2>&1; "$S" --apply --yes --prio 4 >/dev/null 2>&1; [ "$(grep -c "^$HN " "$C")" = 1 ] && grep -q "^$HN .*prio=4" "$C"; ok "writes its own line once, updated on a rerun" $?
# --join, with a stand-in ssh: the other machine is a folder
R="$T/remote"; mkdir -p "$R/muster" "$R/.ssh"; ssh-keygen -q -t ed25519 -N "" -f "$R/.ssh/id_ed25519"
printf '#!/bin/sh\necho "remote-muster $*" >> "%s/calls"\n' "$T" > "$R/muster/muster"; chmod +x "$R/muster/muster"
echo "node1  aa:bb:cc:dd:ee:01  192.0.2.1  $U  prio=10" > "$R/muster/nodes.conf"
cat > "$T/bin/ssh" <<E
#!/bin/bash
while [ "\$1" = -o ]; do shift 2; done
shift; while [ "\$1" = -o ]; do shift 2; done
cd "$R" && HOME="$R" bash -c "\$*"
E
chmod +x "$T/bin/ssh"
: > "$T/calls"; rm -f "$C"; "$S" --apply --yes --join 192.0.2.1 > "$T/j.txt" 2>&1; ok "--join succeeds" $?
grep -q "^node1 " "$C" && grep -q "^$HN " "$C" && cmp -s "$C" "$R/muster/nodes.conf"; ok "--join gives both machines the same list with both lines" $?
grep -qF "$(cut -d' ' -f2 "$R/.ssh/id_ed25519.pub")" "$T$H/.ssh/authorized_keys"; ok "--join lets the other machine log in here" $?
grep -q "remote-muster keys --apply" "$T/calls" && grep -q "remote-muster sync" "$T/calls"; ok "--join has the other machine share keys and the list" $?
echo "$HN  aa:bb:cc:dd:ee:99  192.0.2.9  $U" > "$R/muster/nodes.conf"; "$S" --apply --yes --join 192.0.2.1 >/dev/null 2>&1; [ $? -eq 1 ] && grep -q "ee:99" "$R/muster/nodes.conf"; ok "--join refuses a second machine with the same name" $?
rm "$R/muster/nodes.conf"; "$S" --apply --yes --join 192.0.2.1 >/dev/null 2>&1; [ $? -eq 1 ]; ok "--join fails when the other machine has no list" $?
"$S" --join '-oProxyCommand=x' >/dev/null 2>&1; [ $? -eq 2 ]; ok "a bad --join value is rejected" $?
rm -f "$T/bin/ssh"
"$S" --yes --prio 3 --poweroff 20 > "$T/o3.txt" 2>&1; grep -q "prio=3 wol=yes poweroff=20" "$T/o3.txt"; ok "--prio and --poweroff appear in the nodes.conf line" $?
"$S" --yes --no-wol --poweroff 20 > "$T/o4.txt" 2>&1; grep -q "wol=no" "$T/o4.txt" && ! grep -q "poweroff=" "$T/o4.txt"; ok "no poweroff= without Wake-on-LAN" $?
"$S" --yes > "$T/o5.txt" 2>&1; grep -q "prio=10 wol=yes" "$T/o5.txt" && ! grep -q "poweroff=" "$T/o5.txt"; ok "unattended + wakeable machine suggests prio 10, no auto power-off" $?
MUSTER_SETUP_DESKTOP=yes "$S" --yes > "$T/o6.txt" 2>&1; grep -q "prio=1 wol=yes" "$T/o6.txt"; ok "a machine with a desktop session suggests prio 1" $?
MUSTER_SETUP_ASK=1 MUSTER_SETUP_DESKTOP=no "$S" > "$T/o7.txt" 2>&1 <<<$'n\n7\n\n'; grep -q "Suggested priority 5" "$T/o7.txt" && grep -q "prio=7 wol=no" "$T/o7.txt"; ok "questions: answers n and 7 give prio=7 wol=no" $?
MUSTER_SETUP_ASK=1 MUSTER_SETUP_DESKTOP=no "$S" > "$T/o8.txt" 2>&1 <<<$'\n\n25\npoweroff\n'; grep -q "prio=10 wol=yes poweroff=25" "$T/o8.txt" && grep -q "Sudo rule (poweroff)" "$T/o8.txt"; ok "questions: empty answers take the suggestion; poweroff and sudo answers are used" $?
MUSTER_SETUP_ASK=1 "$S" --yes > "$T/o9.txt" 2>&1 </dev/null; ! grep -q "Will this machine" "$T/o9.txt"; ok "--yes never asks" $?
"$S" --prio abc >/dev/null 2>&1; [ $? -eq 2 ]; ok "a bad --prio is rejected" $?
grep -q "pool_probe.py .* --add" "$T/o5.txt"; ok "prints the pool_probe command" $?
# Wake-on-LAN blockers: TLP and Dell BIOS settings
FW="$T/sys/class/firmware-attributes/dell-wmi-sysman"
reset_blockers(){ rm -rf "$T/etc/tlp.d" "$T/etc/tlp.conf" "$FW"; mkdir -p "$T/etc/tlp.d" "$FW/attributes/DeepSleepCtrl" "$FW/attributes/WakeOnLan" "$FW/authentication/Admin"
  echo '#WOL_DISABLE=Y' > "$T/etc/tlp.conf"; echo S4AndS5 > "$FW/attributes/DeepSleepCtrl/current_value"; echo Disabled > "$FW/attributes/WakeOnLan/current_value"; echo 0 > "$FW/authentication/Admin/is_enabled"; }
deep(){ cat "$FW/attributes/DeepSleepCtrl/current_value"; }
DROP="$T/etc/tlp.d/50-muster-wol.conf"
reset_blockers; "$S" --apply --yes --fix none > "$T/b.txt" 2>&1; [ ! -e "$DROP" ] && [ "$(deep)" = S4AndS5 ] && [ "$(grep -c PROBLEM "$T/b.txt")" = 3 ]; ok "--fix none reports all three problems and changes nothing" $?
reset_blockers; "$S" --yes --fix bios > "$T/b.txt" 2>&1; [ ! -e "$DROP" ] && [ "$(deep)" = S4AndS5 ]; ok "preview changes neither TLP nor BIOS" $?
reset_blockers; "$S" --apply --yes > "$T/b.txt" 2>&1; grep -qx "WOL_DISABLE=N" "$DROP" && [ "$(deep)" = S4AndS5 ]; ok "default fixes TLP but leaves the BIOS alone" $?
reset_blockers; "$S" --apply --yes --fix bios > "$T/b.txt" 2>&1; [ "$(deep)" = Disabled ] && [ "$(cat "$FW/attributes/WakeOnLan/current_value")" = LanOnly ]; ok "--fix bios changes the BIOS settings" $?
reset_blockers; echo 1 > "$FW/authentication/Admin/is_enabled"; "$S" --apply --yes --fix bios > "$T/b.txt" 2>&1; [ "$(deep)" = S4AndS5 ] && grep -q "admin password" "$T/b.txt"; ok "a BIOS admin password is respected" $?
reset_blockers; echo 'WOL_DISABLE=Y' > "$T/etc/tlp.conf"; "$S" --apply --yes > "$T/b.txt" 2>&1; grep -qx "WOL_DISABLE=N" "$T/etc/tlp.conf"; ok "an explicit WOL_DISABLE=Y in tlp.conf is changed too" $?
"$S" --fix bogus >/dev/null 2>&1; [ $? -eq 2 ]; ok "a bad --fix value is rejected" $?
MUSTER_SETUP_ASK=1 MUSTER_SETUP_DESKTOP=yes "$S" > "$T/a.txt" 2>&1 <<<$'\nn\n\n\n\n\n'; grep -q "prio=10 wol=yes" "$T/a.txt"; ok "a desktop nobody works at is suggested as unattended" $?
"$S" --yes --unattended > "$T/a.txt" 2>&1; grep -q "prio=10" "$T/a.txt"; ok "--unattended sets the suggestion" $?
: > "$T/calls"; MUSTER_SETUP_DESKTOP=yes "$S" --apply --yes >/dev/null 2>&1; grep -q "apt-get install.*xprintidle" "$T/calls"; ok "a desktop machine gets xprintidle" $?
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
