#!/bin/bash
set -euo pipefail

source_dir=$1
phase=$2
bin=$HOME/.local/bin/meterkat
config_dir=$HOME/.config/meterkat

wait_for_health() {
    python3 - <<'PY'
import json
import time
from urllib.request import urlopen

for attempt in range(40):
    try:
        with urlopen("http://127.0.0.1:47300/health", timeout=1) as response:
            assert json.load(response)["ok"] is True
        break
    except OSError:
        time.sleep(0.5)
else:
    raise SystemExit("WSL companion did not become healthy")
PY
}

case "$phase" in
    systemd-on)
        printf '[boot]\nsystemd=true\n' > /etc/wsl.conf
        ;;
    systemd-off)
        printf '[boot]\nsystemd=false\n' > /etc/wsl.conf
        ;;
    foreground)
        test "$(cat /proc/1/comm)" != systemd
        sh "$source_dir/install.sh" --files-only
        mkdir -m 700 -p "$config_dir"
        printf '%s\n' '{"announce": false}' > "$config_dir/config.json"
        if "$bin" install > "$HOME/install.log" 2>&1; then
            echo "Service installation unexpectedly succeeded without systemd"
            exit 1
        fi
        grep -q 'WSL is running without systemd' "$HOME/install.log"
        cp "$source_dir/ci/fake_companion.py" "$HOME/fake_companion.py"
        cat > "$HOME/fake-python" <<'SH'
#!/bin/sh
script=$1
shift
exec /usr/bin/python3 "$HOME/fake_companion.py" "$(dirname "$script")" "$@"
SH
        chmod +x "$HOME/fake-python"
        "$HOME/fake-python" "$(readlink -f "$bin")" serve > "$HOME/serve.log" 2>&1 &
        pid=$!
        trap 'kill "$pid"; wait "$pid"' EXIT
        wait_for_health
        "$bin" usage --provider openai | python3 -c 'import json,sys; assert json.load(sys.stdin)["providers"][0]["windows"][0]["percent"] == 11'
        "$bin" history --provider openai | python3 -c 'import json,sys; assert json.load(sys.stdin)["series"][0]["points"][-1][1] == 11'
        "$bin" watch --once --provider openai --at 90
        ;;
    service)
        test "$(cat /proc/1/comm)" = systemd
        for attempt in {1..30}; do
            if test -S "/run/user/$(id -u)/bus"; then break; fi
            sleep 1
        done
        METERKAT_PYTHON="$HOME/fake-python" "$bin" install > "$HOME/install.log" 2>&1
        systemctl --user is-active meterkat.service
        wait_for_health
        local_mode=$(wslinfo --networking-mode)
        test "$local_mode" = nat
        "$bin" config set local-url http://127.0.0.1:47300 >/dev/null
        ;;
    pairing)
        python3 - "$config_dir" <<'PY'
import ipaddress
import json
import pathlib
import subprocess
import sys
import urllib.parse
import urllib.request

config = json.loads((pathlib.Path(sys.argv[1]) / "config.json").read_text())
request = urllib.request.Request("http://127.0.0.1:47300/v1/pairing",
                                 headers={"Authorization": "Bearer " + config["token"]})
with urllib.request.urlopen(request, timeout=5) as response:
    data = json.load(response)
assert data["warning"]
if subprocess.check_output(["wslinfo", "--networking-mode"], text=True).strip() == "mirrored":
    interfaces = json.loads(subprocess.check_output(["ip", "-j", "-4", "addr", "show", "scope", "global"]))
    addresses = {item["local"] for interface in interfaces for item in interface["addr_info"]
                 if ipaddress.ip_address(item["local"]).is_private}
    candidates = {urllib.parse.urlsplit(candidate["url"]).hostname for candidate in data["candidates"]
                  if candidate["kind"] == "local"}
    assert addresses <= candidates, "Mirrored pairing omitted a private IPv4 interface"
print(json.dumps(data))
PY
        ;;
    restart)
        wait_for_health
        systemctl --user is-active meterkat.service
        ;;
    *)
        exit 2
        ;;
esac
