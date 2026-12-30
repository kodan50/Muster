#!/usr/bin/env bash
# Tests sync (config copies between machines) and reap (idle power-off) with pretend machines: ./test/sync-reap-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
PY=$(command -v python3)
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=6 MUSTER_SELF=me
export MUSTER_REMOTE_DIR=/tmp/muster.cfg MUSTER_USERS_CMD="echo 0" MUSTER_POWEROFF_CMD="touch $T/poweroff-ran"
export MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
cleanup(){ rm -rf "$T" /tmp/muster.claim /tmp/muster.lock; }; trap cleanup EXIT; cleanup; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
writeconf(){ cat > "$MUSTER_CONF" <<C
me   aa:bb:cc:00:00:01 127.0.0.1 $U $1
a    aa:bb:cc:00:00:02 127.0.0.2 $U
b    aa:bb:cc:00:00:03 127.0.0.3 $U
c    aa:bb:cc:00:00:04 127.0.0.4 $U
C
}
jq_(){ $PY -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
remote(){ echo "$T/nodes/$1/muster.cfg"; }

# ---------- sync
writeconf ""; touch "$T/off/127.0.0.4"
out=$("$M" sync --json); echo "$out" | jq_ "[n['result'] for n in d['nodes']]" | grep -q "^\['pushed', 'pushed', 'skipped-off'\]$"; ok "first sync pushes to machines that are on and skips the one that is off" $?
cmp -s "$MUSTER_CONF" "$(remote 127.0.0.2)/nodes.conf"; ok "...copies are identical" $?
"$M" sync --json | jq_ "[n['result'] for n in d['nodes']]" | grep -q "^\['same', 'same', 'skipped-off'\]$"; ok "second sync: nothing to do" $?
echo "# edited on a" >> "$(remote 127.0.0.2)/nodes.conf"; touch -d '+1 hour' "$(remote 127.0.0.2)/nodes.conf"
"$M" sync --json | jq_ "d['nodes'][0]['result']" | grep -q pulled; ok "a newer copy on another machine is pulled" $?
grep -q "edited on a" "$MUSTER_CONF" && [ -f "$MUSTER_CONF.bak" ]; ok "...and our old copy is kept as nodes.conf.bak" $?
"$M" sync --json | jq_ "[n['result'] for n in d['nodes']]" | grep -q "^\['same', 'same', 'skipped-off'\]$"; ok "...the same pass spread it to the other machines, so now all agree" $?
echo "# different" >> "$(remote 127.0.0.3)/nodes.conf"; touch -r "$MUSTER_CONF" "$(remote 127.0.0.3)/nodes.conf"
"$M" sync --json >/dev/null; [ $? -eq 1 ]; ok "same age but different content: reported as conflict, nothing overwritten" $?
grep -q different "$(remote 127.0.0.3)/nodes.conf"; ok "...the other copy is untouched" $?
cp "$MUSTER_CONF" "$T/keep"; "$M" sync --code >/dev/null 2>&1; [ -x "$(remote 127.0.0.2)/muster" ] && [ -f "$(remote 127.0.0.2)/muster_client.py" ]; ok "sync --code installs muster and the Python wrapper on machines that are on" $?

# ---------- wake records verification
writeconf "poweroff=30"; rm -f "$T/off/"*; rm -rf "$T/nodes" "$HOME/.muster"
touch "$T/off/127.0.0.3"
"$M" wake b >/dev/null 2>&1; [ -f "$T/nodes/127.0.0.3/dotmuster/wol-verified" ]; ok "a successful wake from off records 'wake verified' on that machine" $?
"$M" wake a >/dev/null 2>&1; [ ! -f "$T/nodes/127.0.0.2/dotmuster/wol-verified" ]; ok "...but not for a machine that was already on" $?

# ---------- reap (this machine is 'me')
reap(){ "$M" reap "$@" --json; }
writeconf ""; reap | jq_ "d['reason']" | grep -q "no poweroff"; ok "reap: refuses when no poweroff=<minutes> is set" $?
writeconf "poweroff=30"; reap | jq_ "d['reason']" | grep -q "not verified"; ok "reap: refuses until wake is verified" $?
writeconf "poweroff=30 wol=no"; reap | jq_ "d['reason']" | grep -q "wol=no"; ok "reap: refuses for wol=no" $?
writeconf "poweroff=30"; "$M" wol-ok me >/dev/null; reap | jq_ "d['action']" | grep -q wait; ok "reap: verified and idle: starts the idle clock" $?
[ -f "$HOME/.muster/idle-since" ]; ok "...idle clock file exists" $?
echo $(( $(date +%s) - 40*60 )) > "$HOME/.muster/idle-since"
reap | jq_ "d['action']" | grep -q would-poweroff; ok "reap: idle long enough, but a dry run by default" $?
[ ! -f "$T/poweroff-ran" ]; ok "...nothing was powered off" $?
MUSTER_USERS_CMD="echo 1" reap --apply | jq_ "d['reason']" | grep -q logged; ok "reap: someone logged in blocks it" $?
[ ! -f "$HOME/.muster/idle-since" ]; ok "...and resets the idle clock" $?
"$M" claim me -j job >/dev/null 2>&1; reap --apply | jq_ "d['reason']" | grep -q claimed; ok "reap: a claimed machine is never powered off" $?
"$M" release me >/dev/null 2>&1
touch "$HOME/.muster/no-poweroff"; reap --apply | jq_ "d['reason']" | grep -q vetoed; ok "reap: the no-poweroff file vetoes it" $?
rm "$HOME/.muster/no-poweroff"
reap >/dev/null; echo $(( $(date +%s) - 40*60 )) > "$HOME/.muster/idle-since"
reap --apply >/dev/null; [ -f "$T/poweroff-ran" ]; ok "reap --apply: idle long enough, powers off" $?
[ -d /tmp/muster.claim ]; ok "...while holding a claim, so a job cannot sneak in" $?
rm -rf /tmp/muster.claim "$T/poweroff-ran" "$HOME/.muster/idle-since"
reap >/dev/null; echo $(( $(date +%s) - 40*60 )) > "$HOME/.muster/idle-since"
MUSTER_POWEROFF_CMD="false" reap --apply | jq_ "d['action']" | grep -q failed; ok "reap: a failing power-off command is reported" $?
[ ! -d /tmp/muster.claim ]; ok "...and the claim is released again" $?

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
