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
                raise RuntimeError("Meterkat CLI command failed: " + args[0])
            return process.stdout

        # Initialize a private config, then store the chosen port using the normal CLI.
        cli("config", "show")
        config_path = directory / "config.json"
        config = json.loads(config_path.read_text())
        config.update(port=int(port), announce=False)
        config_path.write_text(json.dumps(config), encoding="utf-8")
        process = subprocess.Popen([sys.executable, __file__, port], env=environment,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            for attempt in range(60):
                try:
                    with urllib.request.urlopen("http://127.0.0.1:" + port + "/health", timeout=1) as response:
                        assert json.load(response)["ok"]
                    break
                except OSError:
                    if process.poll() is not None:
                        raise RuntimeError("Windows foreground server stopped during launch")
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

        # Changing permissions on a saved token file must prevent the next command from using it.
        subprocess.run(["icacls.exe", str(config_path), "/grant", "*S-1-1-0:(R)"],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        denied = subprocess.run([sys.executable, str(ROOT / "meterkat.py"), "status"], env=environment,
                                capture_output=True, text=True, encoding="utf-8", timeout=30)
        assert denied.returncode == 1
        assert "Could not verify user-only access" in denied.stderr


if __name__ == "__main__":
    if len(sys.argv) == 2:
        sys.exit(fake_server(sys.argv[1]))
    smoke()
