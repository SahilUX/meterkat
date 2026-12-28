"""Exercise the native Windows CLI and HTTP server using fake provider readings."""
import contextlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


def fake_server(port):
    import meterkat

    meterkat.PROVIDERS = [("openai", "ChatGPT", lambda: meterkat.provider_result(
        "openai", "ChatGPT", plan="plus",
        windows=[meterkat.make_window("five_hour", "session", "5-hour", 11, None, 18000)]))]
    meterkat.api_cost.estimates = lambda **kwargs: {}
    return meterkat.main(["serve", "--host", "127.0.0.1", "--port", port])


def exercise_process_tree():
    from windows_support import job_process

    import ctypes
    from ctypes import wintypes

    launcher = ("import subprocess, sys; "
                "child = subprocess.Popen([sys.executable, '-I', '-c', 'import time; time.sleep(60)']); "
                "print(child.pid, flush=True)")
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    child = None
    try:
        with tempfile.TemporaryFile() as output:
            with job_process([sys.executable, "-I", "-c", launcher], stdout=output, stderr=output) as process:
                assert process.wait(timeout=10) == 0
                output.seek(0)
                child = kernel.OpenProcess(0x100000, False, int(output.readline()))
                assert child and kernel.WaitForSingleObject(child, 0) == 258
            assert kernel.WaitForSingleObject(child, 5000) == 0
    finally:
        if child:
            kernel.CloseHandle(child)


def exercise_lock(path, environment):
    import devices

    probe = ("import devices, sys; "
             "lock = devices.file_lock(sys.argv[1], blocking=False); "
             "lock.__enter__()")
    command = [sys.executable, "-c", probe, str(path)]
    with devices.file_lock(str(path)):
        refused = subprocess.run(command, cwd=ROOT, env=environment, capture_output=True, timeout=10)
        assert refused.returncode != 0 and (b"OSError" in refused.stderr or b"PermissionError" in refused.stderr)
    subprocess.run(command, cwd=ROOT, env=environment, check=True, timeout=10)


def smoke():
    with tempfile.TemporaryDirectory() as temp:
        environment = dict(os.environ, LOCALAPPDATA=temp, XDG_STATE_HOME=temp, PYTHONUTF8="1")
        directory = Path(temp) / "Meterkat"
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            port = str(listener.getsockname()[1])

        def cli(*args):
            process = subprocess.run([sys.executable, str(ROOT / "meterkat.py"), *args],
                                     capture_output=True, text=True, encoding="utf-8", env=environment, timeout=30)
            if process.returncode:
                reason = process.stderr.strip()
                if reason.startswith("meterkat: Could not verify user-only access"):
                    raise RuntimeError(reason)
                raise RuntimeError("Meterkat CLI command failed: " + args[0])
            return process.stdout

        # Initialize a private config, then store the chosen port using the normal CLI.
        cli("config", "show")
        config_path = directory / "config.json"
        config = json.loads(config_path.read_text())
        config.update(port=int(port), announce=False)
        config_path.write_text(json.dumps(config), encoding="utf-8")
        process = subprocess.Popen([sys.executable, __file__, port], env=environment,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        try:
            for attempt in range(60):
                try:
                    with urllib.request.urlopen("http://127.0.0.1:" + port + "/health", timeout=1) as response:
                        assert json.load(response)["ok"]
                    break
                except OSError:
                    if process.poll() is not None:
                        detail = process.stderr.read().decode("utf-8", "replace").strip()
                        raise RuntimeError("Windows foreground server stopped during launch\n" + detail)
                    time.sleep(0.5)
            else:
                raise RuntimeError("Windows foreground server did not become healthy")
            usage = json.loads(cli("usage", "--provider", "openai"))
            assert usage["providers"][0]["windows"][0]["percent"] == 11
            history = json.loads(cli("history", "--provider", "openai"))
            assert history["series"][0]["points"][-1][1] == 11
            assert "OK openai" in cli("watch", "--once", "--provider", "openai", "--at", "90")
            assert "Health:   ok" in cli("status")
            cli("pair")
            cli("devices")
        finally:
            with contextlib.suppress(ProcessLookupError):
                process.terminate()
            process.wait(timeout=10)
            process.stderr.close()

        exercise_lock(config_path, environment)

        def assert_private_store_refused(message):
            denied = subprocess.run([sys.executable, str(ROOT / "meterkat.py"), "config", "show"],
                                    env=environment, capture_output=True, text=True, encoding="utf-8", timeout=30)
            assert denied.returncode == 1 and not denied.stdout
            assert message in denied.stderr

        link = directory / "config-hardlink"
        os.link(config_path, link)
        try:
            assert_private_store_refused("hard-linked file")
        finally:
            link.unlink()

        subprocess.run(["icacls.exe", str(config_path), "/grant", "*S-1-1-0:(R)"],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        assert_private_store_refused("Could not verify user-only access")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        sys.exit(fake_server(sys.argv[1]))
    smoke()
    exercise_process_tree()
