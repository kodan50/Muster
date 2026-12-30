#!/usr/bin/env bash
# Tests `muster init`, `muster doctor` and `muster authorize` with pretend machines (fake ssh; it can refuse this
# machine's key until the key is added, and gives each pretend machine its own home folder).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home MUSTER_TEST_HOMES=1; mkdir -p "$T/bin" "$T/off" "$T/deny" "$HOME/.ssh"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_SELF=me MUSTER_CONF="$T/nodes.conf" MUSTER_STATE_DIR="$T/state" MUSTER_NO_PROMPT=1
U=$(id -un)
KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTestsOnlyxxxxxxxxxxxxxxxxxxxxx tester@pc"
echo "$KEY" > "$HOME/.ssh/id_ed25519.pub"; export MUSTER_TEST_KEY="$HOME/.ssh/id_ed25519.pub"
cat > "$MUSTER_CONF" <<C
me aa:bb:cc:00:00:01 127.0.0.1 $U
a  aa:bb:cc:00:00:02 127.0.0.2 $U
b  aa:bb:cc:00:00:03 127.0.0.3 $U
c  aa:bb:cc:00:00:04 127.0.0.4 $U wol=no
C
touch "$T/off/127.0.0.4"; touch "$T/deny/127.0.0.3"    # c is off; b refuses this machine's key
for h in 2 3; do mkdir -p "$T/nodes/127.0.0.$h/home/muster"; echo '#!/bin/sh' > "$T/nodes/127.0.0.$h/home/muster/muster"; chmod +x "$T/nodes/127.0.0.$h/home/muster/muster"; done
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T"' EXIT

# ---- doctor
out=$("$M" doctor 2>&1); rc=$?
[ $rc -eq 1 ]; ok "doctor exits 1 while a machine refuses the key" $?
echo "$out" | grep -E '^a +yes +ok ' >/dev/null; ok "a machine that answers shows login ok" $?
echo "$out" | grep -E '^b +yes +key-denied' >/dev/null; ok "a machine that refuses the key shows key-denied" $?
echo "$out" | grep -q "muster authorize --apply"; ok "...and says how to fix it" $?
echo "$out" | grep -E '^c +no +off' >/dev/null && echo "$out" | grep -q "c: switch it on by hand"; ok "an off machine with wol=no: off, switch on by hand" $?
echo "$out" | grep -q "the node me" && echo "$out" | grep -qE "^me +yes +local"; ok "...the machine itself shows as local" $?
j=$("$M" doctor --json 2>&1); echo "$j" | grep -q '"login":"key-denied"' && echo "$j" | grep -q '"ok":false'; ok "doctor --json reports the same" $?
rm -f "$T/deny/127.0.0.3"; "$M" doctor a b c >/dev/null 2>&1; [ $? -eq 0 ]; ok "all fine (an off machine is not a fault): exit 0" $?
touch "$T/deny/127.0.0.3"
rm "$T/nodes/127.0.0.2/home/muster/muster"; "$M" doctor a 2>&1 | grep -q "muster sync --code"; ok "Muster missing on a node: tells you to sync --code" $?
printf '#!/bin/sh\n' > "$T/nodes/127.0.0.2/home/muster/muster"; chmod +x "$T/nodes/127.0.0.2/home/muster/muster"

# ---- logins between machines
"$M" doctor a b 2>&1 | grep -q "^Logins between machines: all "; ok "doctor says when the machines can all log in to each other" $?
mkdir -p "$T/nomesh"; touch "$T/nomesh/127.0.0.2_127.0.0.3"; rm -f "$T/deny/127.0.0.3"
out=$("$M" doctor a b 2>&1); rc=$?; [ $rc -eq 1 ] && echo "$out" | grep -q "  a -> b$" && echo "$out" | grep -q "a: cannot log in to b with its key: muster keys --apply"; ok "a login that fails between two machines is listed with the fix, exit 1" $?
"$M" doctor a b --json 2>&1 | grep -q '{"from":"a","to":"b","ok":false}'; ok "...and is in --json" $?
rm -f "$T/nomesh/127.0.0.2_127.0.0.3"; touch "$T/deny/127.0.0.3"

# ---- authorize
"$M" authorize >/dev/null 2>&1; [ $? -eq 1 ]; ok "authorize preview exits 1 while a key is missing" $?
"$M" authorize 2>&1 | grep -q "^b: would add the key (through a)"; ok "...b would get it through a" $?
[ ! -s "$T/nodes/127.0.0.3/home/.ssh/authorized_keys" ]; ok "...and nothing is changed" $?
"$M" authorize --apply 2>&1 | grep -q "^b: added (through a) - login from here works"; ok "--apply adds the key through a, and the login now works from here" $?
grep -qF "AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTestsOnlyxxxxxxxxxxxxxxxxxxxxx" "$T/nodes/127.0.0.3/home/.ssh/authorized_keys"; ok "the key is in b's authorized_keys" $?
[ "$(stat -c %a "$T/nodes/127.0.0.3/home/.ssh/authorized_keys")" = 600 ] || [ "$(uname -s | head -c5)" != Linux ]; ok "authorized_keys is mode 600" $?
"$M" authorize --apply 2>&1 | grep -q "^b: already"; ok "again: already, nothing added twice" $?
[ "$(grep -c AAAAC3NzaC1lZDI1NTE5AAAAIFakeKey "$T/nodes/127.0.0.3/home/.ssh/authorized_keys")" = 1 ]; ok "...exactly one copy" $?
"$M" doctor b 2>&1 | grep -E '^b +yes +ok ' >/dev/null; ok "doctor now shows b as ok" $?
"$M" authorize "ssh-ed25519 AAAA'; touch $T/pwned; echo '" --apply >/dev/null 2>&1; rc=$?; [ $rc -eq 2 ] && [ ! -e "$T/pwned" ]; ok "a malformed key is refused and never run as a command" $?
"$M" authorize "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOtherCallerKeyxxxxxxxxxxxxxxxxxxxxxxxxxx winpc" --only a --apply 2>&1 | grep -q "^a: added - login with that key not tested here"; ok "another machine's key: added, and says it could not test it" $?
touch "$T/deny/127.0.0.2"; touch "$T/off/127.0.0.4"   # now a and b both refuse this machine's key, c is off: no way in
rm -f "$T/nodes/127.0.0.3/home/.ssh/authorized_keys"; rm -f "$T/nodes/127.0.0.2/home/.ssh/authorized_keys"
"$M" authorize --only b --apply 2>&1 | grep -q "^b: no machine here can log in to it with a key. Once, by hand: ssh-copy-id"; ok "no way in at all: says to use ssh-copy-id once, changes nothing" $?
[ ! -s "$T/nodes/127.0.0.3/home/.ssh/authorized_keys" ]; ok "...and wrote nothing" $?

# ---- init
rm -f "$T/deny/127.0.0.2"; N="$T/new/nodes.conf"; SRC="$T/src.conf"
printf '# shop\nm1 aa:bb:cc:00:01:01 10.0.0.1 user prio=5\r\nm2 aa:bb:cc:00:01:02 10.0.0.2 user wol=no\r\n' > "$SRC"; touch -d "2020-05-06 07:08:09" "$SRC"
MUSTER_CONF="$N" "$M" init "$SRC" >/dev/null 2>&1; [ -f "$N" ] && ! grep -q $'\r' "$N" && [ "$(grep -c '^m' "$N")" = 2 ]; ok "init copies a nodes.conf (and drops carriage returns)" $?
[ "$(stat -c %Y "$N")" = "$(stat -c %Y "$SRC")" ]; ok "...keeping the source's date, so sync does not treat it as new" $?
[ "$(head -1 "$T/state/source")" = "$SRC" ]; ok "...and remembers where it came from" $?
MUSTER_CONF="$N" "$M" init "$SRC" >/dev/null 2>&1; [ $? -eq 2 ]; ok "init refuses to replace an existing list" $?
printf 'm9 aa:bb:cc:00:01:09 10.0.0.9 user\n' > "$T/other.conf"; MUSTER_CONF="$N" "$M" init "$T/other.conf" --force >/dev/null 2>&1
[ "$(grep -c '^m9' "$N")" = 1 ] && grep -q '^m1' "$N.bak"; ok "--force replaces it and keeps the old one as nodes.conf.bak" $?
printf 'hello world\n' > "$T/bad.conf"; N2="$T/new2/nodes.conf"; MUSTER_CONF="$N2" "$M" init "$T/bad.conf" >/dev/null 2>&1; rc=$?; [ $rc -eq 2 ] && [ ! -e "$N2" ]; ok "a file that is not a nodes.conf is refused and nothing is written" $?
MUSTER_CONF="$N2" "$M" init "no/such/repo/../x" >/dev/null 2>&1; [ $? -eq 2 ] && [ ! -e "$N2" ]; ok "a bad repository name is refused" $?
MUSTER_CONF="$N2" "$M" list >/dev/null 2>&1; [ $? -eq 2 ] && [ ! -e "$N2" ]; ok "no list and no terminal: the old error, no prompt, nothing written" $?
MUSTER_CONF="$N2" "$M" list --json 2>&1 | grep -q '"ok":false'; ok "...as JSON with --json" $?
MUSTER_CONF="$N2" "$M" whoami >/dev/null 2>&1; [ $? -eq 2 ]; ok "whoami never prompts" $?

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
