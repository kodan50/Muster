#!/usr/bin/env bash
# Tests `muster poweroff` and the "woken" list of acquire with pretend machines: ./test/poweroff-test.sh
set -u
PY=$(command -v python3)
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=6 MUSTER_SELF=me MUSTER_POWEROFF_WAIT=3
export MUSTER_POWEROFF_CMD="touch $T/off/@HOST@"
export MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me    aa:bb:cc:00:00:01 127.0.0.1 $U poweroff=30
a     aa:bb:cc:00:00:02 127.0.0.2 $U prio=5 poweroff=30
b     aa:bb:cc:00:00:03 127.0.0.3 $U prio=4
c     aa:bb:cc:00:00:04 127.0.0.4 $U prio=3 poweroff=30 wol=no
d     aa:bb:cc:00:00:05 127.0.0.5 $U prio=2 poweroff=30
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T" /tmp/muster.claim /tmp/muster.lock' EXIT
jq_(){ $PY -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
res(){ "$M" poweroff "$@" --json | jq_ "[n['result'] for n in d['nodes']]"; }
verify(){ mkdir -p "$T/nodes/$1/dotmuster"; date +%s > "$T/nodes/$1/dotmuster/wol-verified"; }
off(){ [ -e "$T/off/$1" ]; }

res me | grep -q "refused-self"; ok "never powers off this machine" $?
res b | grep -q "refused-not-opted-in"; ok "refuses a machine without poweroff= in nodes.conf" $?
res c | grep -q "refused-not-opted-in"; ok "refuses a wol=no machine" $?
res a | grep -q "refused-wake-not-verified"; ok "refuses a machine whose wake was never verified" $?
off 127.0.0.2; [ $? -ne 0 ]; ok "...and did not power it off" $?
verify 127.0.0.2
mkdir -p "$T/nodes/127.0.0.2/muster.claim"; echo "other@pc job $(date +%s) 3600" > "$T/nodes/127.0.0.2/muster.claim/info"
res a | grep -q "refused-claimed"; ok "refuses a machine claimed by another job" $?
rm -rf "$T/nodes/127.0.0.2/muster.claim"
res a | grep -q "\['off'\]"; ok "powers off an opted-in, verified, free machine" $?
off 127.0.0.2; ok "...it is now off" $?
res a | grep -q "already-off"; ok "an already-off machine is reported, not an error" $?
"$M" poweroff a >/dev/null 2>&1; [ $? -eq 0 ]; ok "...exit 0" $?
"$M" poweroff b >/dev/null 2>&1; [ $? -eq 1 ]; ok "a refusal exits 1" $?

# power-off command that does nothing: machine stays up -> failed, claim released
verify 127.0.0.5
MUSTER_POWEROFF_CMD=true "$M" poweroff d --json | jq_ "d['nodes'][0]['result']" | grep -q failed; ok "if the machine does not go down, it is reported as failed" $?
[ ! -d "$T/nodes/127.0.0.5/muster.claim" ]; ok "...and its claim is released again" $?

# acquire reports the machines it had to wake (a real reboot clears /tmp, where the short power-off claim lives)
rm -rf "$T/nodes/"*/muster.claim; rm -f "$T/off/"*; touch "$T/off/127.0.0.5"
out=$("$M" acquire -n 2 --only a,d -j t --json 2>/dev/null)
echo "$out" | jq_ "d['woken']" | grep -q "\['d'\]"; ok "acquire lists only the machines it woke (d), not the ones already on (a)" $?
"$M" release me a d >/dev/null 2>&1
# the python wrapper: power_off_woken
cd "$HERE/.."; MUSTER_BIN="$M" $PY - <<PYX
import muster_client as m
with m.acquired(2, job="t", only=["a", "d"], power_off_woken=True) as a:
    assert a["woken"] == [] or a["woken"] == ["d"], a
PYX
ok "python wrapper runs with power_off_woken" $?
rm -f "$T/off/"*; touch "$T/off/127.0.0.5"
MUSTER_BIN="$M" $PY - <<PYX
import muster_client as m, os
with m.acquired(2, job="t", only=["a", "d"], power_off_woken=True) as a:
    assert a["woken"] == ["d"], a
assert os.path.exists("$T/off/127.0.0.5"), "d should be off again"
assert not os.path.exists("$T/off/127.0.0.2"), "a (already on) must stay on"
PYX
ok "the machine the job woke is powered off at the end, the one already on is left alone" $?

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
