#!/usr/bin/env bash
# Tests the store= option of nodes.conf; nothing is contacted but the pretend machines: ./test/store-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export HOME=$T/home MUSTER_STATE_DIR=$T/state MUSTER_TEST_DIR=$T; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
REAL=$(command -v python3)
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_SELF=me MUSTER_CONF="$T/nodes.conf"; U=$(id -un)
cat > "$MUSTER_CONF" <<C
me  aa:bb:cc:00:00:01 127.0.0.1 $U prio=1 store=/mnt/big/GenerativeWorkbench
a   aa:bb:cc:00:00:02 127.0.0.2 $U
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T"' EXIT
jq_(){ $REAL -c "import json,sys;d=json.load(sys.stdin);print($1)"; }

[ "$("$M" store)" = /mnt/big/GenerativeWorkbench ]; ok "store prints this machine's folder" $?
[ -z "$("$M" store a)" ]; ok "a machine without one prints nothing" $?
"$M" store a --json | jq_ "d['store']" | grep -qx None; ok "--json gives null for none" $?
[ "$(MUSTER_SELF=none "$M" store --json | jq_ "d['name'], d['store']")" = "None None" ]; ok "a machine that is not listed has none" $?
"$M" profile me a --json | jq_ "[n['store'] for n in d['nodes']]" | grep -qx "\['/mnt/big/GenerativeWorkbench', None\]"; ok "profile reports it" $?
export MUSTER_REMOTE_DIR=$T/remote; mkdir -p "$T/drive"
"$M" store a "$T/drive/gwb" >/dev/null; [ "$("$M" store a)" = "$T/drive/gwb" ]; ok "store can be set for another machine" $?
grep -q "^a .*$U store=$T/drive/gwb\$" "$MUSTER_CONF"; ok "its line keeps its columns" $?
grep -q "store=$T/drive/gwb" "$T/remote/nodes.conf"; ok "the list is copied to the machines" $?
[ "$("$M" store me)" = /mnt/big/GenerativeWorkbench ]; ok "other machines keep theirs" $?
"$M" store a "$T/drive/other/" >/dev/null; [ "$(grep -o 'store=[^ ]*' "$MUSTER_CONF" | grep -c "$T")" = 1 ]; ok "setting it again replaces it" $?
"$M" store a "$T/nowhere/gwb" >/dev/null 2>&1; [ $? -ne 0 ] && [ "$("$M" store a)" = "$T/drive/other" ]; ok "a folder that cannot be made is refused, and nothing changes" $?
"$M" store a relative >/dev/null 2>&1; [ $? -ne 0 ]; ok "setting a relative path is refused" $?
touch "$T/off/127.0.0.2"; "$M" store a "$T/drive/gwb" >/dev/null 2>&1; [ $? -ne 0 ]; ok "a machine that is off is not changed" $?
rm -f "$T/off/"*
"$M" store a --none >/dev/null; [ -z "$("$M" store a)" ]; ok "--none removes it" $?
sed -i 's#store=[^ ]*#store=relative/path#' "$MUSTER_CONF"
"$M" store >/dev/null 2>&1; [ $? -ne 0 ]; ok "a path that is not absolute is refused" $?
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
