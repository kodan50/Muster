#!/usr/bin/env bash
# Tests `muster tools` with pretend machines, a made-up program name, and stand-in sudo/apt-get: ./test/tools-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home; mkdir -p "$T/bin" "$T/off" "$HOME"
trap 'rm -rf "$T"' EXIT
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
printf '#!/bin/sh\n[ "$1" = -n ] && shift\n[ -e "%s/nosudo" ] && exit 1\nexec "$@"\n' "$T" > "$T/bin/sudo"
printf '#!/bin/sh\necho "$*" >> "%s/calls"\nfor a in "$@"; do case $a in fake*) printf "#!/bin/sh\\n" > "%s/bin/$a"; chmod +x "%s/bin/$a";; esac; done\n' "$T" "$T" "$T" > "$T/bin/apt-get"
chmod +x "$T/bin/sudo" "$T/bin/apt-get"
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_SELF=none MUSTER_CONF="$T/nodes.conf" MUSTER_TOOLS=faketool
U=$(id -un)
printf 'a aa:bb:cc:00:00:02 127.0.0.2 %s\nb aa:bb:cc:00:00:03 127.0.0.3 %s\n' "$U" "$U" > "$T/nodes.conf"
pass=0; fail=0; ok(){ if [ "$2" = 0 ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
touch "$T/off/127.0.0.3"
"$M" tools > "$T/o" 2>&1; grep -qx "a: missing (faketool)" "$T/o" && [ ! -e "$T/calls" ]; ok "preview reports what is missing and installs nothing" $?
grep -qx "b: skipped-off" "$T/o"; ok "a machine that is off is left alone" $?
touch "$T/nosudo"; "$M" tools --apply a > "$T/o" 2>&1; [ $? -eq 1 ] && grep -q "a: no-sudo" "$T/o" && [ ! -e "$T/calls" ]; ok "without passwordless sudo nothing is installed" $?; rm "$T/nosudo"
MUSTER_BUSY_LOAD=-1 "$M" tools --apply a > "$T/o" 2>&1; grep -q "a: skipped-busy" "$T/o" && [ ! -e "$T/calls" ]; ok "a busy machine is left alone" $?
"$M" tools --apply a > "$T/o" 2>&1; [ $? -eq 0 ] && grep -q "a: installed (faketool)" "$T/o"; ok "--apply installs it" $?
"$M" tools a > "$T/o" 2>&1; grep -qx "a: present" "$T/o"; ok "then it is present" $?
"$M" tools --install 'x;touch /tmp/no' a > "$T/o" 2>&1; [ $? -eq 2 ]; ok "a bad package name is rejected" $?
"$M" tools --json a | grep -q '"result":"present"'; ok "--json" $?
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
