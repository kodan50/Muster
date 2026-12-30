#!/usr/bin/env bash
# Tests the `down` (out of service) flag with pretend machines: ./test/down-test.sh
set -u
PY=$(command -v python3)
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=6 MUSTER_SELF=me MUSTER_POWEROFF_WAIT=3
export MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me    aa:bb:cc:00:00:01 127.0.0.1 $U
a     aa:bb:cc:00:00:02 127.0.0.2 $U prio=9 down
b     aa:bb:cc:00:00:03 127.0.0.3 $U prio=1
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T" /tmp/muster.claim /tmp/muster.lock' EXIT
jq_(){ $PY -c "import json,sys;d=json.load(sys.stdin);print($1)"; }

"$M" list | grep -qx a; [ $? -ne 0 ]; ok "list leaves out the down machine" $?
"$M" list --all | grep -q "^a  (out of service)"; ok "list --all shows it, marked" $?
"$M" --json list | jq_ "[(n['name'],n['down']) for n in d['nodes']]" | grep -q "'a', True"; ok "json list flags it" $?
"$M" status a --json | jq_ "d['nodes'][0]['state']" | grep -qx out-of-service; ok "status says out-of-service" $?
"$M" status --json | jq_ "[n['name'] for n in d['nodes']]" | grep -q "'a'"; ok "status with no names still shows it" $?
"$M" wake a >/dev/null 2>&1; [ $? -eq 1 ]; ok "wake refuses it (exit 1)" $?
[ ! -e "$T/magic" ] ; ok "no magic packet sent" $?
"$M" claim a >/dev/null 2>&1; [ $? -eq 1 ]; ok "claim refuses it" $?
"$M" poweroff a --json | grep -q out-of-service; ok "poweroff refuses it" $?
"$M" acquire -n 1 --no-self --json | jq_ "d['workers']" | grep -q "'b'"; ok "acquire skips it and picks the next" $?
"$M" release -f b >/dev/null 2>&1
"$M" acquire -n 2 --no-self --json >/dev/null 2>&1; [ $? -eq 1 ]; ok "acquire cannot count it toward -n" $?
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
