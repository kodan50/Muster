"""
muster_hook.py - copy this file into a program to give it optional Muster support. Standard library only.

    from muster_hook import cluster
    with cluster("myapp batch", hours=4) as workers:     # [] = no Muster here: run exactly as before
        ...                                              # workers: [{"name", "host", "user"}], claimed for you

It does nothing unless this machine is on a Muster Cluster (has its own in-service line in an installed Muster's
nodes.conf). Off switch for the user: MUSTER_DISABLE=1, or the file ~/.muster/off. See ADDING_MUSTER.md in Muster.
"""
import importlib.util
import json
import os
import shutil
import signal
import subprocess
import sys
import threading
from contextlib import contextmanager
from pathlib import Path


def find():
    """(muster_client module, this machine's name) if this machine is on a Muster Cluster, else None.
    Silent, never raises, does not contact any other machine."""
    if os.environ.get("MUSTER_DISABLE") or (Path.home() / ".muster" / "off").exists():
        return None
    on_path = shutil.which("muster")
    for d in (os.environ.get("MUSTER_DIR"), Path.home() / "muster", on_path and Path(on_path).resolve().parent):
        if not d:
            continue
        script, client = Path(d) / "muster", Path(d) / "muster_client.py"
        if not (script.is_file() and client.is_file()):
            continue
        try:
            r = subprocess.run([str(script), "whoami", "--json"], capture_output=True, text=True, timeout=5)
            me = json.loads(r.stdout)
            if r.returncode != 0 or not me.get("enrolled"):
                return None
            spec = importlib.util.spec_from_file_location("muster_client", client)
            m = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(m)
            m.MUSTER = str(script)
            return m, me["name"]
        except Exception:
            return None
    return None


@contextmanager
def cluster(job, hours, want=None, wake=False, power_off=True, say=print, **needs):
    """Claim other machines for one job and always give them back. Yields a list of {"name", "host", "user"}; an
    empty list means "work on this machine only". This machine is claimed too, and is never in the list.
      job, hours  what the claim says, and when it expires if it is never released
      want        how many other machines at most (None = all that fit)
      wake        False: only machines that are already on and idle. True: sleeping ones may be woken
      power_off   power off again the machines this job had to wake
      needs       min_threads=, min_ram_gb=, need_gpu=True"""
    found = find()
    if not found:
        yield []
        return
    m, me = found
    if threading.current_thread() is threading.main_thread() and signal.getsignal(signal.SIGTERM) == signal.SIG_DFL:
        signal.signal(signal.SIGTERM, lambda *a: sys.exit(143))   # so that a kill still releases the claims
    got, workers = None, []
    try:
        entries = {n["name"]: n for n in m.nodes() if not n.get("down")}
        others = [n for n in entries if n != me]
        if others and not wake:
            others = m.free(others)
        count = len(others) if want is None else min(want, len(others))
        got = m.acquire(count, job=job, ttl=int(hours * 3600), min=0, only=others, **needs)
        workers = [{"name": n, "host": entries[n]["host"], "user": entries[n]["user"]} for n in got["workers"]]
    except (m.MusterError, OSError) as ex:
        say(f"Muster: not used, working on this machine only ({ex})")
    try:
        if workers:
            say("Muster: using " + ", ".join(w["name"] for w in workers))
        yield workers
    finally:
        if got:
            try:
                m.release(got["claimed"])
                if power_off and got.get("woken"):
                    m.poweroff(got["woken"])
            except (m.MusterError, OSError) as ex:
                say(f"Muster: could not release or power off ({ex}); the claim expires by itself")
