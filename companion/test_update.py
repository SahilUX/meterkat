import os
import subprocess
import tempfile
import unittest
from unittest import mock

import meterkat

HERE = os.path.dirname(os.path.realpath(meterkat.__file__))


class UpdateTests(unittest.TestCase):
    def update(self, source, **flags):
        args = mock.Mock(source=source, no_pull=False, force=False)
        for name, value in flags.items():
            setattr(args, name, value)
        # Not a git checkout, so nothing is pulled.
        with mock.patch.object(meterkat, "run_cmd", return_value=None), mock.patch("sys.stdout"):
            return meterkat.cmd_update(args, {})

    def test_without_a_recorded_source_it_says_how_to_record_one(self):
        with mock.patch("builtins.open", side_effect=OSError):
            self.assertEqual(self.update(None), 1)

    def test_a_folder_without_install_sh_is_refused(self):
        with tempfile.TemporaryDirectory() as empty:
            self.assertEqual(self.update(empty), 1)

    def test_the_checkout_it_runs_from_is_already_up_to_date(self):
        with mock.patch.object(subprocess, "run") as run:
            self.assertEqual(self.update(HERE), 0)
        run.assert_not_called()

    def test_repo_root_resolves_to_the_companion_folder(self):
        with mock.patch.object(subprocess, "run") as run:
            self.assertEqual(self.update(os.path.dirname(HERE)), 0)
        run.assert_not_called()

    def test_source_version_reads_the_version_line(self):
        self.assertEqual(meterkat.source_version(os.path.join(HERE, "meterkat.py")), meterkat.VERSION)


if __name__ == "__main__":
    unittest.main()


class LaunchdPriorityTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.plist = os.path.join(self.tmp.name, "LaunchAgents", "test.companion.plist")
        os.makedirs(os.path.dirname(self.plist))
        for name, value in (("IS_MAC", True), ("LAUNCHD_PLIST", self.plist)):
            patcher = mock.patch.object(meterkat, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        self.load = mock.patch.object(meterkat, "_launchd_load", return_value=0).start()
        self.addCleanup(mock.patch.stopall)
        self.out = mock.patch("sys.stdout").start()

    def write(self, **extra):
        data = {"Label": "test.companion", "RunAtLoad": True, "KeepAlive": True,
                "ProgramArguments": ["/x/python3", "/x/meterkat.py", "serve"]}
        data.update(extra)
        with open(self.plist, "wb") as f:
            meterkat.plistlib.dump(data, f)
        return data

    def test_install_writes_standard_priority(self):
        args = mock.Mock(port=None, host="0.0.0.0", no_menubar=True)
        with mock.patch.object(meterkat, "remove_old_install"), \
                mock.patch.object(meterkat, "LAUNCHD_LOG", os.path.join(self.tmp.name, "log")), \
                mock.patch.object(meterkat, "_service_args", return_value=["x"]), \
                mock.patch.object(meterkat, "_service_env", return_value={}):
            meterkat.install(args, {}, show_pairing=False)
        self.assertEqual(self.load.call_args[0][2]["ProcessType"], "Standard")

    def test_background_plist_is_rewritten_keeping_other_keys(self):
        original = self.write(ProcessType="Background")
        self.assertEqual(meterkat.migrate_launchd_priority(), 0)
        self.assertEqual(self.load.call_count, 1)
        label, path, plist = self.load.call_args[0]
        self.assertEqual((label, path), ("test.companion", self.plist))
        self.assertEqual(plist, dict(original, ProcessType="Standard"))

    def test_restart_migrates_and_skips_the_kickstart(self):
        self.write(ProcessType="Background")
        with mock.patch.object(meterkat.subprocess, "run") as run:
            self.assertTrue(meterkat.restart_service())
        self.assertEqual(self.load.call_count, 1)
        run.assert_not_called()

    def test_other_plists_are_left_alone(self):
        for extra in ({"ProcessType": "Standard"}, {"ProcessType": "Interactive"}, {}):
            self.write(**extra)
            self.assertIsNone(meterkat.migrate_launchd_priority())
        os.remove(self.plist)
        self.assertIsNone(meterkat.migrate_launchd_priority())
        with open(self.plist, "wb") as f:
            f.write(b"not a plist")
        self.assertIsNone(meterkat.migrate_launchd_priority())
        with open(self.plist, "wb") as f:
            meterkat.plistlib.dump(["Background"], f)
        self.assertIsNone(meterkat.migrate_launchd_priority())
        self.load.assert_not_called()

    def test_nothing_runs_on_linux(self):
        self.write(ProcessType="Background")
        with mock.patch.object(meterkat, "IS_MAC", False):
            self.assertIsNone(meterkat.migrate_launchd_priority())
        self.load.assert_not_called()
