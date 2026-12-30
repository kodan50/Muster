#!/usr/bin/env bash
# Tests acquire (priority, waking, self-claim) with several pretend machines on this host: ./test/acquire-test.sh
# Machines are 127.0.0.x addresses; fake ssh/ping/python3 (in test/) make some of them "off" and let the wake packet turn them on.
set -u
PY=$(command -v python3)
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T; mkdir -p "$T/bin" "$T/off"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=6 MUSTER_SELF=me
export MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me      aa:bb:cc:00:00:01 127.0.0.1 $U prio=5
lowA    aa:bb:cc:00:00:02 127.0.0.2 $U prio=1
highW   aa:bb:cc:00:00:03 127.0.0.3 $U prio=10 wol=yes
highN   aa:bb:cc:00:00:04 127.0.0.4 $U prio=10 wol=no
midB    aa:bb:cc:00:00:05 127.0.0.5 $U prio=5
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
reset(){ rm -rf "$T/nodes" /tmp/muster.claim /tmp/muster.lock; rm -f "$T/off/"*; }
cleanup(){ rm -rf "$T" /tmp/muster.claim /tmp/muster.lock; }; trap cleanup EXIT
claimed_on(){ [ -d "$T/nodes/$1/muster.claim" ]; }
jq_(){ $PY -c "import json,sys;d=json.load(sys.stdin);print($1)"; }

reset
out=$("$M" acquire -n 1 -j t --json); echo "$out" | jq_ "d['workers']" | grep -q "highW"; ok "all idle: the highest-prio node that can be used is chosen (highN also prio 10, listed after highW)" $?
echo "$out" | jq_ "d['self']" | grep -q "me"; ok "this machine is claimed as well" $?
[ -d /tmp/muster.claim ]; ok "...on this machine's own claim folder" $?
"$M" acquire -n 1 -j t2 --json >/dev/null 2>&1; [ $? -ne 0 ]; ok "a second job cannot start here: this machine is already claimed" $?
"$M" acquire -n 1 -j t2 --json | jq_ "d['reason']" | grep -q self-claimed; ok "...and the reason says so" $?
out=$("$M" acquire -n 1 -j t2 --force-self --json); echo "$out" | jq_ "d['workers']" | grep -q highN; ok "--force-self carries on without claiming this machine; the claimed highW is skipped" $?
"$M" release me highW highN >/dev/null 2>&1 ; "$M" release -f me highW highN >/dev/null 2>&1

reset
out=$("$M" acquire -n 3 -j t --json); echo "$out" | jq_ "' '.join(d['workers'])" | grep -q "^highW highN midB$"; ok "-n 3 takes them in priority order: highW, highN, midB" $?
"$M" release me highW highN midB >/dev/null 2>&1

reset
touch "$T/off/127.0.0.3"      # highW is powered off, highN (same prio) is idle
out=$("$M" acquire -n 1 -j t --json 2>/dev/null); echo "$out" | jq_ "d['workers']" | grep -q highN; ok "equal prio: an idle node is used before waking a sleeping one" $?
[ -e "$T/off/127.0.0.3" ]; ok "...and the sleeping one was left alone" $?
"$M" release me highN >/dev/null 2>&1

reset
touch "$T/off/127.0.0.3"; mkdir -p "$T/nodes/127.0.0.4/muster.claim"; echo "other@pc job $(date +%s) 3600" > "$T/nodes/127.0.0.4/muster.claim/info"
out=$("$M" acquire -n 1 -j t --json 2>/dev/null); echo "$out" | jq_ "d['workers']" | grep -q highW; ok "a sleeping high-prio node is woken and used before idle lower-prio ones" $?
[ ! -e "$T/off/127.0.0.3" ]; ok "...it was woken by the wake packet" $?
"$M" release me highW >/dev/null 2>&1

reset
touch "$T/off/127.0.0.3"; touch "$T/off/127.0.0.4"   # highW and highN off; highN cannot be woken (wol=no)
out=$("$M" acquire -n 2 -j t --json 2>/dev/null); echo "$out" | jq_ "' '.join(d['workers'])" | grep -q "^highW midB$"; ok "a node with wol=no that is off is skipped; next in line is used" $?
[ -e "$T/off/127.0.0.4" ]; ok "...and it was not sent a wake packet" $?
"$M" release me highW midB >/dev/null 2>&1

reset
sed -i 's/^highW .*/& os=windows/' "$MUSTER_CONF"
out=$("$M" acquire -n 1 -j t --json); echo "$out" | jq_ "d['workers']" | grep -q highN; ok "a Windows PC is left out unless asked for" $?
"$M" release me highN >/dev/null 2>&1
reset
out=$("$M" acquire -n 1 -j t --os any --json); echo "$out" | jq_ "d['workers']" | grep -q highW; ok "--os any takes it in its turn" $?
"$M" release me highW >/dev/null 2>&1
reset
out=$("$M" acquire -n 1 -j t --os windows --json); echo "$out" | jq_ "' '.join(d['workers'])" | grep -q "^highW$"; ok "--os windows takes only Windows PCs" $?
"$M" release me highW >/dev/null 2>&1
sed -i 's/ os=windows$//' "$MUSTER_CONF"

reset
mkdir -p "$T/nodes/127.0.0.3/muster.claim"; echo "other@pc job $(date +%s) 3600" > "$T/nodes/127.0.0.3/muster.claim/info"
out=$("$M" acquire -n 1 -j t --json); echo "$out" | jq_ "d['workers']" | grep -q highN; ok "a node claimed by another job is skipped: highN is next" $?
"$M" release me highN >/dev/null 2>&1

reset
for h in 3 4 5; do mkdir -p "$T/nodes/127.0.0.$h/muster.claim"; echo "other@pc job $(date +%s) 3600" > "$T/nodes/127.0.0.$h/muster.claim/info"; done
"$M" acquire -n 2 -j t --json >/dev/null 2>&1; [ $? -eq 1 ]; ok "not enough free machines: exit 1" $?
[ ! -d /tmp/muster.claim ]; ok "...and nothing stays claimed (this machine's claim was rolled back)" $?
[ -d "$T/nodes/127.0.0.2/muster.claim" ]; [ $? -ne 0 ]; ok "...nor lowA" $?
"$M" acquire -n 2 --min 1 -j t --json | jq_ "d['workers']" | grep -q lowA; ok "--min 1 accepts fewer than asked (just lowA)" $?
"$M" release me lowA >/dev/null 2>&1

reset
out=$("$M" acquire -n 2 --count-self -j t --json); echo "$out" | jq_ "len(d['workers'])" | grep -q '^1$'; ok "--count-self: -n 2 means this machine plus one other" $?
"$M" release me highW >/dev/null 2>&1
out=$("$M" acquire -n 1 --no-self -j t --json); echo "$out" | jq_ "d['self']" | grep -q None; ok "--no-self leaves this machine alone" $?
[ ! -d /tmp/muster.claim ]; ok "...and its claim folder is not created" $?
"$M" release highW >/dev/null 2>&1

reset
"$M" status --json | jq_ "[n['self'] for n in d['nodes']]" | grep -q "^\[True, False, False, False, False\]$"; ok "status marks this machine" $?
"$M" status --json | jq_ "[n['prio'] for n in d['nodes']]" | grep -q "^\[5, 1, 10, 10, 5\]$"; ok "status reports priorities from nodes.conf" $?
"$M" acquire -n x >/dev/null 2>&1; [ $? -eq 2 ]; ok "bad -n is a usage error (2)" $?
"$M" acquire -n 1 --min 3 >/dev/null 2>&1; [ $? -eq 2 ]; ok "--min above -n is a usage error (2)" $?

reset
# a machine that is on but busy (claimed by this job's own owner, unrelated) is not taken twice by two parallel acquires
MUSTER_SELF=none "$M" acquire -n 1 -j a --json > "$T/a.json" & MUSTER_SELF=none "$M" acquire -n 1 -j b --json > "$T/b.json" & wait
a=$(jq_ "d['workers'][0] if d['ok'] else 'FAIL'" < "$T/a.json"); b=$(jq_ "d['workers'][0] if d['ok'] else 'FAIL'" < "$T/b.json")
[ "$a" != "$b" ] && [ "$a" != FAIL ] && [ "$b" != FAIL ]; ok "two acquires at once never get the same machine ($a, $b)" $?

reset
out=$("$M" acquire -n 2 --only lowA,midB -j t --json); echo "$out" | jq_ "' '.join(d['workers'])" | grep -q "^midB lowA$"; ok "--only restricts the other machines to the list (still by priority)" $?
"$M" release me lowA midB >/dev/null 2>&1
"$M" acquire -n 1 --only nosuch -j t --min 0 --json | jq_ "d['workers']" | grep -q '^\[\]$'; ok "--only with no matching machine gives none (with --min 0)" $?
"$M" release me >/dev/null 2>&1

# killed while waiting for a machine that never wakes: the claim on this machine must be given back
reset
touch "$T/off/127.0.0.3"
MUSTER_TEST_NEVER_WAKE=1 MUSTER_WAKE_TIMEOUT=120 "$M" acquire -n 1 --only highW -j t --json >/dev/null 2>&1 &
sleep 3; [ -d /tmp/muster.claim ]; ok "while waiting to wake a machine, this machine is already claimed" $?
pkill -TERM -P $! 2>/dev/null; kill -TERM $! 2>/dev/null; sleep 2
[ ! -d /tmp/muster.claim ]; ok "...and a kill gives the claim back" $?
rm -f "$T/off/"*

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
