#!/usr/bin/env bash
# muster-native.sh - run Muster on this Windows PC itself, under MSYS2's bash (muster.cmd does this when
# %USERPROFILE%\.muster\native exists; it holds the MSYS2 folder). MSYS2 supplies bash and flock; ssh and Python are the
# Windows ones. No Linux gateway is needed. If one is saved, the machine list is refreshed from it when it answers.
export PATH="/usr/bin:$PATH"
here=$(cd "$(dirname "$(cygpath -u "$0")")" && pwd)
. "$here/muster-node.sh"
[ -x "$MUSTER_WINSSH" ] || { echo "muster: Windows' OpenSSH Client is missing ($MUSTER_WINSSH)" >&2; exit 2; }
# this PC's addresses, so that Muster knows itself if it is in the list (there is no `ip` command here)
export MUSTER_MY_IPS="$("$MUSTER_WINROOT/System32/ipconfig.exe" </dev/null | tr -d '\r' | sed -n 's/.*IPv4.*: *\([0-9.]*\).*/\1/p')"

state="$HOME/.muster"; mkdir -p "$state"
export MUSTER_CONF="${MUSTER_CONF:-$state/nodes.conf}"
if [ -n "${MUSTER_GATEWAY:-}" ]; then
  gw=${MUSTER_GATEWAY%$'\r'}
  # claims are made under the same name as through the gateway, so either way can release the other's
  [[ $gw == *@* ]] && export MUSTER_OWNER_USER=${gw%@*}
  new=$(mktemp)
  if ssh -n -o BatchMode=yes -o ConnectTimeout=3 "$gw" 'cat ~/muster/nodes.conf' >"$new" 2>/dev/null && [ -s "$new" ]; then
    mv "$new" "$MUSTER_CONF"
  else rm -f "$new"; fi
fi
exec bash "$here/muster" "$@"
