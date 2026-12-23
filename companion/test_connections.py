import argparse
import os
import socket
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler
from unittest import mock

import meterkat


class ConnectionTests(unittest.TestCase):
    def setUp(self):
        class Handler(BaseHTTPRequestHandler):
            timeout = 0.5

            def do_GET(self):
                self.send_response(200)
                self.end_headers()

            def log_message(self, *args):
                pass

        self.server = meterkat.CompanionServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def connect(self):
        conn = socket.create_connection(self.server.server_address, timeout=5)
        self.addCleanup(conn.close)
        return conn

    def works(self):
        conn = self.connect()
        try:
            conn.sendall(b"GET / HTTP/1.0\r\n\r\n")
            return b"200" in conn.recv(100)
        except OSError:
            return False

    def wait(self, condition):
        deadline = time.monotonic() + 5
        while not condition() and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue(condition())

    def test_an_idle_connection_is_closed_and_gives_its_place_back(self):
        with mock.patch.object(meterkat, "MAX_CONNECTIONS", 2):
            idle = [self.connect(), self.connect()]
            self.wait(lambda: self.server._open.get("127.0.0.1") == 2)
            self.assertFalse(self.works())
            self.assertEqual(idle[0].recv(10), b"")
            self.wait(lambda: not self.server._open)
            self.assertTrue(self.works())

    def test_one_address_cannot_take_every_place(self):
        with mock.patch.object(meterkat, "MAX_CONNECTIONS_PER_ADDRESS", 2):
            took = [self.server.verify_request(None, ("192.0.2.1", 1)) for _ in range(3)]
            self.assertEqual(took, [True, True, False])
            self.assertTrue(self.server.verify_request(None, ("192.0.2.2", 1)))
            self.assertTrue(all(self.server.verify_request(None, ("127.0.0.1", 1)) for _ in range(3)))
            self.server._release(("192.0.2.1", 1))
            self.assertTrue(self.server.verify_request(None, ("192.0.2.1", 1)))

    def test_other_machines_cannot_take_every_place(self):
        with mock.patch.object(meterkat, "MAX_REMOTE_CONNECTIONS", 2):
            took = [self.server.verify_request(None, ("192.0.2.%d" % n, 1)) for n in range(3)]
            self.assertEqual(took, [True, True, False])
            self.assertTrue(self.server.verify_request(None, ("127.0.0.1", 1)))

    def test_a_thread_that_cannot_start_gives_its_place_back(self):
        self.assertTrue(self.server.verify_request(None, ("192.0.2.1", 1)))
        with mock.patch.object(threading.Thread, "start", side_effect=RuntimeError), self.assertRaises(RuntimeError):
            self.server.process_request(mock.Mock(), ("192.0.2.1", 1))
        self.assertEqual(self.server._open, {})

    def test_the_companion_closes_idle_connections(self):
        handler = meterkat.make_handler(mock.Mock(), {"token": "fake"}, 47300, "127.0.0.1", store=mock.Mock(path="/nonexistent"))
        self.assertEqual(handler.timeout, meterkat.CONNECTION_TIMEOUT)


class ReinstallTests(unittest.TestCase):
    """`meterkat install` run again without flags, as the Mac app's update does."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.unit = os.path.join(tmp.name, "unit")
        self.plist = os.path.join(tmp.name, "plist")
        for name, value in (("SYSTEMD_UNIT", self.unit), ("LAUNCHD_PLIST", self.plist),
                            ("LAUNCHD_LOG", os.path.join(tmp.name, "logs", "log")),
                            ("remove_old_install", mock.Mock()), ("_launchd_load", mock.Mock(side_effect=self.load)),
                            ("_service_env", lambda: {}), ("linger_enabled", lambda: True)):
            patch = mock.patch.object(meterkat, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        for patch in (mock.patch.object(meterkat.subprocess, "run", return_value=mock.Mock(returncode=0)),
                      mock.patch.object(meterkat.shutil, "which", return_value="/bin/systemctl"),
                      mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": "/run/user/0"}),
                      mock.patch("sys.stdout")):
            patch.start()
            self.addCleanup(patch.stop)

    def load(self, label, path, plist):
        with open(path, "wb") as f:
            meterkat.plistlib.dump(plist, f)
        return 0

    def install(self, mac, **given):
        values = {"host": "0.0.0.0", "cache_seconds": meterkat.DEFAULT_CACHE_SECONDS,
                  "poll_seconds": meterkat.DEFAULT_POLL_SECONDS}
        args = argparse.Namespace(port=None, no_menubar=True, defaulted=set(values) - set(given), **dict(values, **given))
        with mock.patch.object(meterkat, "IS_MAC", mac), \
                mock.patch.object(meterkat.sys, "platform", "darwin" if mac else "linux"):
            self.assertEqual(meterkat.install(args, {"port": 47300}, show_pairing=False), 0)
            return meterkat.installed_service_flags()

    def test_flags_survive_a_reinstall_until_they_are_given_again(self):
        for mac in (True, False):
            with self.subTest(mac=mac):
                self.assertEqual(self.install(mac), {})
                flags = {"host": "127.0.0.1", "poll_seconds": 0}
                self.assertEqual(self.install(mac, **flags), flags)
                self.assertEqual(self.install(mac), flags)
                self.assertEqual(self.install(mac, host="::1"), {"host": "::1", "poll_seconds": 0})
                self.assertEqual(self.install(mac, host="0.0.0.0"), {"poll_seconds": 0})

    def test_flags_written_with_an_equals_sign_count(self):
        with open(self.unit, "w") as f:
            f.write("ExecStart=/x/python3 /x/meterkat.py serve --host=127.0.0.1 --poll-seconds 60\n")
        with mock.patch.object(meterkat, "IS_MAC", False):
            self.assertEqual(meterkat.installed_service_flags(), {"host": "127.0.0.1", "poll_seconds": 60})

    def test_a_broken_service_file_is_ignored(self):
        for path in (self.unit, self.plist):
            with open(path, "w") as f:
                f.write("ExecStart='broken")
        for mac in (True, False):
            with mock.patch.object(meterkat, "IS_MAC", mac):
                self.assertEqual(meterkat.installed_service_flags(), {})


if __name__ == "__main__":
    unittest.main()
