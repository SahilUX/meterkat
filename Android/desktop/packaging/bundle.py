"""Stage pinned Python and the companion for the Compose app image."""

import hashlib
from pathlib import Path
import shutil
import sys
import tarfile
import tempfile
from urllib.request import urlretrieve


ROOT = Path(__file__).resolve().parents[3]
RESOURCES = ROOT / "Android/desktop/build/bundled-resources/common"
PYTHON_RELEASE = "20261215"
PYTHON_VERSION = "3.13.18"
ARCHIVES = {
    "win32": ("x86_64-pc-windows-msvc", "8eeb270d51cc9cd544cb6c314719f170b251859b61016ec7915494d016ef5932"),
    "linux": ("x86_64-unknown-linux-gnu", "ff74eb4cbfedf13968cb04545b4626bbcd1c05bf976f7dbaa625cb5143ef44b7"),
}


def main():
    target, expected = ARCHIVES[sys.platform]
    name = f"cpython-{PYTHON_VERSION}+{PYTHON_RELEASE}-{target}-install_only_stripped.tar.gz"
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp, name)
        urlretrieve(f"https://github.com/astral-sh/python-build-standalone/releases/download/{PYTHON_RELEASE}/{name}", archive)
        with archive.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                raise RuntimeError("Python archive checksum mismatch")
        if RESOURCES.exists():
            shutil.rmtree(RESOURCES)
        RESOURCES.mkdir(parents=True)
        with tarfile.open(archive) as bundle:
            bundle.extractall(RESOURCES, filter="data")

    companion = RESOURCES / "companion"
    companion.mkdir()
    for file in ("meterkat.py", "api_cost.py", "devices.py", "discovery.py", "qr.py", "windows_support.py"):
        shutil.copy2(ROOT / "companion" / file, companion / file)
    shutil.copy2(Path(__file__).with_name("desktop_bootstrap.py"), companion)
    shutil.copy2(ROOT / "LICENSE", RESOURCES)
    shutil.copy2(ROOT / "Shared/Fonts/OFL.txt", RESOURCES)


if __name__ == "__main__":
    main()
