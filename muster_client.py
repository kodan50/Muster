"""
muster_client.py - call Muster from Python (standard library only).

    import muster_client as muster

    muster.status()                          # [{"name", "host", "state", "load", "claim"}, ...]
    muster.free()                            # names that are idle right now
    with muster.acquired(2, job="imgrepair run 4") as a:   # 2 other machines by priority + this one, woken if needed
        a["workers"]
    muster.wake(["a", "b"])                  # power on and wait for ssh; raises WakeTimeout
    with muster.claimed(["a", "b"], job="imgrepair run 4", ttl=8 * 3600) as nodes:
        ...                                  # wake + claim, then release (also on errors and Ctrl-C)

It runs the `muster` script next to this file (override with MUSTER_BIN) with --json and turns the answer into
Python values. Node settings come from nodes.conf as usual (MUSTER_CONF). Nothing here talks to the nodes itself.

From a machine that cannot run the script (a Windows PC: Muster is bash and needs ssh/flock on the machine it runs on) set
MUSTER_GATEWAY=user@linux-node, or put it in ~/.muster/gateway (the Windows installer does) (the Muster folder there is
~/muster, or set MUSTER_GATEWAY_BIN): every call is then
`ssh user@linux-node ~/muster/muster ... --json`, run by that Linux node, so claims are made in its name and nothing else
changes for the caller. Needs a key login to the gateway (`muster authorize` / ssh-copy-id) and the standard-library only.

States: off | up-no-ssh | idle | busy (load, not claimed) | claimed. Only "idle" counts as free.
Exit codes of the script: 0 ok, 1 not available, 2 usage/config error, 4 unreachable or wake timeout.
"""
import json
import os
import shlex
import re
import signal
import socket
import subprocess
from contextlib import contextmanager
from pathlib import Path

MUSTER = os.environ.get("MUSTER_BIN") or str(Path(__file__).resolve().with_name("muster"))


class MusterError(RuntimeError):
    """Muster could not do what was asked (bad config, unknown node, unreadable answer)."""


class NotAvailable(MusterError):
    """A claim failed. `failed` is the node, `reason` is claimed / flock-missing / unreachable, `holder` says who
    has it (owner, job, age_s, ttl_s) when it is claimed. Nothing stays claimed: the claim is all-or-nothing."""

    def __init__(self, failed, reason, holder):
        self.failed, self.reason, self.holder = failed, reason, holder
        who = f" by {holder['owner']} for {holder['job']}" if holder else ""
        super().__init__(f"{failed} is not available: {reason}{who}")


class NotEnoughNodes(MusterError):
    """acquire could not claim enough machines (reason: not-enough) or this machine is already on another job
    (reason: self-claimed). Nothing stays claimed. `holder` says who has this machine when it is self-claimed."""

    def __init__(self, reason, wanted, got, holder):
        self.reason, self.wanted, self.got, self.holder = reason, wanted, got, holder
        super().__init__(f"{reason}: wanted {wanted} other machines, got {got}" +
                         (f" (held by {holder['owner']} for {holder['job']})" if holder else ""))


class WakeTimeout(MusterError):
    """Some nodes did not answer ssh in time. `nodes` lists their names."""

    def __init__(self, nodes):
        self.nodes = nodes
        super().__init__("no ssh from: " + ", ".join(nodes))


def _stop(proc):
    """Ask muster (and its children) to stop, wait for it to give back its claims, then make sure it is gone."""
    if os.name == "nt":   # no process groups: stop the local process (with a gateway that closes the ssh session)
        try:
            proc.terminate()
            proc.wait(timeout=30)
        except Exception:
            proc.kill()
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=30)
    except Exception:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except Exception:
            pass


def _gateway():
    """user@host of the Linux node that runs muster for this machine: $MUSTER_GATEWAY, else the first line of
    ~/.muster/gateway (what the Windows installer saves). None = run the muster script next to this file."""
    g = os.environ.get("MUSTER_GATEWAY")
    if g:
        return g
    try:
        line = (Path.home() / ".muster" / "gateway").read_text(encoding="utf-8").splitlines()[0].strip()
    except (OSError, IndexError):
        return None
    return line if line and not line.startswith("#") else None


def _command(args, env):
    """The command line: the muster script here, or ssh to the gateway Linux node that runs it."""
    gateway = _gateway()
    if not gateway:
        return [MUSTER, *args, "--json"]
    remote = os.environ.get("MUSTER_GATEWAY_BIN", "~/muster/muster")   # "~" must stay unquoted so the remote shell expands it
    caller = re.sub(r"[^A-Za-z0-9._-]", "_", socket.gethostname())[:30]   # which PC is asking: claims and status name it, not the gateway
    prefix = "".join(f"{k}={shlex.quote(str(v))} " for k, v in {"MUSTER_CALLER": caller, **(env or {})}.items())
    return ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", gateway,
            prefix + remote + " " + " ".join(shlex.quote(str(a)) for a in [*args, "--json"])]


def _call(args, timeout=180, env=None):
    """Run muster with --json. Returns (parsed answer, exit code)."""
    e = dict(os.environ)
    e.update(env or {})
    # own process group, so that if the caller is stopped (Ctrl-C, kill) muster and what it started are stopped too
    # and muster gets to give back the claims it made so far
    group = {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if os.name == "nt" else {"start_new_session": True}
    proc = subprocess.Popen(_command(args, env), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=e, **group)
    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired as ex:
        _stop(proc)
        raise MusterError(f"muster {args[0]} did not finish within {timeout} s") from ex
    except BaseException:
        _stop(proc)
        raise
    r = subprocess.CompletedProcess(proc.args, proc.returncode, out, err)
    if _gateway() and r.returncode == 255:
        raise MusterError(f"cannot reach the gateway {_gateway()}: {err.strip()[:300]}")
    try:
        answer = json.loads(r.stdout)
    except ValueError as ex:
        raise MusterError(f"muster {args[0]}: unreadable answer (exit {r.returncode}): "
                          f"{(r.stdout + r.stderr).strip()[:300]}") from ex
    if r.returncode == 2:
        raise MusterError(answer.get("error", "usage or config error"))
    return answer, r.returncode


def nodes():
    """Names and hosts in nodes.conf."""
    return _call(["list"])[0]["nodes"]


def status(names=None):
    """State of each node (all of them if none are named)."""
    return _call(["status", *(names or [])], timeout=60 + 15 * len(names or nodes()))[0]["nodes"]


def free(names=None):
    """Names of the nodes that are idle (up, answering ssh, unclaimed, low load) right now."""
    return [n["name"] for n in status(names) if n["state"] == "idle"]


def wake(names, timeout=300):
    """Power on the nodes that are off and wait until all answer ssh. Returns the per-node results; raises
    WakeTimeout if any does not answer within `timeout` seconds."""
    answer, rc = _call(["wake", *names], timeout=timeout + 60 + 15 * len(names), env={"MUSTER_WAKE_TIMEOUT": str(timeout)})
    if rc != 0:
        raise WakeTimeout([n["name"] for n in answer["nodes"] if n["result"] == "timeout"])
    return answer["nodes"]


def claim(names, job="python", ttl=86400):
    """All-or-nothing exclusive claim. Returns the claimed names; raises NotAvailable (nothing stays claimed).
    `ttl` is how long the claim lasts if never released (seconds): set it to the job's expected length."""
    try:
        ttl = int(ttl)
    except (TypeError, ValueError):
        raise MusterError(f"ttl must be whole seconds, not {ttl!r}") from None
    answer, rc = _call(["claim", *names, "-j", job, "-t", str(ttl)])
    if not answer["ok"]:
        raise NotAvailable(answer["failed"], answer["reason"], answer.get("holder"))
    return answer["claimed"]


def profiles(names=None):
    """What each machine is, so a program can choose by specs: a list of dicts with name, host, online, cached
    (True = last known specs of a machine that is off), seen (epoch of the measurement), cpu, threads, ram_gb,
    ram_free_mb, disk_free_gb, os, kernel, python, gpus [{name, mem_mb (None: no memory of its own), driver, compute_cap
    (NVIDIA), flagged}], cuda, flags [{id, since, gpu (None = the whole machine), for, by, reason}], net_mbps, tools, prio,
    wol, poweroff_min.
    Machines that are on are measured now; others come from the remembered copy (None fields if never profiled)."""
    return _call(["profile", *(names or [])], timeout=60 + 20 * len(names or nodes()))[0]["nodes"]


def poweroff(names):
    """Power machines off (only ones opted in with poweroff= and with a verified wake, never claimed by someone
    else). Returns per-node results: off, already-off, refused-self, refused-not-opted-in,
    refused-wake-not-verified, refused-claimed, no-sudo-rule, unreachable, failed."""
    answer, rc = _call(["poweroff", *names], timeout=120 + 120 * len(names))
    return answer["nodes"]


def release(names, force=False):
    """Release claims you hold. Returns per-node results ("released", "claimed-by-other", "failed")."""
    answer, rc = _call(["release", *(["-f"] if force else []), *names])
    return answer["nodes"]


def renew(names, ttl=86400):
    """Start the clock of claims you hold again (a long job, or a keep-alive). Returns per-node results: "renewed",
    "no-live-claim" (never made, released or already ran out), "claimed-by-other" or "failed". Nothing is revived or taken over."""
    answer, rc = _call(["renew", *names, "-t", str(int(ttl))])
    return answer["nodes"]


def notes_add(tool, task, node, value, unit="", card="", cond="", note=""):
    """Write an entry in the shared notebook (what a tool learned about a machine). `value` is a number; words go in `note`."""
    args = ["notes", "add", "--tool", tool, "--task", task, "--node", node, "--value", repr(float(value)) if not isinstance(value, int) else str(value)]
    for flag, text in (("--unit", unit), ("--card", card), ("--cond", cond), ("--note", note)):
        if text:
            args += [flag, text]
    _call(args)


def notes(node=None, tool=None, task=None, limit=200):
    """Entries of the shared notebook, newest first: dicts with v, at, by, tool, task, node, card, value, unit, cond, note.
    `task` matches by prefix. Muster stores them and never interprets them; the reader decides what counts as close enough."""
    args = ["notes", "list", "--limit", str(int(limit))]
    for flag, text in (("--node", node), ("--tool", tool), ("--task", task)):
        if text:
            args += [flag, text]
    return _call(args)[0]["notes"]


def acquire(n=1, job="python", ttl=86400, min=None, count_self=False, force_self=False, no_self=False, only=None, min_threads=None, min_ram_gb=None,
            need_gpu=False, min_gpu_gb=None, for_job=None, include_flagged=False, wake_timeout=300, os_name=None):
    """Pick, wake and claim `n` other machines, highest priority first (priority and wol come from nodes.conf).
    This machine is claimed too if it is a node (no_self=True skips that; force_self=True carries on even if it is
    already claimed by another job; count_self=True makes it one of the n). `min` accepts fewer than n.
    `only` limits the other machines to those node names; `min_threads`, `min_ram_gb`, `need_gpu` keep only machines
    whose profile fits (a sleeping machine is judged by its remembered profile; one never profiled is left out).
    `need_gpu` wants a card with at least `min_gpu_gb` (default 2) of its own memory, so built-in graphics and a server's
    video chip do not count; machines and GPUs carrying a fault flag (see flag()) are skipped, a flag with a job list
    only when `for_job` names one of its jobs (say what the machine is for: "image", "text", ...), unless
    `include_flagged=True`.
    Windows PCs are left out unless `os_name` is "windows" or "any": pass it only if the program really runs there.
    Returns {"claimed": [all names], "workers": [other machines], "self": name or None, ...}.
    Raises NotEnoughNodes; nothing stays claimed then."""
    args = ["acquire", "-n", str(int(n)), "-j", job, "-t", str(int(ttl))]
    if min is not None:
        args += ["--min", str(int(min))]
    if only is not None:
        args += ["--only", ",".join(only)]
    if min_threads is not None:
        args += ["--min-threads", str(int(min_threads))]
    if min_ram_gb is not None:
        args += ["--min-ram-gb", str(min_ram_gb)]
    if need_gpu:
        args += ["--need-gpu"]
    if min_gpu_gb is not None:
        args += ["--min-gpu-gb", str(int(min_gpu_gb))]
    if for_job:
        args += ["--for", for_job if isinstance(for_job, str) else ",".join(for_job)]
    if include_flagged:
        args += ["--include-flagged"]
    if os_name:
        args += ["--os", os_name]
    args += [f for f, on in (("--count-self", count_self), ("--force-self", force_self), ("--no-self", no_self)) if on]
    answer, rc = _call(args, timeout=wake_timeout + 120 + 20 * int(n), env={"MUSTER_WAKE_TIMEOUT": str(wake_timeout)})
    if not answer["ok"]:
        raise NotEnoughNodes(answer["reason"], answer["wanted"], answer["got"], answer.get("holder"))
    return answer


@contextmanager
def acquired(n=1, job="python", ttl=86400, power_off_woken=False, **kw):
    """acquire(...), yield its answer, and always release everything it claimed. With power_off_woken=True the
    machines that were off and got woken for this job are powered off again afterwards (a["woken"])."""
    a = acquire(n, job, ttl, **kw)
    try:
        yield a
    finally:
        release(a["claimed"])
        if power_off_woken and a.get("woken"):
            poweroff(a["woken"])


@contextmanager
def claimed(names, job="python", ttl=86400, wake_first=True, wake_timeout=300):
    """Wake (if asked), claim, yield the names, and always release afterwards."""
    names = list(names)
    if wake_first:
        wake(names, wake_timeout)
    got = claim(names, job, ttl)
    try:
        yield got
    finally:
        release(got)


def doctor(names=None):
    """Check-up of every machine (or the ones named): returns {"ok", "self", "nodes": [{name, host, up, login
    (ok|local|off|key-denied|host-key|unreachable|out-of-service), muster, sudo, flock, python3, profiled, claim,
    fix}]}. "fix" is the command that repairs what is wrong. Through a gateway it is the gateway's view."""
    return _call(["doctor", *(names or [])], timeout=120 + 30 * len(names or nodes()))[0]


def authorize(key=None, only=None, apply=False):
    """Let an ssh public key (key text or a .pub path on the machine that runs muster; default that machine's own key)
    log in to the machines, reaching each one through another that already accepts it. Preview unless apply=True.
    Returns {"ok", "nodes": [{name, result, via}]}; result: already, would-add, added, no-route (needs ssh-copy-id
    once, by hand), off, failed."""
    args = ["authorize", *([key] if key else []), *(["--only", ",".join(only)] if only else []), *(["--apply"] if apply else [])]
    return _call(args, timeout=300)[0]


def flag(node, reason, gpu=None, jobs=None, by=None):
    """Record that a machine (or one of its GPUs, `gpu` = its number in profiles()) misbehaves, so acquire() stops
    offering it. `jobs`: kinds of work it must not get (None = all). `reason` is required. Returns the flag
    {"id", ...}; raises MusterError if the machine cannot be reached. Clear it with unflag()."""
    args = ["flag", node, "--reason", reason]
    if gpu is not None:
        args += ["--gpu", str(int(gpu))]
    if jobs:
        args += ["--for", jobs if isinstance(jobs, str) else ",".join(jobs)]
    if by:
        args += ["--by", by]
    answer, rc = _call(args)
    if not answer.get("ok"):
        raise MusterError(answer.get("error", f"could not flag {node}"))
    return answer


def unflag(node, ids=None, all=False, by=None, reason=None):
    """Clear fault flags (ids, or all=True). Returns how many were cleared; 0 if there was no such flag."""
    args = ["unflag", node, *(ids or []), *(["--all"] if all else []), *(["--by", by] if by else []), *(["--reason", reason] if reason else [])]
    answer, rc = _call(args)
    if answer.get("error"):
        raise MusterError(answer["error"])
    return answer.get("cleared", 0)


def flags(names=None):
    """Every fault flag on the machines (or the ones named): [{node, id, since, gpu, for, by, reason}]."""
    return _call(["flags", *(names or [])], timeout=60 + 20 * len(names or nodes()))[0]["flags"]
