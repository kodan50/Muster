#!/usr/bin/env bash
# Tests `muster keys` with pretend machines (fake ssh does not check keys, so this tests the key handling, not ssh itself).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_SELF=me MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me aa:bb:cc:00:00:01 127.0.0.1 $U
a  aa:bb:cc:00:00:02 127.0.0.2 $U
b  aa:bb:cc:00:00:03 127.0.0.3 $U
c  aa:bb:cc:00:00:04 127.0.0.4 $U
C
touch "$T/off/127.0.0.4"
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T"' EXIT
ak(){ echo "$T/nodes/$1/dotssh/authorized_keys"; }
meak="$HOME/.ssh/authorized_keys"

"$M" keys >/dev/null 2>&1; [ ! -e "$HOME/.ssh/id_ed25519" ]; ok "preview creates no key" $?
"$M" keys --apply >/dev/null 2>&1; rc=$?
[ -f "$HOME/.ssh/id_ed25519.pub" ] && [ -f "$T/nodes/127.0.0.2/dotssh/id_ed25519.pub" ]; ok "--apply creates a key on machines that have none" $?
[ $rc -ne 0 ]; ok "exit is non-zero while a machine (c, off) is unreachable" $?
mek=$(cut -d' ' -f2 "$HOME/.ssh/id_ed25519.pub"); aek=$(cut -d' ' -f2 "$T/nodes/127.0.0.2/dotssh/id_ed25519.pub"); bek=$(cut -d' ' -f2 "$T/nodes/127.0.0.3/dotssh/id_ed25519.pub")
grep -qF "$mek" "$(ak 127.0.0.2)" && grep -qF "$mek" "$(ak 127.0.0.3)"; ok "this machine's key is authorised on a and b" $?
grep -qF "$aek" "$meak" && grep -qF "$bek" "$meak" && grep -qF "$aek" "$(ak 127.0.0.3)" && grep -qF "$bek" "$(ak 127.0.0.2)"; ok "every reachable machine's key is on every other one" $?
! grep -qF "$aek" "$(ak 127.0.0.2)"; ok "a machine does not authorise itself" $?
n1=$(cat "$meak" "$(ak 127.0.0.2)" "$(ak 127.0.0.3)" | wc -l); "$M" keys --apply >/dev/null 2>&1; n2=$(cat "$meak" "$(ak 127.0.0.2)" "$(ak 127.0.0.3)" | wc -l)
[ "$n1" = "$n2" ]; ok "running it again adds nothing" $?
[ "$(stat -c %a "$HOME/.ssh/authorized_keys")" = 600 ]; ok "authorized_keys is mode 600" $?
echo "ssh-ed25519 AAAA'; touch $T/pwned; echo '" > "$T/nodes/127.0.0.3/dotssh/id_ed25519.pub"
"$M" keys --apply >/dev/null 2>&1; [ ! -e "$T/pwned" ]; ok "a malformed public key is rejected, never run as a command" $?
grep -vF "$aek" "$meak" > "$T/ak.tmp"; cat "$T/ak.tmp" > "$meak"   # (base64 can contain / so no sed)
"$M" keys >/dev/null 2>&1; [ $? -ne 0 ]; ok "preview exits non-zero when a key is missing" $?
"$M" keys 2>&1 | grep -q "would accept the key of a"; ok "...says what it would add" $?
[ "$(grep -cF "$aek" "$meak")" = 0 ]; ok "...and adds nothing" $?
"$M" keys --apply 2>&1 | grep -q "now accepts the key of a"; ok "--apply restores it" $?

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
