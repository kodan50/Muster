"""Tests for muster_client.py and the --json output, against this machine through a fake ssh (no real node touched).
Run: python3 test/test_client.py   (removes /tmp/muster.claim and /tmp/muster.lock before and after)"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
TMP = tempfile.mkdtemp()
os.symlink(HERE / "fake-ssh", Path(TMP) / "ssh")
conf = Path(TMP) / "nodes.conf"
conf.write_text(f"node1 aa:bb:cc:dd:ee:01 localhost {os.getlogin() if hasattr(os, 'getlogin') else 'x'}\n")
os.environ.update(PATH=f"{TMP}:{os.environ['PATH']}", MUSTER_CONF=str(conf), MUSTER_SSH_OPTS="", MUSTER_BUSY_LOAD="100000",
                  HOME=TMP, MUSTER_STATE_DIR=str(Path(TMP) / "state"))   # flags and profiles go in the temp folder
import muster_client as muster  # noqa: E402


def wipe():
    shutil.rmtree("/tmp/muster.claim", ignore_errors=True)
    Path("/tmp/muster.lock").unlink(missing_ok=True)


class Client(unittest.TestCase):
    def setUp(self):
        wipe()

    def tearDown(self):
        wipe()

    def test_list_and_status_free(self):
        self.assertEqual([n["name"] for n in muster.nodes()], ["node1"])
        s = muster.status()
        self.assertEqual(s[0]["state"], "idle")
        self.assertIsNone(s[0]["claim"])
        self.assertIsInstance(s[0]["load"], float)
        self.assertEqual(muster.free(), ["node1"])

    def test_claim_status_and_refusal(self):
        self.assertEqual(muster.claim(["node1"], job="imgrepair run 4 --apply 'x y'", ttl=60), ["node1"])
        s = muster.status(["node1"])[0]
        self.assertEqual(s["state"], "claimed")
        self.assertEqual(s["claim"]["ttl_s"], 60)
        self.assertIn("imgrepair", s["claim"]["job"])
        self.assertEqual(muster.free(), [])
        with self.assertRaises(muster.NotAvailable) as cm:
            muster.claim(["node1"], job="other")
        self.assertEqual(cm.exception.reason, "claimed")
        self.assertEqual(cm.exception.failed, "node1")
        self.assertIn("imgrepair", cm.exception.holder["job"])

    def test_release_rules(self):
        muster.claim(["node1"], job="mine")
        self.assertEqual(muster.release(["node1"])[0]["result"], "released")
        Path("/tmp/muster.claim").mkdir()
        Path("/tmp/muster.claim/info").write_text("someone@else job 0 100000\n")
        self.assertEqual(muster.release(["node1"])[0]["result"], "claimed-by-other")
        self.assertTrue(Path("/tmp/muster.claim").exists())
        self.assertEqual(muster.release(["node1"], force=True)[0]["result"], "released")
        self.assertFalse(Path("/tmp/muster.claim").exists())

    def test_context_manager_releases(self):
        with muster.claimed(["node1"], job="ctx") as got:
            self.assertEqual(got, ["node1"])
            self.assertTrue(Path("/tmp/muster.claim").exists())
        self.assertFalse(Path("/tmp/muster.claim").exists())
        with self.assertRaises(ZeroDivisionError):
            with muster.claimed(["node1"], job="ctx"):
                1 / 0
        self.assertFalse(Path("/tmp/muster.claim").exists())

    def test_acquire_single_node(self):
        os.environ["MUSTER_SELF"] = "none"
        try:
            with muster.acquired(1, job="x") as a:
                self.assertEqual(a["workers"], ["node1"])
                self.assertEqual(muster.status()[0]["state"], "claimed")
            self.assertEqual(muster.status()[0]["state"], "idle")
            muster.claim(["node1"], job="other")
            with self.assertRaises(muster.NotEnoughNodes) as cm:
                muster.acquire(1, job="x")
            self.assertEqual(cm.exception.reason, "not-enough")
        finally:
            os.environ.pop("MUSTER_SELF")

    def test_wake_already_up(self):
        self.assertEqual(muster.wake(["node1"])[0]["result"], "already-up")

    def test_errors(self):
        with self.assertRaises(muster.MusterError):
            muster.status(["nosuchnode"])
        with self.assertRaises(muster.MusterError):
            muster.claim(["node1"], ttl="soon")

    def test_cli_json_and_exit_codes(self):
        run = lambda *a: subprocess.run([muster.MUSTER, *a], capture_output=True, text=True)
        r = run("claim", "node1", "--json")
        self.assertEqual((r.returncode, json.loads(r.stdout)["ok"]), (0, True))
        r = run("claim", "node1", "--json")
        self.assertEqual(r.returncode, 1)
        self.assertEqual(json.loads(r.stdout)["reason"], "claimed")
        r = run("status", "nosuch", "--json")
        self.assertEqual(r.returncode, 2)
        self.assertFalse(json.loads(r.stdout)["ok"])
        run("release", "node1")

    def test_run_keeps_json_flag_for_the_command(self):
        r = subprocess.run([muster.MUSTER, "run", "node1", "--", "echo", "--json"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0)
        self.assertIn("--json", r.stdout)          # echoed by the command, not eaten by muster
        self.assertFalse(Path("/tmp/muster.claim").exists())


class FlagsAndGateway(unittest.TestCase):
    def setUp(self):
        wipe()

    def tearDown(self):
        wipe()
        os.environ.pop("MUSTER_GATEWAY", None)
        os.environ.pop("MUSTER_GATEWAY_BIN", None)
        shutil.rmtree(Path(TMP) / ".muster", ignore_errors=True)

    def test_flag_cycle(self):
        self.assertEqual(muster.flags(), [])
        f = muster.flag("node1", "hung under load", gpu=0, jobs=["image", "video"], by="tester")
        self.assertTrue(f["ok"])
        got = muster.flags()
        self.assertEqual((got[0]["node"], got[0]["gpu"], got[0]["for"], got[0]["by"]), ("node1", 0, "image,video", "tester"))
        self.assertEqual(muster.profiles(["node1"])[0]["flags"][0]["reason"], "hung under load")
        self.assertEqual(muster.unflag("node1", ids=[f["id"]]), 1)
        self.assertEqual(muster.flags(), [])
        self.assertEqual(muster.unflag("node1", ids=["nope"]), 0)

    def test_new_acquire_options_are_accepted(self):
        # node1 is this machine, so no other machine can be picked; the shell tests (flags-test.sh) cover who is offered
        a = muster.acquire(1, "t", min=0, only=["node1"], need_gpu=True, min_gpu_gb=2, for_job=["image", "video"], include_flagged=True)
        self.assertEqual(a["workers"], [])
        muster.release(a["claimed"])

    def test_doctor_and_authorize_preview(self):
        d = muster.doctor()
        self.assertIn("nodes", d)
        self.assertEqual(d["nodes"][0]["name"], "node1")
        with self.assertRaises(muster.MusterError):
            muster.authorize("not a key")

    def test_gateway_from_the_saved_file(self):
        (Path(TMP) / ".muster").mkdir(exist_ok=True)
        (Path(TMP) / ".muster" / "gateway").write_text("someone@gateway\n")
        os.environ["MUSTER_GATEWAY_BIN"] = str(HERE.parent / "muster")
        self.assertEqual(muster._gateway(), "someone@gateway")
        self.assertEqual([n["name"] for n in muster.nodes()], ["node1"])   # ran through the (fake) ssh

    def test_through_a_gateway(self):
        os.environ["MUSTER_GATEWAY"] = "someone@gateway"
        os.environ["MUSTER_GATEWAY_BIN"] = str(HERE.parent / "muster")   # the fake ssh runs it on this machine
        self.assertEqual([n["name"] for n in muster.nodes()], ["node1"])
        self.assertEqual(muster.free(), ["node1"])
        with muster.claimed(["node1"], job="gw test", wake_first=False) as got:
            self.assertEqual(got, ["node1"])
            self.assertEqual(muster.status()[0]["state"], "claimed")
        self.assertEqual(muster.status()[0]["state"], "idle")


if __name__ == "__main__":
    try:
        unittest.main(verbosity=1)
    finally:
        shutil.rmtree(TMP, ignore_errors=True)
