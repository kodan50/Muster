#!/usr/bin/env bash
# Tests `muster whoami` and app/muster_hook.py with pretend machines: ./test/hook-test.sh
set -u
PY=$(command -v python3)
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=6 MUSTER_SELF=me
export MUSTER_CONF="$T/nodes.conf" MUSTER_DIR="$HERE/.." PYTHONDONTWRITEBYTECODE=1; unset MUSTER_DISABLE; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me    aa:bb:cc:00:00:01 127.0.0.1 $U
a     aa:bb:cc:00:00:02 127.0.0.2 $U prio=5
b     aa:bb:cc:00:00:03 127.0.0.3 $U prio=1
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T" /tmp/muster.claim /tmp/muster.lock' EXIT
hook(){ PYTHONPATH="$HERE/../app" $PY -c "from muster_hook import *
$1"; }
RUN='with cluster("t", 1, say=lambda s: None) as w: print(sorted(x["name"] for x in w))'

"$M" whoami | grep -qx me; ok "whoami names this machine" $?
MUSTER_SELF=none "$M" whoami >/dev/null; [ $? -eq 1 ]; ok "whoami exits 1 when not in the cluster" $?
sed 's/^me .*/& down/' "$MUSTER_CONF" > "$T/down.conf"; MUSTER_CONF="$T/down.conf" "$M" whoami >/dev/null; [ $? -eq 1 ]; ok "a machine marked down is not enrolled" $?
[ "$(hook "$RUN")" = "['a', 'b']" ]; ok "enrolled: claims the idle machines" $?
[ ! -e /tmp/muster.claim ]; ok "...and releases them" $?
[ "$(MUSTER_SELF=none hook "$RUN")" = "[]" ]; ok "not in the cluster: no workers" $?
[ "$(MUSTER_DISABLE=1 hook "$RUN")" = "[]" ]; ok "MUSTER_DISABLE turns it off" $?
[ "$(MUSTER_CONF="$T/none" hook "$RUN")" = "[]" ]; ok "no cluster at all: no workers, no error" $?
"$M" acquire -n 0 --only "" --json >/dev/null 2>&1; "$M" release me >/dev/null 2>&1
"$M" acquire -n 1 --min 0 --no-self --only "" --json | grep -q '"workers":\[\]'; ok "an empty --only picks nothing (not everything)" $?
touch "$T/off/127.0.0.2" "$T/off/127.0.0.3"; rm -f "$T/magic"
[ "$(hook "$RUN")" = "[]" ] && [ ! -e "$T/magic" ]; ok "everything off and wake=False: nothing is woken" $?
rm -f "$T/off/"*
[ "$(hook 'with cluster("t", 1, want=0) as w: print(w)')" = "[]" ]; ok "want=0 claims only this machine" $?
hook 'with cluster("t", 1, say=lambda s: None) as w: raise SystemExit(3)'; [ ! -e /tmp/muster.claim ]; ok "released when the program fails" $?
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
