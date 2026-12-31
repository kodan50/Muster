#!/usr/bin/env bash
# Tests profile, the spec filters of acquire, and the wake retry with pretend machines: ./test/profile-test.sh
set -u
PY=$(command -v python3)
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home MUSTER_STATE_DIR=$T/state; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=60 MUSTER_SELF=me
export MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me  aa:bb:cc:00:00:01 127.0.0.1 $U
a   aa:bb:cc:00:00:02 127.0.0.2 $U prio=5
b   aa:bb:cc:00:00:03 127.0.0.3 $U prio=4
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T" /tmp/muster.claim /tmp/muster.lock' EXIT
jq_(){ $PY -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
THR=$(nproc)

"$M" profile a --json | jq_ "d['nodes'][0]['threads']" | grep -qx "$THR"; ok "profile reports the machine's thread count" $?
"$M" profile a --json | jq_ "(d['nodes'][0]['online'], d['nodes'][0]['cached'])" | grep -q "(True, False)"; ok "a machine that is on is measured live" $?
"$M" profile a --json | jq_ "d['nodes'][0]['ram_gb'] > 0 and d['nodes'][0]['disk_free_gb'] > 0 and bool(d['nodes'][0]['os'])" | grep -q True; ok "RAM, disk and OS are filled in" $?
"$M" profile a --json | jq_ "d['nodes'][0]['prio']" | grep -qx 5; ok "prio from nodes.conf is included" $?
[ -f "$T/state/profiles/a.kv" ]; ok "the profile is remembered" $?
"$M" profile b --json >/dev/null
touch "$T/off/127.0.0.2"
"$M" profile a --json | jq_ "(d['nodes'][0]['online'], d['nodes'][0]['cached'], d['nodes'][0]['threads'] > 0)" | grep -q "(False, True, True)"; ok "a machine that is off shows its remembered specs, marked cached" $?
rm -f "$T/state/profiles/b.kv"; touch "$T/off/127.0.0.3"
"$M" profile b --json | jq_ "(d['nodes'][0]['cached'], d['nodes'][0]['seen'])" | grep -q "(False, None)"; ok "off and never profiled: no specs, not pretended" $?
rm -f "$T/off/"*
"$M" profile | grep -q "thr"; ok "text output lists the machines" $?
"$M" profile --table | head -1 | grep -q "^MACHINE .*RAM FREE/TOTAL GB.*GPU$"; ok "--table prints headings" $?
[ "$("$M" profile --table | wc -l)" -eq 4 ]; ok "--table has one row per machine" $?
[ "$("$M" profile a --table | wc -l)" -eq 2 ]; ok "--table takes machine names" $?
"$M" profile a --table --json | jq_ "d['ok']" | grep -q True; ok "--json wins over --table" $?

# filters
"$M" acquire -n 1 --only a,b --min-threads $((THR+1)) --min-ram-gb 1 --min 0 -j t --json | jq_ "d['workers']" | grep -q '^\[\]$'; ok "--min-threads above what any machine has: none chosen" $?
"$M" release me >/dev/null 2>&1
"$M" acquire -n 1 --only a,b --min-threads $THR -j t --json | jq_ "d['workers']" | grep -q "'a'"; ok "--min-threads that fits: chosen by priority as usual" $?
"$M" release me a >/dev/null 2>&1
"$M" acquire -n 1 --only a --min-ram-gb 100000 --min 0 -j t --json | jq_ "d['workers']" | grep -q '^\[\]$'; ok "--min-ram-gb too high: none chosen" $?
"$M" release me >/dev/null 2>&1
"$M" acquire -n 1 --only a --need-gpu --min 0 -j t --json | jq_ "d['ok']" | grep -q True; ok "--need-gpu is accepted" $?
"$M" release me a >/dev/null 2>&1
touch "$T/off/127.0.0.2"
"$M" acquire -n 1 --only a --min-threads 1 -j t --json 2>/dev/null | jq_ "d['woken']" | grep -q "'a'"; ok "a sleeping machine is judged by its remembered profile and woken if it fits" $?
"$M" release me a >/dev/null 2>&1; rm -f "$T/off/"*
rm -f "$T/state/profiles/a.kv"; touch "$T/off/127.0.0.2"
"$M" acquire -n 1 --only a --min-threads 1 --min 0 -j t --json 2>/dev/null | jq_ "d['workers']" | grep -q '^\[\]$'; ok "a sleeping machine never profiled is left out when a filter is given" $?
"$M" release me >/dev/null 2>&1; rm -f "$T/off/"*

# wake retry: the first packet is lost, a second is sent after 20 s
rm -f "$T/sent-"*; touch "$T/off/127.0.0.3"
s=$(date +%s); MUSTER_TEST_DROP_FIRST=1 "$M" wake b >"$T/wake.out" 2>&1; rc=$?; el=$(( $(date +%s)-s ))
[ $rc -eq 0 ] && grep -q "sent again" "$T/wake.out"; ok "a lost first wake packet is repeated and the machine comes up (${el}s)" $?

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
