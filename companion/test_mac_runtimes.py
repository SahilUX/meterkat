import os
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import meterkat


class MacRuntimeRetentionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name).resolve()
        self.root = self.home / "Library/Application Support/Meterkat/Python"
        self.agent = self.home / "Library/LaunchAgents/com.sahil.meterkat.companion.plist"
        self.agent.parent.mkdir(parents=True)
        self.cli = self.home / ".local/bin/meterkat"
        self.cli.parent.mkdir(parents=True)
        self.mock(patch.dict(os.environ, HOME=str(self.home), USERPROFILE=str(self.home)))
        self.mock(patch.object(meterkat, "LAUNCHD_PLIST", str(self.agent)))
        self.mock(patch.object(meterkat, "SYSTEM_LAUNCH_DIRECTORIES", ()))
        self.mock(patch.object(meterkat, "_launchd_load", self.load_agent))
        self.mock(patch.object(meterkat, "local_get", return_value=(200, {"version": meterkat.VERSION})))
        self.fail_job = None

    def mock(self, patcher):
        patcher.start()
        self.addCleanup(patcher.stop)

    def load_agent(self, label, path, job):
        Path(path).write_bytes(plistlib.dumps(job))
        return int(job == self.fail_job)

    def stage(self, build):
        runtime = self.root / ("%d-arm64" % build)
        python = runtime / "bin/python3"
        python.parent.mkdir(parents=True)
        python.touch()
        cli = runtime / "service/cli"
        cli.parent.mkdir()
        cli.touch()
        return runtime, {"ProgramArguments": [str(python), str(cli.parent / "meterkat.py"), "serve"]}

    def install(self, job, previous):
        return meterkat._install_app_service(job, previous, 47300, "127.0.0.1")

    def test_three_updates_keep_running_and_previous_runtime(self):
        previous = None
        for build in range(21200, 21204):
            _, job = self.stage(build)
            self.assertEqual(self.install(job, previous), 0)
            previous = job
        self.assertEqual(sorted(p.name for p in self.root.iterdir()), ["21202-arm64", "21203-arm64"])

    def test_failed_update_restores_previous_without_cleaning(self):
        _, old = self.stage(21200)
        _, active = self.stage(21201)
        self.assertEqual(self.install(active, old), 0)
        self.fail_job = self.stage(21202)[1]
        self.assertEqual(self.install(self.fail_job, active), 1)
        self.assertEqual(plistlib.loads(self.agent.read_bytes()), active)
        self.assertEqual(len(list(self.root.iterdir())), 3)

    def test_keeps_runtime_referenced_by_cli_or_another_launch_item(self):
        cli_runtime, _ = self.stage(21200)
        _, other = self.stage(21201)
        _, previous = self.stage(21202)
        _, current = self.stage(21203)
        try:
            self.cli.symlink_to(cli_runtime / "service/cli")
        except OSError:
            self.skipTest("symbolic links are unavailable")
        other["WorkingDirectory"] = str(self.root)
        other["ProgramArguments"] = [os.path.relpath(other["ProgramArguments"][0], self.root)]
        (self.agent.parent / "other.plist").write_bytes(plistlib.dumps(other))
        outside = self.home / "outside"
        outside.mkdir()
        (self.root / "21199-arm64").symlink_to(outside, target_is_directory=True)
        self.assertEqual(self.install(current, previous), 0)
        self.assertEqual(len(list(self.root.iterdir())), 5)
        self.assertTrue(outside.is_dir())
