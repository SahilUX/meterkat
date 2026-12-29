"""Exercise the packaged release app in an isolated fake account."""

import argparse
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import time
from urllib.request import build_opener, ProxyHandler, Request


WINDOWS = sys.platform == "win32"
PROVIDERS = [
    "claude", "openai", "opencode", "openrouter", "copilot", "gemini", "cursor",
    "zai", "kimi", "minimax", "bailian", "deepseek", "tokenharbor", "antigravity",
]


def until(check, timeout):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        value = check()
        if value is not None:
            return value
        time.sleep(0.2)
    raise TimeoutError("Packaged desktop app did not reach the expected state")


def pid_at(path):
    if path.exists():
        value = path.read_text().strip()
        if value.isdecimal():
            return int(value)
    return None


def process_memory(pid):
    if WINDOWS:
        command = (f"$process = Get-Process -Id {pid} -ErrorAction SilentlyContinue; "
                   "if ($null -ne $process) { $process | "
                   "Select-Object WorkingSet64,PrivateMemorySize64 | ConvertTo-Json -Compress }; exit 0")
        raw = subprocess.check_output(["powershell", "-NoProfile", "-Command", command]).strip()
        if not raw:
            return None
        data = json.loads(raw)
        return data["WorkingSet64"], data["PrivateMemorySize64"]

    try:
        stat = Path(f"/proc/{pid}/smaps_rollup").read_text()
    except (FileNotFoundError, ProcessLookupError):
        return None
    fields = {line.split(":")[0]: int(line.split()[1]) * 1024
              for line in stat.splitlines() if line.startswith(("Rss:", "Private_Clean:", "Private_Dirty:"))}
    return fields["Rss"], fields["Private_Clean"] + fields["Private_Dirty"]


def snapshot(phase, ui_pid, companion_pid):
    ui = process_memory(ui_pid)
    companion = process_memory(companion_pid)
    if companion is None or (ui is None) != phase.startswith("Closed"):
        raise RuntimeError(f"Unexpected process state at {phase}")

    def values(measurement):
        return [round(value / 1_000_000, 1) for value in measurement or (0, 0)]

    row = [phase, *values(ui), 0, 0, *values(companion)]
    print("Memory (MB):", row, flush=True)
    return row


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("launcher", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="meterkat-probe-") as directory:
        root = Path(directory)
        account = root / "home"
        appdata = root / "local"
        config = appdata / "Meterkat" if WINDOWS else account / ".config/meterkat"
        child_env = {**os.environ, "HOME": str(account), "USERPROFILE": str(account),
                     "LOCALAPPDATA": str(appdata), "CLAUDE_CONFIG_DIR": str(account / ".claude"),
                     "CODEX_HOME": str(account / ".codex"), "XDG_STATE_HOME": str(root / "state"),
                     "METERKAT_DESKTOP_PROBE_DIR": str(root), "SKIKO_RENDER_API": "SOFTWARE_FAST"}
        image = args.launcher.parent if WINDOWS else args.launcher.parent.parent
        bootstrap = next(image.rglob("desktop_bootstrap.py"))
        python = bootstrap.parents[1] / ("python/python.exe" if WINDOWS else "python/bin/python3")
        with socket.socket() as server:
            server.bind(("127.0.0.1", 0))
            port = server.getsockname()[1]
        config_data = json.dumps({
            "port": port, "disabledProviders": PROVIDERS, "announce": False,
        })
        if WINDOWS:
            command = ("import json, sys; sys.path.insert(0, sys.argv[1]); "
                       "import meterkat as m; m.use_current_user_as_owner(); "
                       "m.ensure_private_directory(m.CONFIG_DIR); m.save_config(json.load(sys.stdin))")
            subprocess.run([str(python), "-E", "-s", "-c", command, str(bootstrap.parent)],
                           check=True, env=child_env, input=config_data, text=True)
        else:
            config.mkdir(parents=True, mode=0o700)
            (config / "config.json").write_text(config_data, encoding="utf-8")
        opener = build_opener(ProxyHandler({}))

        def healthy():
            try:
                with opener.open(f"http://127.0.0.1:{port}/health", timeout=0.5) as response:
                    return True if json.load(response).get("ok") is True else None
            except OSError:
                return None

        def usage_works():
            config_value = json.loads((config / "config.json").read_text(encoding="utf-8"))
            request = Request(
                f"http://127.0.0.1:{port}/v1/usage",
                headers={"Authorization": "Bearer " + config_value["token"]},
            )
            with opener.open(request, timeout=10) as response:
                if json.load(response).get("providers") != []:
                    raise RuntimeError("Unexpected provider data in the isolated probe")

        launcher = subprocess.Popen([str(args.launcher.resolve())], env=child_env)
        companion_pid = None
        extra_launcher = None
        try:
            ui_pid = until(lambda: pid_at(root / "ui.pid"), 45)
            companion_pid = until(lambda: pid_at(root / "companion.pid"), 45)
            until(healthy, 30)
            time.sleep(60)
            rows = [snapshot("Open after 60 s idle", ui_pid, companion_pid)]
            (root / "interact").touch()
            for minute in ((5,) if WINDOWS else (5, 10, 15, 20, 25, 30)):
                time.sleep(300)
                rows.append(snapshot(f"Open after {minute} min graph use", ui_pid, companion_pid))
            (root / "finish").touch()
            until(lambda: True if (root / "used").exists() else None, 10)
            (root / "close").touch()
            if launcher.wait(timeout=20) != 0:
                raise RuntimeError("Window launcher exited unsuccessfully")
            until(lambda: True if process_memory(ui_pid) is None else None, 20)
            until(healthy, 5)
            time.sleep(60)
            rows.append(snapshot("Closed after 60 s", ui_pid, companion_pid))
            time.sleep(240)
            rows.append(snapshot("Closed after 5 min", ui_pid, companion_pid))
            usage_works()

            # Relaunch against a running companion and prove its original PID still serves.
            (root / "ui.pid").unlink()
            extra_launcher = subprocess.Popen([str(args.launcher.resolve())], env=child_env)
            reopened_pid = until(lambda: pid_at(root / "ui.pid"), 45)
            time.sleep(5)
            if pid_at(root / "companion.pid") != companion_pid:
                raise RuntimeError("Opening another window started a second companion")
            if extra_launcher.wait(timeout=20) != 0:
                raise RuntimeError("Reopened window did not exit cleanly")
            until(lambda: True if process_memory(reopened_pid) is None else None, 20)
            until(healthy, 5)
        except Exception:
            log = root / "bootstrap.log"
            if log.exists():
                print(log.read_text(encoding="utf-8", errors="replace"), flush=True)
            raise
        finally:
            for process in (launcher, extra_launcher):
                if process is not None and process.poll() is None:
                    process.kill()
                    process.wait()
            companion_pid = companion_pid or pid_at(root / "companion.pid")
            if companion_pid is not None and process_memory(companion_pid) is not None:
                os.kill(companion_pid, signal.SIGTERM)
                until(lambda: True if process_memory(companion_pid) is None else None, 20)

        # A CLI invocation holds no desktop lock. The window must reuse it by port.
        (root / "ui.pid").unlink()
        (root / "companion.pid").unlink()
        (root / "close").unlink()
        (root / "interact").unlink()
        existing = subprocess.Popen(
            [str(python), "-E", "-s", str(bootstrap.with_name("meterkat.py")), "serve",
             "--host", "127.0.0.1", "--port", str(port)],
            env=child_env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        try:
            until(healthy, 30)
            window = subprocess.Popen([str(args.launcher.resolve())], env=child_env)
            try:
                until(lambda: pid_at(root / "ui.pid"), 45)
                until(lambda: True if (root / "reused").exists() else None, 30)
                (root / "close").touch()
                if window.wait(timeout=20) != 0 or (root / "companion.pid").exists():
                    raise RuntimeError("Packaged window did not reuse the existing CLI companion")
                until(healthy, 5)
                if existing.poll() is not None:
                    raise RuntimeError("Existing CLI companion exited")
            finally:
                if window.poll() is None:
                    window.kill()
                    window.wait()
        finally:
            existing.terminate()
            existing.wait(timeout=20)

    private = "private commit" if WINDOWS else "private RSS"
    report = [
        f"## {sys.platform} hosted runner, software rendering",
        "",
        f"MB. Windows uses private commit and working set (RSS). Linux uses {private} and RSS.",
        "Tray memory is zero because this prototype launches no tray process.",
        "",
        "| Phase | UI RSS | UI private | Tray RSS | Tray private | Companion RSS | Companion private |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
        *["| " + " | ".join(map(str, row)) + " |" for row in rows],
        "",
    ]
    args.output.write_text("\n".join(report), encoding="utf-8")
    print("\n".join(report))


if __name__ == "__main__":
    main()
