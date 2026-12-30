#!/usr/bin/env bash
# Tests what reap counts as "in use", with stubbed loginctl, xprintidle and busctl: ./test/inuse-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/snd/card0/pcm0p/sub0"
cat > "$T/bin/loginctl" <<'S'
#!/bin/sh
[ "$1" = list-sessions ] && { [ -s "$STUB/session" ] && echo "1 1000 u seat0"; exit 0; }
cat "$STUB/session"
S
printf '#!/bin/sh\n[ -s "$STUB/idle" ] && cat "$STUB/idle" || exit 1\n' > "$T/bin/xprintidle"
printf '#!/bin/sh\necho "s \\"$(cat "$STUB/inhibit")\\""\n' > "$T/bin/busctl"
chmod +x "$T/bin/"*
export STUB=$T PATH="$T/bin:$PATH" MUSTER_ASOUND="$T/snd"; unset MUSTER_USERS_CMD
eval "$(sed -n '/^in_use(){/,/^}/p;/^x_idle_ms(){/,/^}/p' "$M")"
pass=0; fail=0
session(){ printf 'Class=%s\nType=%s\nRemote=%s\nName=%s\nDisplay=:0\nState=active\n' "$1" "$2" "$3" "${4:-$(id -un)}" > "$T/session"; }
reset(){ session user x11 no; echo 3600000 > "$T/idle"; echo handle-power-key > "$T/inhibit"; echo closed > "$T/snd/card0/pcm0p/sub0/status"; }
is(){ out=$(in_use); if { [ -z "$2" ] && [ -z "$out" ]; } || { [ -n "$2" ] && [[ $out == *"$2"* ]]; }; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1 (got: $out)"; fi; }
reset; is "an idle desktop does not count" ""
reset; echo 2000 > "$T/idle"; is "recent keyboard or mouse input counts" "used recently"
reset; : > "$T/idle"; is "unreadable idle time counts" "cannot tell"
reset; session user x11 no someoneelse; is "another user's desktop counts" "cannot tell"
reset; session user wayland no; is "a Wayland desktop counts" "wayland"
reset; session user tty yes; is "an SSH login counts" "over the network"
reset; session user tty no; is "a text console login counts" "tty"
reset; session greeter x11 no; is "the login screen does not count" ""
reset; : > "$T/session"; is "nobody logged in" ""
reset; echo "state: RUNNING" > "$T/snd/card0/pcm0p/sub0/status"; is "audio playing counts" "audio"
reset; echo "sleep:handle-power-key" > "$T/inhibit"; is "a stay-on request counts" "stay on"
echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
