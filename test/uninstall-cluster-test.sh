#!/usr/bin/env bash
# Tests muster uninstall with pretend machines under a temp folder: ./test/uninstall-cluster-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/off" "$T/home"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
U=$(id -un); H=$(getent passwd "$U" | cut -d: -f6)
export PATH="$T/bin:$PATH" HOME=$T/home MUSTER_STATE_DIR=$T/state MUSTER_TEST_DIR=$T MUSTER_TEST_HOMES=1 MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1
export MUSTER_SELF=me MUSTER_CONF="$T/nodes.conf" MUSTER_REMOTE_DIR=$T/remote MUSTER_SETUP_ROOT=$T/root MUSTER_SUDO=
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
K=$T/nodes/127.0.0.3/home/.ssh/authorized_keys      # what machine b accepts
fresh(){
  printf '%s\n' "me aa:bb:cc:00:00:01 127.0.0.1 $U" "a aa:bb:cc:00:00:02 127.0.0.2 $U" "b aa:bb:cc:00:00:03 127.0.0.3 $U" > "$MUSTER_CONF"
  rm -rf "$T/root" "$T/remote" "$T/nodes"; mkdir -p "$T/root$H/muster" "$(dirname "$K")" "$T/nodes/127.0.0.2/home/.ssh"
  echo x > "$T/root$H/muster/muster"
  echo "ssh-ed25519 AAAAkeyOfA muster" > "$T/nodes/127.0.0.2/home/.ssh/id_ed25519.pub"
  printf '%s\n' "ssh-ed25519 AAAAown sam@pc" "ssh-ed25519 AAAAx muster:a" "ssh-ed25519 AAAAkeyOfA muster:127.0.0.2" "ssh-ed25519 AAAAz muster:other" "ssh-ed25519 AAAAkeyOfA mine" > "$K"
}
fresh
out=$("$M" uninstall a 2>&1); ok "a preview succeeds" $?
grep -q "^a " "$MUSTER_CONF" && [ -f "$T/root$H/muster/muster" ] && [ "$(wc -l < "$K")" = 5 ]; ok "a preview changes nothing" $?
grep -q "would remove a from nodes.conf" <<<"$out" && grep -q "b: would remove" <<<"$out"; ok "it says what it would do" $?
"$M" uninstall 127.0.0.2 --apply >/dev/null 2>&1; ok "an address finds the machine" $?
[ ! -e "$T/root$H/muster" ]; ok "Muster is removed on it" $?
! grep -q "^a " "$MUSTER_CONF" && ! grep -q "^a " "$T/remote/nodes.conf" && grep -q "^b " "$MUSTER_CONF"; ok "it is out of the list, here and on the others" $?
[ "$(cut -d' ' -f3 "$K" | paste -sd' ' -)" = "sam@pc muster:other mine" ]; ok "only Muster's keys for it are removed" $?
fresh; mkdir -p "$T/root/tmp/muster.claim" "$T/nodes/127.0.0.2/muster.claim"
MUSTER_SETUP_ROOT= "$M" uninstall a --apply >/dev/null 2>&1; [ $? -ne 0 ] && grep -q "^a " "$MUSTER_CONF"; ok "a claimed machine is refused" $?
fresh; touch "$T/off/127.0.0.2"
"$M" uninstall a --apply >/dev/null 2>&1; [ $? -ne 0 ] && grep -q "^a " "$MUSTER_CONF"; ok "a machine that is off is refused" $?
"$M" uninstall a --offline --apply >/dev/null 2>&1; ! grep -q "^a " "$MUSTER_CONF" && [ -e "$T/root$H/muster" ]; ok "--offline only takes it out of the list" $?
rm -f "$T/off/"*; fresh
"$M" uninstall --apply >/dev/null 2>&1; ok "without a name it is this machine" $?
! grep -q "^me " "$MUSTER_CONF" && [ ! -e "$T/root$H/muster" ] && grep -q "^a " "$T/remote/nodes.conf"; ok "removed here, and the others' lists updated" $?
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
