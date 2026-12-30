#!/usr/bin/env bash
# muster-shell.sh - what a Muster key runs when it logs in to this Windows PC (command="..." in the key file, written by
# setup-windows.ps1 -Worker). Runs the command that was asked for under MSYS2's bash, set up as Muster expects. Logins
# with other keys are not affected.
export PATH="/usr/bin:$PATH"
. "$(dirname "$(cygpath -u "$0")")/muster-node.sh"
[ -n "${SSH_ORIGINAL_COMMAND:-}" ] || exec bash -i
exec bash -c "$SSH_ORIGINAL_COMMAND"
