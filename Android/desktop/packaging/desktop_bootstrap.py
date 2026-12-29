"""Start the bundled service or reuse the one already serving this user's config."""

import os
from pathlib import Path
import subprocess
import sys

import meterkat


def running(cfg):
    status, health = meterkat.local_get(cfg["port"], "/health", timeout=0.5)
    if status != 200 or not isinstance(health, dict) or health.get("ok") is not True:
        return False
    status, _ = meterkat.local_get(cfg["port"], "/v1/me", cfg["token"], timeout=2)
    if status == 404:
        status, _ = meterkat.local_get(cfg["port"], "/v1/usage", cfg["token"], timeout=5)
    return status == 200


def main():
    if os.name == "nt":
        meterkat.use_current_user_as_owner()
        meterkat.ensure_private_directory(meterkat.CONFIG_DIR)
    else:
        meterkat.ensure_user_bus_env()

    # The serving process retains this lock. A concurrent desktop launch can
    # exit without racing the first launch's config initialization.
    lock_path = Path(meterkat.CONFIG_DIR) / "desktop-start"
    lock_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock = meterkat.devices.file_lock(str(lock_path), blocking=False)
    try:
        lock.__enter__()
    except OSError:
        return 0
    try:
        cfg = meterkat.load_config()
        probe = os.environ.get("METERKAT_DESKTOP_PROBE_DIR")
        if running(cfg):
            if probe:
                Path(probe, "reused").touch()
            return 0
        if sys.platform.startswith("linux") and Path(meterkat.SYSTEMD_UNIT).is_file():
            # The curl install owns its unit and restart policy, even if inactive.
            subprocess.run(["systemctl", "--user", "start", meterkat.SYSTEMD_UNIT_NAME],
                           timeout=15, check=True)
            return 0
        if probe:
            Path(probe, "companion.pid").write_text(str(os.getpid()), encoding="ascii")
        args = meterkat.build_parser().parse_args([
            "serve", "--host", "127.0.0.1" if probe else "0.0.0.0",
            "--port", str(cfg["port"]), "--cache-seconds", str(meterkat.DEFAULT_CACHE_SECONDS),
            "--poll-seconds", str(meterkat.DEFAULT_POLL_SECONDS),
        ])
        return meterkat.serve(args, cfg)
    finally:
        lock.__exit__(None, None, None)


if __name__ == "__main__":
    sys.exit(main())
