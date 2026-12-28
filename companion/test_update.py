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



@unittest.skipIf(os.name == "nt", "launchd is a macOS service manager")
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
        self.bootstrap = mock.patch.object(meterkat, "_launchd_bootstrap", return_value=0).start()
        self.kick = mock.patch.object(meterkat, "_kickstart", return_value=True).start()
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
        args = mock.Mock(port=None, host="0.0.0.0", no_menubar=True, defaulted=set())
        with mock.patch.object(meterkat, "remove_old_install"), \
                mock.patch.object(meterkat, "LAUNCHD_LOG", os.path.join(self.tmp.name, "log")), \
                mock.patch.object(meterkat, "_service_args", return_value=["x"]), \
                mock.patch.object(meterkat, "_service_env", return_value={}):
            meterkat.install(args, {}, show_pairing=False)
        self.assertEqual(self.load.call_args[0][2]["ProcessType"], "Standard")

    def test_background_plist_is_rewritten_keeping_other_keys(self):
        original = self.write(ProcessType="Background")
        self.assertIs(meterkat.migrate_launchd_priority(), True)
        self.assertEqual(self.load.call_count, 1)
        label, path, plist = self.load.call_args[0]
        self.assertEqual((label, path), (meterkat.LAUNCHD_LABEL, self.plist))
        self.assertEqual(plist, dict(original, ProcessType="Standard"))

    def test_restart_migrates_and_skips_the_kickstart(self):
        self.write(ProcessType="Background")
        with mock.patch.object(meterkat.subprocess, "run") as run:
            self.assertTrue(meterkat.restart_service())
        self.assertEqual(self.load.call_count, 1)
        self.kick.assert_called_once_with(force=False)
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

    def test_restart_survives_truncated_xml(self):
        with open(self.plist, "wb") as f:
            f.write(b'<?xml version="1.0"?><plist version="1.0"><dict><key>ProcessType</key>')
        with mock.patch.object(meterkat.subprocess, "run", return_value=mock.Mock(returncode=0)) as run:
            self.assertTrue(meterkat.restart_service())
        self.assertEqual(run.call_args[0][0][:2], ["launchctl", "kickstart"])
        self.load.assert_not_called()

    def test_failed_reload_restores_the_old_plist_and_restarts(self):
        original = self.write(ProcessType="Background")
        self.load.side_effect = [1, 0]
        self.assertTrue(meterkat.restart_service())
        self.assertEqual(self.load.call_count, 2)
        self.assertEqual(self.load.call_args_list[0][0][2]["ProcessType"], "Standard")
        self.assertEqual(self.load.call_args_list[1][0][2], original)
        self.kick.assert_called_once_with()
        printed = "".join(c[0][0] for c in self.out.write.call_args_list)
        self.assertIn("restored", printed)
        self.assertNotIn("Switched", printed)

    def test_failed_reload_and_failed_restore_says_to_reinstall(self):
        self.write(ProcessType="Background")
        self.load.return_value = 5
        self.bootstrap.return_value = 5
        self.assertFalse(meterkat.restart_service())
        printed = "".join(c[0][0] for c in self.out.write.call_args_list)
        self.assertIn("meterkat install", printed)
        self.assertNotIn("Switched", printed)

    def test_failed_rollback_write_still_bootstraps_and_kickstarts(self):
        self.write(ProcessType="Background")
        self.load.side_effect = [1, OSError("disk full")]
        self.assertTrue(meterkat.restart_service())
        self.bootstrap.assert_called_once_with(meterkat.LAUNCHD_LABEL, self.plist)
        self.kick.assert_called_once_with()

    def test_kickstart_failure_after_switch_goes_through_restore(self):
        original = self.write(ProcessType="Background")
        self.kick.side_effect = [False, True]
        self.assertTrue(meterkat.restart_service())
        self.assertEqual(self.load.call_count, 2)
        self.assertEqual(self.load.call_args_list[1][0][2], original)
        printed = "".join(c[0][0] for c in self.out.write.call_args_list)
        self.assertNotIn("Switched", printed)

    def test_label_comes_from_the_constant_not_the_plist(self):
        self.write(ProcessType="Background")
        meterkat.migrate_launchd_priority()
        self.assertEqual(self.load.call_args[0][0], meterkat.LAUNCHD_LABEL)


@unittest.skipIf(os.name == "nt", "launchd is a macOS service manager")
class AtomicPlistWriteTests(unittest.TestCase):
    def test_load_writes_through_a_temp_file_and_cleans_up_on_error(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "a.plist")
            with mock.patch.object(meterkat.subprocess, "run", return_value=mock.Mock(returncode=0)), \
                    mock.patch.object(meterkat.time, "sleep"):
                meterkat._launchd_load("x", path, {"Label": "x"})
                self.assertEqual(os.listdir(d), ["a.plist"])
                with mock.patch.object(meterkat.os, "replace", side_effect=OSError("boom")):
                    with self.assertRaises(OSError):
                        meterkat._launchd_load("x", path, {"Label": "y"})
                self.assertEqual(os.listdir(d), ["a.plist"])
                with open(path, "rb") as f:
                    self.assertEqual(meterkat.plistlib.load(f), {"Label": "x"})


if __name__ == "__main__":
    unittest.main()
