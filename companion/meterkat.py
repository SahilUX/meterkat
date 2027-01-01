#!/usr/bin/env python3
"""meterkat: the Meterkat companion CLI.

Reads the credentials of the already-signed-in AI coding tools on this machine (and any saved API keys),
polls the providers' usage endpoints, and serves a normalized JSON snapshot at GET /v1/usage for the
Meterkat apps, plus the usage history of the current windows at GET /v1/history.
GET /v1/pairing (loopback only) returns the pairing link for the Mac app. A client that sends its name
when it pairs gets its own token (viewer, or owner for `meterkat pair --owner`); one that sends none gets
the shared token. See `meterkat devices`.

Python 3.9+ standard library only. Runs on macOS and Linux.

It never refreshes provider tokens and never writes to the CLIs' credential
stores: refreshing would rotate the refresh token and log the CLI out.
"""

import argparse
import contextlib
import base64
import calendar
import collections
import concurrent.futures
import functools
import getpass
import glob
import hashlib
import hmac
import http.client
import ipaddress
import json
import math
import os
import platform
import plistlib
import re
import secrets
import shlex
import shutil
import signal
import socket
import sqlite3
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import api_cost
import devices
import discovery
import qr

VERSION = "2.5.52"
DEFAULT_PORT = 47300
DEFAULT_CACHE_SECONDS = 60
DEFAULT_POLL_SECONDS = 120
MIN_REFRESH_SECONDS = 15
MAX_WAIT_SECONDS = 300  # longest GET /v1/usage?since=... long-poll
REVOKE_CHECK_SECONDS = 5  # a waiting long-poll checks its device still exists this often
RESET_CATCHUP_SECONDS = 300  # after a window's reset time, refetch until its new cycle shows...
RESET_RETRY_SECONDS = 30     # ...at most this often
HTTP_TIMEOUT = 15
COST_SCAN_SECONDS = 300
KEYCHAIN_ATTEMPTS = 3  # reads of a credential store before giving up
KEYCHAIN_RETRY_DELAY = 1.0  # seconds between them
KEYCHAIN_TOTAL_SECONDS = 20  # most time one fetch spends on credential-store reads
LAST_GOOD_MAX_AGE = 3600  # serve last good provider data on transient errors
EXPIRED_LAST_GOOD_MAX_AGE = 7 * 86400  # ...and, marked stale, while the CLI's token is expired

CONFIG_DIR = os.path.join(os.path.expanduser("~"), ".config", "meterkat")
if os.name == "nt":
    from windows_support import ensure_private_directory, job_process, use_current_user_as_owner

    CONFIG_DIR = os.path.join(os.environ.get("LOCALAPPDATA") or
                              os.path.join(os.path.expanduser("~"), "AppData", "Local"), "Meterkat")

CONFIG_PATH = os.path.join(CONFIG_DIR, "config.json")

LAUNCHD_LABEL = "com.sahil.meterkat.companion"
LAUNCHD_PLIST = os.path.join(os.path.expanduser("~"), "Library", "LaunchAgents", LAUNCHD_LABEL + ".plist")
LAUNCHD_LOG = os.path.join(os.path.expanduser("~"), "Library", "Logs", "meterkat.log")
SYSTEMD_UNIT_NAME = "meterkat.service"
SYSTEMD_UNIT = os.path.join(os.path.expanduser("~"), ".config", "systemd", "user", SYSTEMD_UNIT_NAME)

# The Meterkat Mac app (built from Mac/ in the repo), opened at login by `meterkat install`.
MENUBAR_LABEL = "com.sahil.meterkat.menubar"
MENUBAR_PLIST = os.path.join(os.path.expanduser("~"), "Library", "LaunchAgents", MENUBAR_LABEL + ".plist")
MAC_APP_PATHS = ["/Applications/Meterkat.app",
                 os.path.join(os.path.expanduser("~"), "Applications", "Meterkat.app")]
# Up to 1.4, `aiusage install` built this menu bar app with swiftc.
LEGACY_MENUBAR_APP = os.path.join(os.path.expanduser("~"), "Applications", "AI Usage Companion.app")

# Before 2.0 the project was called AI Usage and the CLI `aiusage`. `meterkat install` removes
# that install (its service holds the same port) and load_config() copies its config once.
OLD_CONFIG_DIR = os.path.join(os.path.expanduser("~"), ".config", "ai-usage-companion")
OLD_LAUNCHD_LABELS = ["com.aiusage.companion", "com.aiusage.menubar"]
OLD_CONFIG_MARKER = ".imported-by-meterkat"
OLD_SYSTEMD_UNIT_NAME = "ai-usage-companion.service"
OLD_MAC_APPS = ["/Applications/AI Usage.app",
                os.path.join(os.path.expanduser("~"), "Applications", "AI Usage.app"),
                LEGACY_MENUBAR_APP]

# `meterkat config set/unset` names -> config.json keys.
URL_KEYS = {"local-url": "localURL", "remote-url": "remoteURL"}
# `meterkat config set-key/unset-key` providers -> config.json keys.
API_KEY_KEYS = {"openrouter": "openrouterKey", "zai": "zaiKey", "copilot": "copilotToken", "deepseek": "deepseekKey",
                "tokenharbor": "tokenHarborKey"}
LOOPBACK = ("127.0.0.1", "::1", "::ffff:127.0.0.1")

CLAUDE_USAGE_URL = "https://api.anthropic.com/api/oauth/usage"
OPENAI_USAGE_URL = "https://chatgpt.com/backend-api/wham/usage"
OPENAI_RESETS_URL = "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits"
OPENCODE_USAGE_URL = "https://opencode.ai/zen/go/v1/usage"
OPENROUTER_KEY_URL = "https://openrouter.ai/api/v1/key"
OPENROUTER_CREDITS_URL = "https://openrouter.ai/api/v1/credits"
COPILOT_USER_URL = "https://api.github.com/copilot_internal/user"
GEMINI_LOAD_URL = "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"
GEMINI_QUOTA_URL = "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"
CURSOR_USAGE_URL = "https://cursor.com/api/usage"
CURSOR_STRIPE_URL = "https://cursor.com/api/auth/stripe"
CURSOR_SUMMARY_URL = "https://cursor.com/api/usage-summary"
CURSOR_DASHBOARD_URL = "https://api2.cursor.sh/aiserver.v1.DashboardService/"  # + GetCurrentPeriodUsage etc.
ZAI_QUOTA_URL = "https://api.z.ai/api/monitor/usage/quota/limit"
KIMI_USAGE_URL = "https://api.kimi.com/coding/v1/usages"
MINIMAX_USAGE_BASES = {"global": "https://api.minimax.io", "cn": "https://api.minimax.cn"}
BAILIAN_CODING_PLAN_API = "zeldaEasy.broadscope-bailian.codingPlan.queryCodingPlanInstanceInfoV2"
DEEPSEEK_BALANCE_URL = "https://api.deepseek.com/user/balance"
TOKEN_HARBOR_URL = "https://tokenharbor.ai/api/cli/free-tier"

FIVE_HOURS = 18000
ONE_DAY = 86400
ONE_WEEK = 604800
ONE_MONTH = 2592000

HISTORY_MAX_AGE = 35 * 86400
HISTORY_MAX_POINTS = 20000   # per series
HISTORY_MIN_GAP = 600        # record an unchanged percent at most this often
HISTORY_SERVED_POINTS = 300  # per series in GET /v1/history

IS_MAC = sys.platform == "darwin"
IS_WINDOWS = os.name == "nt"


# --------------------------------------------------------------------------
# Small helpers
# --------------------------------------------------------------------------

_credentials = collections.deque(maxlen=500)  # parts of the credentials sent, for hide_credentials


def hide_credentials(text):
    """`text` without any credential this process has sent."""
    for part in list(_credentials):
        text = text.replace(part, "[hidden]")
    return text


def log(msg):
    msg = hide_credentials(str(msg))
    stamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    sys.stderr.write("[%s] %s\n" % (stamp, msg))
    sys.stderr.flush()


def iso_utc(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def now_iso():
    return iso_utc(datetime.now(timezone.utc))


_ISO_RE = re.compile(
    r"^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?\s*(Z|[+-]\d{2}:?\d{2})?$",
    re.IGNORECASE,
)


def normalize_time(value):
    """Return 'YYYY-MM-DDTHH:MM:SSZ' (UTC) from ISO strings or epoch numbers."""
    if value is None or isinstance(value, bool):
        return None
    try:
        if isinstance(value, (int, float)):
            ts = float(value)
            if ts > 1e12:  # milliseconds
                ts /= 1000.0
            return iso_utc(datetime.fromtimestamp(ts, timezone.utc))
        if isinstance(value, str):
            s = value.strip()
            if not s:
                return None
            if re.fullmatch(r"\d+(\.\d+)?", s):
                return normalize_time(float(s))
            m = _ISO_RE.match(s)
            if not m:
                return None
            y, mo, d, h, mi, sec, tz = m.groups()
            dt = datetime(int(y), int(mo), int(d), int(h), int(mi), int(sec or 0), tzinfo=timezone.utc)
            if tz and tz.upper() != "Z":
                sign = 1 if tz[0] == "+" else -1
                digits = tz[1:].replace(":", "")
                offset = sign * (int(digits[:2]) * 3600 + int(digits[2:4]) * 60)
                dt = datetime.fromtimestamp(dt.timestamp() - offset, timezone.utc)
            return iso_utc(dt)
    except (ValueError, OverflowError, OSError):
        return None
    return None


def to_float(value):
    if value is None or isinstance(value, bool):
        return None
    try:
        return float(value)
    except (TypeError, ValueError, OverflowError):
        return None


def slug(name):
    s = re.sub(r"[^a-z0-9]+", "_", str(name).lower()).strip("_")
    return s or "model"


def short_hostname():
    return socket.gethostname().split(".")[0]


def jwt_claims(token):
    """Decode a JWT payload without verifying it (only used for hints)."""
    try:
        part = token.split(".")[1]
        part += "=" * (-len(part) % 4)
        return json.loads(base64.urlsafe_b64decode(part.encode()))
    except Exception:
        return {}


def run_cmd(args, timeout=5):
    try:
        out = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout)
        if out.returncode != 0:
            return None
        return out.stdout.decode("utf-8", "replace")
    except Exception:
        return None


def _one_line(text, limit=200):
    return " ".join((text or "").split())[:limit]


def read_secret_cmd(args, timeout=10):
    """Run a command that prints a secret. Returns (stdout, failure): failure is None on success,
    else a short description ("exit 1: <stderr on one line>" or "timeout"). Never includes stdout."""
    try:
        out = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, "timeout"
    except Exception as e:
        return None, "could not run (%s)" % type(e).__name__
    if out.returncode != 0:
        return None, "exit %d: %s" % (out.returncode, _one_line(out.stderr.decode("utf-8", "replace")))
    return out.stdout.decode("utf-8", "replace"), None


def read_secret_with_retry(args, what, timeout=10, expected=None, deadline=None):
    """read_secret_cmd, up to KEYCHAIN_ATTEMPTS times, KEYCHAIN_RETRY_DELAY apart. Returns
    (stdout, failure). A failure for which `expected(failure)` is true (a plain "not found") is
    returned at once, unretried and unlogged; any other final failure is logged once. No attempt
    starts, or runs past, the monotonic time `deadline`."""
    failure = None
    for attempt in range(KEYCHAIN_ATTEMPTS):
        if attempt:
            if deadline is not None and time.monotonic() + KEYCHAIN_RETRY_DELAY >= deadline:
                break
            time.sleep(KEYCHAIN_RETRY_DELAY)
        left = timeout if deadline is None else min(timeout, deadline - time.monotonic())
        if left <= 0:
            failure = failure or "timeout"
            break
        out, failure = read_secret_cmd(args, timeout=left)
        if failure is None and not out.strip():
            failure = "exit 0: empty output"
        if failure is None:
            return out, None
        if expected and expected(failure):
            return None, failure
    log("%s: read failed: %s" % (what, failure))
    return None, failure


def read_json_file(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


def _ssl_context():
    ctx = ssl.create_default_context()
    # python.org builds on macOS ship without CA certs unless the user ran
    # "Install Certificates"; the system bundle fills that gap.
    for path in ("/etc/ssl/cert.pem", "/etc/ssl/certs/ca-certificates.crt"):
        if os.path.exists(path):
            try:
                ctx.load_verify_locations(cafile=path)
            except Exception:
                pass
    return ctx


SSL_CONTEXT = _ssl_context()


class ProviderError(Exception):
    def __init__(self, message, status="error", transient=False, rate_limited=False, retry_after=None,
                 http_code=None, body=None, fallback_status=None, fallback_message=None):
        super().__init__(message)
        # What to report when a transient error has no last good reading to serve.
        self.fallback_status = fallback_status
        self.fallback_message = fallback_message
        self.status = status
        self.transient = transient
        self.rate_limited = rate_limited
        self.retry_after = retry_after
        self.http_code = http_code
        self.body = body


# Header names (lowercase) that carry credentials; dropped when a redirect leaves the original host.
CREDENTIAL_HEADERS = ("authorization", "proxy-authorization", "cookie", "x-api-key", "api-key")


class CredentialSafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Follows redirects as urllib does, but never sends credentials to another host or over plain HTTP.
    urllib's own handler copies every request header, Authorization and Cookie included, to the new URL."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is None:
            return None
        old_url, new_url = urllib.parse.urlsplit(req.full_url), urllib.parse.urlsplit(new.full_url)
        if (old_url.hostname or "").lower() != (new_url.hostname or "").lower() or new_url.scheme != "https":
            for name in list(new.headers) + list(new.unredirected_hdrs):
                if name.lower() in CREDENTIAL_HEADERS:
                    new.remove_header(name)
        return new


SENDABLE = re.compile(r"[\x20-\x7e]*")


def usable_key(key):
    """Whether `key` can be sent in a request header: printable ASCII without spaces."""
    return bool(re.fullmatch(r"[\x21-\x7e]+", key))


def remember_credentials(headers):
    for name, value in headers.items():
        if name.lower() in CREDENTIAL_HEADERS:
            for part in re.split(r"[\s;=]+|%3A%3A", str(value)):
                if len(part) >= 8 and part not in _credentials:
                    _credentials.append(part)


def describe_error(e):
    """An unexpected error's type and place, without its message."""
    trace = e.__traceback__
    while trace is not None and trace.tb_next is not None:
        trace = trace.tb_next
    where = " (%s:%d)" % (os.path.basename(trace.tb_frame.f_code.co_filename), trace.tb_lineno) if trace else ""
    return type(e).__name__ + where


def open_url(req, timeout):
    """Open `req` with the companion's TLS context and a redirect handler that keeps credentials on their host."""
    if not all(SENDABLE.fullmatch(str(value)) for value in req.headers.values()):
        raise ProviderError("The saved key or sign-in has characters that can't be sent. Save it again.")
    remember_credentials(req.headers)
    opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=SSL_CONTEXT),
                                         CredentialSafeRedirectHandler())
    return opener.open(req, timeout=timeout)


def http_get_json(url, headers, auth_message, json_body=None, timeout=None):
    """GET `url`, or POST `json_body` as JSON when given. Returns the parsed JSON response.
    `timeout` defaults to HTTP_TIMEOUT seconds."""
    timeout = timeout or HTTP_TIMEOUT
    data = None
    if json_body is not None:
        data = json.dumps(json_body).encode("utf-8")
        headers = dict(headers, **{"Content-Type": "application/json"})
    req = urllib.request.Request(url, data=data, headers=headers, method="GET" if data is None else "POST")
    try:
        with open_url(req, timeout) as resp:
            body = resp.read()
    except urllib.error.HTTPError as e:
        snippet = ""
        try:
            snippet = hide_credentials(e.read().decode("utf-8", "replace")).strip()[:200]
        except Exception:
            pass
        if e.code in (401, 403):
            raise ProviderError(auth_message + " (HTTP %d)" % e.code, http_code=e.code, body=snippet)
        if e.code == 429:
            retry = to_float(e.headers.get("Retry-After")) if e.headers else None
            raise ProviderError("Rate limited by provider (HTTP 429); will retry later.",
                                transient=True, rate_limited=True, retry_after=retry)
        raise ProviderError("HTTP %d from %s: %s" % (e.code, urllib.parse.urlsplit(url).hostname, snippet),
                            transient=e.code >= 500, http_code=e.code, body=snippet)
    except urllib.error.URLError as e:
        raise ProviderError("Network error: %s" % getattr(e, "reason", e), transient=True)
    except (socket.timeout, TimeoutError):
        raise ProviderError("Timed out after %ds" % timeout, transient=True)
    except (http.client.HTTPException, OSError) as e:
        # A dropped connection (RemoteDisconnected, IncompleteRead, a reset) isn't wrapped in URLError.
        raise ProviderError("Network error: %s" % (isinstance(e, OSError) and str(e) or type(e).__name__), transient=True)
    try:
        return json.loads(body.decode("utf-8"))
    except Exception:
        raise ProviderError("Provider returned invalid JSON", transient=True)


# Fixed window types, safe to match on (labels are for display and may change).
# `model` is a per-model window; its period is in `windowSeconds`.
WINDOW_KINDS = ("session", "weekly", "daily", "monthly", "model", "credit")


MAX_WINDOW_SECONDS = 366 * 86400


def make_window(wid, kind, label, percent, resets_at, window_seconds):
    """`percent` is clamped to 0-100 (NaN or a missing value is 0) and `windowSeconds` to a positive
    whole number of seconds up to 366 days (else null), so no non-finite number reaches the JSON."""
    assert kind in WINDOW_KINDS, "unknown window kind %r" % kind
    pct = to_float(percent)
    pct = 0.0 if pct is None or math.isnan(pct) else max(0.0, min(100.0, pct))
    secs = to_float(window_seconds)
    secs = int(min(secs, MAX_WINDOW_SECONDS)) if secs is not None and math.isfinite(secs) and secs > 0 else None
    return {
        "id": wid,
        "kind": kind,
        "label": label,
        "percent": round(pct, 1),
        "resetsAt": resets_at,
        "windowSeconds": secs,
    }


# Providers whose parsers no tester has checked against a real account. Each of their provider objects
# carries `"untested": true` in /v1/usage (the key is left out for verified providers), so clients can say
# the numbers may be wrong. Remove a provider once someone confirms its numbers match the provider's own page.
UNTESTED_PROVIDERS = frozenset({"cursor", "zai", "kimi", "gemini", "antigravity"})


def provider_result(pid, name, status="ok", plan=None, account=None, error=None, windows=None, fetched=True,
                    details=None, breakdown=None, plan_name=None, banked_resets=None):
    """`details` is a list of (label, value) pairs; it and `breakdown` are left out when empty.
    `plan_name` is the plan's display name (`planName`), left out when unknown; `plan` stays the raw id.
    `banked_resets` (`bankedResets`) is left out unless the account has some.
    Providers in UNTESTED_PROVIDERS get `"untested": true`, whatever the status."""
    result = {
        "id": pid,
        "name": name,
        "plan": plan,
    }
    if plan_name:
        result["planName"] = plan_name
    result.update({
        "account": account,
        "status": status,
        "error": error,
        "fetchedAt": now_iso() if fetched else None,
        "windows": windows or [],
    })
    if details:
        result["details"] = [{"label": label, "value": value} for label, value in details]
    if breakdown:
        result["breakdown"] = breakdown
    if banked_resets:
        result["bankedResets"] = banked_resets
    if pid in UNTESTED_PROVIDERS:
        result["untested"] = True
    return result


CURRENCY_SYMBOLS = {"USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥"}


def format_money(amount, currency="USD", places=2):
    code = str(currency or "USD").upper()
    text = "%.*f" % (places, abs(amount))
    symbol = CURRENCY_SYMBOLS.get(code)
    text = symbol + text if symbol else "%s %s" % (text, code)
    return "-" + text if amount < 0 else text


def compact_count(n):
    """136900 -> '136.9k'."""
    for size, suffix in ((1e9, "B"), (1e6, "M"), (1e3, "k")):
        if n >= size:
            return "%.1f%s" % (n / size, suffix)
    return "%d" % n


def relative_age(seconds):
    seconds = max(0, int(seconds))
    for size, unit in ((86400, "day"), (3600, "hour"), (60, "minute")):
        if seconds >= size:
            n = seconds // size
            return "%d %s%s ago" % (n, unit, "" if n == 1 else "s")
    return "just now"


def humanize(value):
    """'out_of_credits' -> 'out of credits'."""
    return str(value).replace("_", " ").strip()


# --------------------------------------------------------------------------
# Claude
# --------------------------------------------------------------------------

CLAUDE_EXPIRED = "Claude token expired — run `claude` once on this machine to refresh it."


def claude_config_dir():
    env = os.environ.get("CLAUDE_CONFIG_DIR")
    return os.path.expanduser(env) if env else default_claude_dir()


def default_claude_dir():
    return os.path.join(os.path.expanduser("~"), ".claude")


def claude_account_file(home):
    """Where Claude Code records the signed-in account of the config folder `home`."""
    base = os.path.expanduser("~") if home == default_claude_dir() else home
    return os.path.join(base, ".claude.json")


def read_claude_account(home):
    data = read_json_file(claude_account_file(home))
    account = data.get("oauthAccount") if isinstance(data, dict) else None
    return account if isinstance(account, dict) else {}


def claude_keychain_services(home=None):
    """Keychain items Claude Code may store its credentials under, most specific first. With `home`,
    only that config folder's own item: the other one belongs to another account."""
    def own(path):
        return "Claude Code-credentials-" + hashlib.sha256(path.encode()).hexdigest()[:8]

    shared = "Claude Code-credentials"
    if home is not None:
        return [shared if home == default_claude_dir() else own(home)]
    if not os.environ.get("CLAUDE_CONFIG_DIR"):
        return [shared]
    mine = read_claude_account(claude_config_dir()).get("accountUuid")
    other = read_claude_account(default_claude_dir()).get("accountUuid")
    return [own(claude_config_dir())] + ([] if other and mine != other else [shared])


KEYCHAIN_ITEM_MISSING = 44  # `security`: "The specified item could not be found in the keychain."


def claude_signed_in_hint(home=None):
    """True when .claude.json records a signed-in account: the one in `home` or CLAUDE_CONFIG_DIR when
    that is set, else ~/.claude.json."""
    if home is not None:
        return bool(read_claude_account(home))
    env = os.environ.get("CLAUDE_CONFIG_DIR")
    base = os.path.expanduser(env) if env else os.path.expanduser("~")
    data = read_json_file(os.path.join(base, ".claude.json"))
    return isinstance(data, dict) and isinstance(data.get("oauthAccount"), dict) and bool(data["oauthAccount"])


def read_claude_credentials_checked(home=None):
    """(credentials or None, keychain_failed). `keychain_failed` is True when a macOS keychain
    read failed for a reason other than a missing item, or the item is missing while
    ~/.claude.json shows an account (Claude Code may be rewriting it)."""
    failed = False
    if IS_MAC:
        hint = claude_signed_in_hint(home)
        missing = "exit %d:" % KEYCHAIN_ITEM_MISSING
        deadline = time.monotonic() + KEYCHAIN_TOTAL_SECONDS
        for service in claude_keychain_services(home):
            out, failure = read_secret_with_retry(
                ["security", "find-generic-password", "-s", service, "-w"], "Claude keychain item",
                # Another folder's missing item is most often one left behind: not worth holding up the poll.
                expected=None if hint and home is None else (lambda f: f.startswith(missing)), deadline=deadline)
            if failure is None:
                try:
                    return json.loads(out.strip()), False
                except ValueError:
                    failure = "unparseable output"
                    log("Claude keychain item: %s" % failure)
            if hint or not failure.startswith(missing):
                failed = True
    return read_json_file(os.path.join(home or claude_config_dir(), ".credentials.json")), failed


def read_claude_credentials():
    """Return the parsed credentials JSON, or None if not signed in."""
    return read_claude_credentials_checked()[0]


def claude_account_email(home=None):
    if home is not None:
        return read_claude_account(home).get("emailAddress") or None
    env = os.environ.get("CLAUDE_CONFIG_DIR")
    candidates = []
    if env:
        candidates.append(os.path.join(os.path.expanduser(env), ".claude.json"))
    candidates.append(os.path.join(os.path.expanduser("~"), ".claude.json"))
    for path in candidates:
        data = read_json_file(path)
        if isinstance(data, dict):
            acct = data.get("oauthAccount")
            if isinstance(acct, dict) and acct.get("emailAddress"):
                return acct["emailAddress"]
    return None


def claude_scope_name(obj, humanize_id=False):
    """Name of a limit's model or surface: {display_name, id}, or a bare string id. None if there is none."""
    if isinstance(obj, dict):
        name, shown = obj.get("display_name"), True
        if not (isinstance(name, str) and name.strip()):
            name, shown = obj.get("id"), False
    else:
        name, shown = obj, False
    if not (isinstance(name, str) and name.strip()):
        return None
    name = name.strip()
    if humanize_id and not shown and name == name.lower():
        return re.sub(r"[_\-\s]+", " ", name).strip().title()  # 'claude_code' -> 'Claude Code'
    return name


def parse_claude_windows(data):
    windows = []
    seen = set()

    def add(w):
        if w["id"] not in seen:
            seen.add(w["id"])
            windows.append(w)

    limits = data.get("limits")
    if isinstance(limits, list):
        for item in limits:
            if not isinstance(item, dict):
                continue
            kind = item.get("kind")
            pct = to_float(item.get("percent"))
            if pct is None:
                pct = to_float(item.get("utilization"))
            if pct is None:
                continue
            resets = normalize_time(item.get("resets_at"))
            if kind == "session":
                add(make_window("five_hour", "session", "5-hour", pct, resets, FIVE_HOURS))
            elif kind == "weekly_all":
                add(make_window("weekly", "weekly", "Weekly", pct, resets, ONE_WEEK))
            elif kind == "weekly_scoped":
                scope = item.get("scope") if isinstance(item.get("scope"), dict) else {}
                name = claude_scope_name(scope.get("model"))
                if name:
                    add(make_window("weekly_" + slug(name), "model", name, pct, resets, ONE_WEEK))
                else:
                    # A limit scoped to a surface (Claude Code only, say) has no model. Its id has a double
                    # underscore, which slug() never produces, so it can't collide with a model window.
                    surface = claude_scope_name(scope.get("surface"), humanize_id=True)
                    if surface:
                        add(make_window("weekly_surface__" + slug(surface), "model", surface, pct, resets,
                                        ONE_WEEK))

    # Legacy fields: fill anything the limits array didn't cover.
    legacy = [
        ("five_hour", "five_hour", "session", "5-hour", FIVE_HOURS),
        ("seven_day", "weekly", "weekly", "Weekly", ONE_WEEK),
        ("seven_day_opus", "weekly_opus", "model", "Opus", ONE_WEEK),
        ("seven_day_sonnet", "weekly_sonnet", "model", "Sonnet", ONE_WEEK),
    ]
    for key, wid, kind, label, secs in legacy:
        obj = data.get(key)
        if isinstance(obj, dict):
            pct = to_float(obj.get("utilization"))
            if pct is not None:
                add(make_window(wid, kind, label, pct, normalize_time(obj.get("resets_at")), secs))
    return windows


def claude_extra_text(enabled, limit_reached, reason, used, limit, currency, places):
    """'Off (out of credits) · $0.00 of $76.26 this month'. `used` and `limit` are in major units."""
    state = "On" if enabled else "Off"
    if limit_reached:
        state += " (limit reached)"
    elif not enabled and reason:
        state += " (%s)" % humanize(reason)
    if limit is not None:
        return "%s · %s of %s this month" % (state, format_money(used, currency, places),
                                              format_money(limit, currency, places))
    if used:
        return "%s · %s this month" % (state, format_money(used, currency, places))
    return state


def claude_extra_usage(extra):
    """Amounts in `extra_usage` are in minor units."""
    places = extra.get("decimal_places")
    places = int(places) if to_float(places) is not None else 2
    used = (to_float(extra.get("used_credits")) or 0.0) / 10.0 ** places
    limit = to_float(extra.get("monthly_limit"))
    if limit is not None:
        limit /= 10.0 ** places
    return claude_extra_text(bool(extra.get("is_enabled")), bool(extra.get("spend_limit_reached")),
                             extra.get("disabled_reason"), used, limit, extra.get("currency") or "USD", places)


def claude_money_field(obj):
    """{amount_minor, exponent[, currency]} -> (major units, exponent, currency), or None."""
    if not isinstance(obj, dict):
        return None
    minor, exp = to_float(obj.get("amount_minor")), to_float(obj.get("exponent"))
    if minor is None or exp is None or minor < 0 or minor != minor or abs(minor) == float("inf") or not 0 <= exp <= 6 \
            or exp != int(exp):
        return None
    cur = obj.get("currency")
    return minor / 10.0 ** int(exp), int(exp), cur if isinstance(cur, str) and cur else None


def claude_spend(spend, limit_reached=None):
    """The extra-usage line from the structured `spend` object, or None if it isn't usable.

    `limit_reached` is the server's flag from `extra_usage`; without it, it is derived from the amounts."""
    if not isinstance(spend, dict) or not isinstance(spend.get("enabled"), bool):
        return None
    used = claude_money_field(spend.get("used"))
    limit = claude_money_field(spend.get("limit"))
    if used is None:
        return None
    if spend.get("limit") is not None and limit is None:
        return None
    currency = used[2] or (limit[2] if limit else None) or "USD"
    if isinstance(limit_reached, bool):
        reached = limit_reached
    else:
        reached = limit is not None and limit[0] > 0 and used[0] >= limit[0]
    reason = spend.get("disabled_reason")
    return claude_extra_text(spend["enabled"], reached, reason if isinstance(reason, str) else None,
                             used[0], limit[0] if limit else None, currency, used[1])


def claude_share_details(data):
    """'Fable allowance: Up to 50% of weekly', from `weekly_scoped_shares` and the limits they point at."""
    shares, limits = data.get("weekly_scoped_shares"), data.get("limits")
    if not isinstance(shares, list) or not isinstance(limits, list):
        return []
    details = []
    for share in shares:
        if not isinstance(share, dict):
            continue
        idx, allowance = share.get("limit_index"), to_float(share.get("allowance_percent_of_weekly"))
        if isinstance(idx, bool) or not isinstance(idx, int) or not 0 <= idx < len(limits):
            continue
        if allowance is None or not 0 <= allowance <= 100:
            continue
        limit = limits[idx]
        scope = limit.get("scope") if isinstance(limit, dict) and isinstance(limit.get("scope"), dict) else {}
        name = claude_scope_name(scope.get("model")) or claude_scope_name(scope.get("surface"), humanize_id=True)
        if name:
            details.append((name + " allowance", "Up to %s%% of weekly" % ("%d" % allowance if allowance == int(allowance)
                                                                          else "%.1f" % allowance)))
    return details


_logged_claude_dollar_windows = set()


def log_unknown_claude_windows(data):
    """Log (once per process) the key names of dollar-denominated windows we don't show. Never values."""
    for key, obj in data.items():
        if key in ("five_hour", "seven_day") or not isinstance(obj, dict) or key in _logged_claude_dollar_windows:
            continue
        if to_float(obj.get("limit_dollars")) is None and to_float(obj.get("used_dollars")) is None:
            continue
        _logged_claude_dollar_windows.add(key)
        log("Claude usage has an unrecognised dollar window %r with keys %s" % (str(key)[:40], sorted(str(k)[:40] for k in obj)))


def parse_claude_details(data):
    details = []
    try:
        log_unknown_claude_windows(data)
    except Exception:
        pass
    text = None
    try:
        extra = data.get("extra_usage")
        flag = extra.get("spend_limit_reached") if isinstance(extra, dict) else None
        text = claude_spend(data.get("spend"), flag)
    except (TypeError, ValueError, OverflowError):
        text = None
    if text is None and isinstance(data.get("extra_usage"), dict):
        text = claude_extra_usage(data["extra_usage"])
    if text is not None:
        details.append(("Extra usage", text))
    try:
        details.extend(claude_share_details(data))
    except (TypeError, ValueError):
        pass
    if data.get("member_dashboard_available") is True:
        details.append(("Team insights", "Available on claude.ai"))
    return details


def parse_claude_breakdown(data):
    """The weekly split by product (Claude Code, chats, Cowork...), when there is usage to split."""
    split = data.get("seven_day_breakdown")
    if not isinstance(split, dict) or not isinstance(split.get("rows"), list):
        return None
    rows = []
    for row in split["rows"]:
        pct = to_float(row.get("percent")) if isinstance(row, dict) else None
        if pct is None or not row.get("key"):
            continue
        rows.append({"key": str(row["key"]), "label": str(row.get("display_name") or row["key"]),
                     "percent": round(pct, 1)})
    if not any(r["percent"] > 0 for r in rows):
        return None
    return {"title": "Weekly usage by product", "window": "weekly",
            "asOf": normalize_time(split.get("as_of")), "rows": rows}


CLAUDE_NOT_SIGNED_IN = "Claude Code is not signed in on this machine — run `claude` and log in."

# subscriptionType -> display name. "max" covers Max (5x) and Ultra (20x); rateLimitTier tells them apart.
CLAUDE_PLAN_NAMES = {"free": "Free", "pro": "Pro", "max": "Max", "ultra": "Ultra", "team": "Team",
                     "enterprise": "Enterprise"}


def claude_plan_name(subscription, tier):
    """The plan's display name ("Pro", "Max", "Ultra"), or None for a value we don't know."""
    plan = str(subscription or "").strip().lower()
    if plan == "max" and "max_20x" in str(tier or "").lower():
        return "Ultra"
    return CLAUDE_PLAN_NAMES.get(plan)



def fetch_claude(home=None):
    """Usage of the account signed in to the config folder `home` (default: the primary one)."""
    name = "Claude"
    creds, keychain_failed = read_claude_credentials_checked(home)
    oauth = creds.get("claudeAiOauth") if isinstance(creds, dict) else None
    if not isinstance(oauth, dict) or not oauth.get("accessToken"):
        if keychain_failed and claude_signed_in_hint(home):
            # Claude Code rewrites the item when it renews its token, so one read can fail while the
            # user is still signed in. Let the Poller serve the last good reading.
            raise ProviderError("Could not read Claude Code's credentials from the keychain", transient=True,
                                fallback_status="not_signed_in", fallback_message=CLAUDE_NOT_SIGNED_IN)
        return provider_result("claude", name, status="not_signed_in", fetched=False,
                               error=CLAUDE_NOT_SIGNED_IN)
    plan = oauth.get("subscriptionType") or None
    plan_name = claude_plan_name(plan, oauth.get("rateLimitTier"))
    account = claude_account_email(home)
    expires = to_float(oauth.get("expiresAt"))
    if expires and expires / 1000.0 < time.time():
        return provider_result("claude", name, status="error", plan=plan, account=account, error=CLAUDE_EXPIRED,
                               plan_name=plan_name)
    headers = {
        "Authorization": "Bearer " + oauth["accessToken"],
        "anthropic-beta": "oauth-2025-04-20",
        "User-Agent": "claude-code/2.1.0",
        "Accept": "application/json",
    }
    data = http_get_json(CLAUDE_USAGE_URL, headers, CLAUDE_EXPIRED)
    if not isinstance(data, dict):
        raise ProviderError("Unexpected response from Claude usage endpoint", transient=True)
    return provider_result("claude", name, plan=plan, account=account, windows=parse_claude_windows(data),
                           details=parse_claude_details(data), breakdown=parse_claude_breakdown(data),
                           plan_name=plan_name)


# --------------------------------------------------------------------------
# OpenAI (ChatGPT / Codex)
# --------------------------------------------------------------------------

OPENAI_EXPIRED = "Codex token expired — run `codex` once on this machine to refresh it."


def codex_home():
    env = os.environ.get("CODEX_HOME")
    return os.path.expanduser(env) if env else os.path.join(os.path.expanduser("~"), ".codex")


# Window lengths with a name: slot (also the window id) -> (kind, label, shortest, longest).
OPENAI_SLOTS = {
    "five_hour": ("session", "5-hour", 0, 6 * 3600),
    "daily": ("daily", "Daily", 20 * 3600, 30 * 3600),
    "weekly": ("weekly", "Weekly", 6 * 86400, 8 * 86400),
    "monthly": ("monthly", "Monthly", 28 * 86400, 31 * 86400),
}
# The kind of a window whose length has no name. Clients print the label for it,
# while `model` reads as "weekly" on iPhone and weekly/daily/monthly name a period
# it doesn't have. `watch` stops at the stricter 85% for it, the safe side of a guess.
OPENAI_UNNAMED_KIND = "session"
# Response keys that aren't a new allowance: the parsers read them or they aren't usage.
OPENAI_KNOWN_KEYS = {"rate_limit", "additional_rate_limits", "credits", "code_review_rate_limit",
                     "rate_limit_reset_credits", "spend_control", "model_usage"}
OPENAI_KNOWN_RATE_KEYS = {"primary_window", "secondary_window"}


def openai_slot_for(secs):
    """The named slot for a window length in seconds, or None."""
    for slot, (_, _, shortest, longest) in OPENAI_SLOTS.items():
        if shortest <= secs <= longest:
            return slot
    return None


def openai_length_label(secs):
    """A label from a window's real length: "3-day", "12-hour", "30-minute"."""
    if secs < 60:
        amount, unit = secs, "second"
    elif secs < 3600:
        amount, unit = secs / 60.0, "minute"
    elif secs < 2 * 86400:
        amount, unit = secs / 3600.0, "hour"
    else:
        amount, unit = secs / 86400.0, "day"
    return "%s-%s" % (("%.1f" % amount).rstrip("0").rstrip("."), unit)


def openai_window_from(win, default_slot):
    """Return (slot, pct, resets, secs) for a rate-limit window dict.
    `slot` is None for a length outside OPENAI_SLOTS; a missing length means the default slot."""
    if not isinstance(win, dict):
        return None
    pct = to_float(win.get("used_percent"))
    if pct is None:
        return None
    secs = to_float(win.get("limit_window_seconds"))
    secs = int(secs) if secs is not None and math.isfinite(secs) and secs >= 1 else None
    slot = default_slot if secs is None else openai_slot_for(secs)
    resets = normalize_time(win.get("reset_at"))
    if resets is None and to_float(win.get("reset_after_seconds")) is not None:
        resets = normalize_time(time.time() + float(win["reset_after_seconds"]))
    if secs is None:
        secs = FIVE_HOURS if slot == "five_hour" else ONE_WEEK
    return slot, pct, resets, secs


def openai_window_id(slot, secs, suffix, seen):
    """(id, named) for a window, or (None, named) when one of the same length is already listed.
    A second length in the same slot gets an id from its length, so it isn't dropped."""
    named = slot is not None
    wid = (slot or "window_%d" % secs) + suffix
    if wid in seen and seen[wid] != secs:
        named = False
        wid = "window_%d%s" % (secs, suffix)
    if wid in seen:
        return None, named
    seen[wid] = secs
    return wid, named


def log_new_openai_allowance(data, rate):
    """Log the keys when the response carries a usage-like object the parsers don't read."""
    def looks_new(key, value):
        name = str(key).lower()
        return isinstance(value, dict) and ("used_percent" in value or "limit_window_seconds" in value
                                            or "allowance" in name or "token" in name)

    found = [str(k) for k, v in data.items() if k not in OPENAI_KNOWN_KEYS and looks_new(k, v)]
    found += ["rate_limit.%s" % k for k, v in rate.items() if k not in OPENAI_KNOWN_RATE_KEYS and looks_new(k, v)]
    if found:
        log_shape_once("openai", "allowance-like object (%s)" % ", ".join(sorted(found)), data,
                       once_key="openai:allowance")


def log_unnamed_openai_window(data):
    log_shape_once("openai", "rate-limit window length", data, once_key="openai:window")


def parse_openai_windows(data):
    windows = []
    seen = {}  # window id -> its length in seconds
    rate = data.get("rate_limit") if isinstance(data.get("rate_limit"), dict) else {}
    log_new_openai_allowance(data, rate)
    for key, default_slot in (("primary_window", "five_hour"), ("secondary_window", "weekly")):
        parsed = openai_window_from(rate.get(key), default_slot)
        if not parsed:
            continue
        slot, pct, resets, secs = parsed
        wid, named = openai_window_id(slot, secs, "", seen)
        if not named:
            log_unnamed_openai_window(data)
        if wid is None:
            continue
        if named:
            kind, label = OPENAI_SLOTS[slot][:2]
        else:
            kind = OPENAI_SLOTS[slot][0] if slot else OPENAI_UNNAMED_KIND
            label = openai_length_label(secs)
        windows.append(make_window(wid, kind, label, pct, resets, secs))

    extra = data.get("additional_rate_limits")
    entries = []
    if isinstance(extra, list):
        entries = [(None, e) for e in extra]
    elif isinstance(extra, dict):
        entries = list(extra.items())
    for key, entry in entries:
        try:
            if not isinstance(entry, dict):
                continue
            label = (entry.get("limit_name") or entry.get("display_name") or entry.get("name")
                     or entry.get("model") or entry.get("metered_feature") or key)
            if not label:
                continue
            label = str(label)
            inner = entry.get("rate_limit") if isinstance(entry.get("rate_limit"), dict) else entry
            for wkey, default_slot in (("primary_window", "five_hour"), ("secondary_window", "weekly")):
                parsed = openai_window_from(inner.get(wkey), default_slot)
                if not parsed:
                    continue
                slot, pct, resets, secs = parsed
                wid, named = openai_window_id(slot, secs, "_" + slug(label), seen)
                if not named:
                    log_unnamed_openai_window(data)
                if wid is None:
                    continue
                shown = label if named else "%s %s" % (label, openai_length_label(secs))
                windows.append(make_window(wid, "model", shown, pct, resets, secs))
        except Exception:
            continue
    spend = openai_spend_window(data, seen)
    if spend:
        windows.append(spend)
    return windows


def openai_spend_window(data, seen):
    """A Business/Enterprise admin-set per-user spend limit (spend_control.individual_limit), or None."""
    control = data.get("spend_control")
    limit = control.get("individual_limit") if isinstance(control, dict) else None
    if limit is None:
        return None
    pct = to_float(limit.get("used_percent")) if isinstance(limit, dict) else None
    if isinstance(limit, dict) and pct is None:
        total, used = to_float(limit.get("limit")), to_float(limit.get("used"))
        if total and total > 0 and used is not None:
            pct = used / total * 100.0
    if pct is None or not math.isfinite(pct) or "spend_limit" in seen:
        log_shape_once("openai", "spend limit", data, once_key="openai:spend")
        return None
    seen["spend_limit"] = ONE_MONTH
    resets = normalize_time(limit.get("reset_at"))
    # With a reset time it's a monthly limit; without one it's a plain credit cap.
    kind = "monthly" if resets else "credit"
    return make_window("spend_limit", kind, "Monthly spend limit", min(max(pct, 0.0), 100.0), resets, ONE_MONTH)


OPENAI_REACHED_REASONS = {
    "rate_limit_reached": "usage limit reached",
    "workspace_owner_credits_depleted": "workspace credits used up",
    "workspace_member_credits_depleted": "workspace credits used up (ask the workspace owner)",
    "workspace_owner_usage_limit_reached": "workspace usage limit reached",
    "workspace_member_usage_limit_reached": "workspace usage limit reached (ask the workspace owner)",
}


def openai_extra_details(data):
    """Details from rate_limit_reached_type, spend_control.reached and model_usage."""
    details = []
    reached = data.get("rate_limit_reached_type")
    kind = reached.get("type") if isinstance(reached, dict) else None
    if isinstance(kind, str) and kind:
        reason = OPENAI_REACHED_REASONS.get(kind)
        if reason is None:
            reason = kind.replace("_", " ")
            log_shape_once("openai", "rate_limit_reached_type", data, once_key="openai:reached")
        details.append(("Limit reason", reason.capitalize()))
    control = data.get("spend_control")
    if isinstance(control, dict) and control.get("reached") is True:
        details.append(("Spend limit", "Reached"))
    usage = data.get("model_usage")
    if isinstance(usage, dict):
        for model, entry in usage.items():
            if not isinstance(entry, dict) or entry.get("available") is not False:
                continue
            until = normalize_time(entry.get("available_at"))
            left = _time_left(until) if until else None
            text = "Unavailable" + (" · back in %s" % left if left else "")
            details.append((str(model), text))
    return details


def _count(value):
    number = to_float(value)
    return int(min(number, 9999)) if number is not None and math.isfinite(number) and number >= 0 else None


MAX_LISTED_RESETS = 20


def parse_openai_resets(data, listing=None):
    """Banked limit resets: {"available", "usableNow"?, "credits": [{"title"?, "expiresAt"}]}, soonest
    to expire first, or None without any. `usableNow` can be lower, as a reset is only accepted when
    a limit would change. `listing` is the reset-credits response; without it `credits` is empty.
    Credit ids stay in the companion."""
    summary = data.get("rate_limit_reset_credits")
    if not isinstance(summary, dict):
        return None
    usable = _count(summary.get("applicable_available_count"))
    available = _count(summary.get("available_count"))
    if available is None:
        available = usable
    if not available:
        return None
    now = now_iso()
    credits = []
    rows = listing.get("credits") if isinstance(listing, dict) else None
    for row in rows if isinstance(rows, list) else []:
        if not isinstance(row, dict) or row.get("status") != "available":
            continue
        expires = normalize_time(row.get("expires_at"))
        if not expires and row.get("expires_at") is not None:
            continue  # null means it doesn't expire, so an unreadable date can't be shown as one
        if expires and expires <= now:
            continue  # the list is cached, so a reset can expire while it's kept
        credit = {"expiresAt": expires}
        title = row.get("title")
        title = "".join(c for c in title if c.isprintable()).strip() if isinstance(title, str) else ""
        if title:
            credit["title"] = title[:80]
        credits.append(credit)
    credits.sort(key=lambda c: (c["expiresAt"] is None, c["expiresAt"] or ""))
    banked = {"available": available, "credits": credits[:min(available, MAX_LISTED_RESETS)]}
    if usable is not None:
        banked["usableNow"] = min(usable, available)
    return banked


def without_expired_resets(result):
    """`result`, an earlier reading, less the banked resets that have expired since."""
    banked = result.get("bankedResets")
    if not banked:
        return result
    now = now_iso()
    credits = [c for c in banked["credits"] if not c["expiresAt"] or c["expiresAt"] > now]
    expired = len(banked["credits"]) - len(credits)
    if not expired:
        return result
    left = dict(banked, credits=credits, available=max(banked["available"] - expired, 0))
    if "usableNow" in left:
        left["usableNow"] = min(left["usableNow"], left["available"])
    result = dict(result, bankedResets=left)
    details = [dict(d, value=banked_resets_text(left)) if d["label"] == BANKED_RESETS_LABEL else d
               for d in result.get("details", [])]
    if not left["available"]:
        del result["bankedResets"]
        details = [d for d in details if d["label"] != BANKED_RESETS_LABEL]
    result["details"] = details
    if not details:
        del result["details"]
    return result


def banked_resets_text(banked):
    """"2 available, 1 usable now · next expires in 5d 3h"."""
    text = "%d available" % banked["available"]
    if banked.get("usableNow", banked["available"]) < banked["available"]:
        text += ", %d usable now" % banked["usableNow"]
    left = next((_time_left(c["expiresAt"]) for c in banked["credits"] if c["expiresAt"]), None)
    return text + (" · next expires in %s" % left if left else "")


# (account id, email) -> (monotonic time to read again, available count, reset-credits response). The list
# only changes when a reset is granted, used or expires, so it's kept for an hour or until the count changes.
_openai_resets_cache = {}
BANKED_RESETS_LABEL = "Limit resets available"
OPENAI_RESETS_TTL = 3600
OPENAI_RESETS_RETRY = 600
OPENAI_RESETS_TIMEOUT = 5


def openai_resets_listing(data, headers, account):
    """The reset-credits response, or None when there are none or it can't be read: the count from the
    usage response is still shown then."""
    summary = parse_openai_resets(data)
    if not summary:
        _openai_resets_cache.pop(account, None)
        return None
    cached = _openai_resets_cache.get(account)
    now = time.monotonic()
    if cached and cached[1] == summary["available"] and now < cached[0]:
        return cached[2]
    keep = OPENAI_RESETS_TTL
    try:
        listing = http_get_json(OPENAI_RESETS_URL, headers, OPENAI_EXPIRED, timeout=OPENAI_RESETS_TIMEOUT)
    except ProviderError as e:
        log("openai: banked resets list not read (%s)" % (
            "rate limited" if e.rate_limited else "HTTP %d" % e.http_code if e.http_code else "no answer"))
        listing = cached[2] if cached and cached[1] == summary["available"] else None
        keep = min(max(keep, e.retry_after or 0), 86400) if e.rate_limited else OPENAI_RESETS_RETRY
    _openai_resets_cache[account] = (now + keep, summary["available"], listing)
    return listing


def parse_openai_details(data, banked=None):
    details = []
    rate = data.get("rate_limit") if isinstance(data.get("rate_limit"), dict) else {}
    if rate.get("limit_reached") is True:
        details.append(("Limit reached", "Yes, until the limit resets"))
    credits = data.get("credits")
    if isinstance(credits, dict):
        balance = to_float(credits.get("balance"))
        if credits.get("unlimited"):
            details.append(("Credits", "Unlimited"))
        elif credits.get("has_credits") or balance:
            details.append(("Credits", format_money(balance or 0.0)))
    if banked:
        details.append((BANKED_RESETS_LABEL, banked_resets_text(banked)))
    review = data.get("code_review_rate_limit")
    if isinstance(review, dict):
        parsed = openai_window_from(review.get("primary_window") or review, "weekly")
        if review.get("limit_reached") is True:
            details.append(("Code review", "Limit reached"))
        elif parsed:
            text = "%.0f%% used" % parsed[1]
            left = _time_left(parsed[2])
            details.append(("Code review", text + (" · resets in %s" % left if left else "")))
    return details + openai_extra_details(data)


# plan_type -> display name: the plan id in words ("pro" stays "Pro"). Unknown values get no planName.
OPENAI_PLAN_NAMES = {
    "free": "Free", "go": "Go", "plus": "Plus",
    "prolite": "Pro Lite", "pro": "Pro", "promax": "Pro Max",
    "team": "Team", "business": "Business",
    "self_serve_business_prolite": "Business Pro Lite",
    "self_serve_business_usage_based": "Business (usage-based)",
    "enterprise": "Enterprise", "enterprise_cbp_usage_based": "Enterprise (usage-based)",
    "edu": "Edu", "edu_plus": "Edu Plus", "edu_pro": "Edu Pro",
}


def openai_plan_name(plan_type):
    return OPENAI_PLAN_NAMES.get(str(plan_type or "").strip().lower())


def openai_headers(access, account_id):
    headers = {
        "Authorization": "Bearer " + access,
        "User-Agent": "codex_cli_rs/0.50.0",
        "Accept": "application/json",
    }
    if account_id:
        headers["ChatGPT-Account-Id"] = account_id
    return headers


def fetch_openai(home=None):
    """Usage of the account signed in to the Codex folder `home` (default: the primary one)."""
    name = "ChatGPT"
    path = os.path.join(home or codex_home(), "auth.json")
    auth = read_json_file(path)
    tokens = auth.get("tokens") if isinstance(auth, dict) else None
    if not isinstance(tokens, dict) or not tokens.get("access_token"):
        msg = "Codex CLI is not signed in with ChatGPT on this machine — run `codex login`."
        if auth is None and os.path.exists(path):  # Codex may be rewriting it
            raise ProviderError("Could not read Codex's sign-in file", transient=True,
                                fallback_status="not_signed_in", fallback_message=msg)
        if isinstance(auth, dict) and auth.get("OPENAI_API_KEY"):
            msg = "Codex CLI is using an API key; plan usage needs a ChatGPT sign-in (`codex login`)."
        return provider_result("openai", name, status="not_signed_in", error=msg, fetched=False)
    access = tokens["access_token"]
    id_claims = jwt_claims(tokens.get("id_token") or "")
    auth_claims = id_claims.get("https://api.openai.com/auth") if isinstance(id_claims, dict) else None
    account_id = tokens.get("account_id")
    if not account_id and isinstance(auth_claims, dict):
        account_id = auth_claims.get("chatgpt_account_id")
    plan = auth_claims.get("chatgpt_plan_type") if isinstance(auth_claims, dict) else None
    account = id_claims.get("email") if isinstance(id_claims, dict) else None
    exp = to_float(jwt_claims(access).get("exp"))
    if exp and exp < time.time():
        return provider_result("openai", name, status="error", plan=plan, account=account, error=OPENAI_EXPIRED,
                               plan_name=openai_plan_name(plan))
    headers = openai_headers(access, account_id)
    data = http_get_json(OPENAI_USAGE_URL, headers, OPENAI_EXPIRED)
    if not isinstance(data, dict):
        raise ProviderError("Unexpected response from ChatGPT usage endpoint", transient=True)
    plan = data.get("plan_type") or plan
    account = next((email for email in (data.get("email"), account) if email and isinstance(email, str)), None)
    banked = parse_openai_resets(data, openai_resets_listing(data, headers, (str(account_id), account)))
    return provider_result("openai", name, plan=plan, plan_name=openai_plan_name(plan), banked_resets=banked,
                           account=account, windows=parse_openai_windows(data),
                           details=parse_openai_details(data, banked))


# --------------------------------------------------------------------------
# OpenCode (Go subscription)
# --------------------------------------------------------------------------

OPENCODE_REJECTED = "OpenCode key rejected — run `opencode auth login`."
OPENCODE_NO_PLAN = ("No OpenCode Go subscription on this key. "
                    "Zen is pay-as-you-go, so there are no limits to track.")

# Normalized response keys (lowercase, alphanumerics only) -> window slot.
OPENCODE_SLOT_NAMES = {
    "rolling": "five_hour", "rollingusage": "five_hour", "rolling5h": "five_hour",
    "fivehour": "five_hour", "5h": "five_hour",
    "weekly": "weekly", "weeklyusage": "weekly", "week": "weekly", "rolling7d": "weekly",
    "monthly": "monthly", "monthlyusage": "monthly", "month": "monthly",
}
OPENCODE_SLOTS = [  # slot, kind, label, default window seconds
    ("five_hour", "session", "5-hour", FIVE_HOURS),
    ("weekly", "weekly", "Weekly", ONE_WEEK),
    ("monthly", "monthly", "Monthly", ONE_MONTH),
]
_opencode_shape_logged = False


def opencode_data_dir():
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(os.path.expanduser(base), "opencode")


def opencode_saved_key(*names):
    """The first of `names` saved as an API key by `opencode auth login`. Reads the old shape
    ({"type": "api", "key": ...}) and the OpenCode 2.1 one, which moved credential fields under
    `metadata`."""
    auth = read_json_file(os.path.join(opencode_data_dir(), "auth.json"))
    if isinstance(auth, dict):
        for name in names:
            entry = auth.get(name)
            if not isinstance(entry, dict):
                continue
            meta = entry.get("metadata") if isinstance(entry.get("metadata"), dict) else {}
            kind = entry.get("type") or meta.get("type")
            key = entry.get("key") or meta.get("key") or meta.get("apiKey")
            if kind in (None, "api") and key:
                return str(key)
    return None


def opencode_api_key(env_var, *names):
    """$env_var, else the first of `names` saved as an API key by `opencode auth login`."""
    env = (os.environ.get(env_var) or "").strip()
    if env:
        return env
    return opencode_saved_key(*names)


def read_opencode_key():
    """$OPENCODE_API_KEY, else the Go (or Zen) API key saved by `opencode auth login`."""
    return opencode_api_key("OPENCODE_API_KEY", "opencode-go", "opencode")


# OpenCode providerID -> name in the local usage details.
OPENCODE_PROVIDER_NAMES = {"opencode": "Zen", "opencode-go": "Go", "openrouter": "OpenRouter"}
OPENCODE_STATS_TTL = 300
_opencode_stats = None  # (monotonic time, details)


def opencode_local_details():
    """Spend and tokens per provider over the last 7 and 30 days, from OpenCode's database.
    Opened read-only; a missing, locked or reshaped database just yields no details."""
    global _opencode_stats
    if _opencode_stats and time.monotonic() - _opencode_stats[0] < OPENCODE_STATS_TTL:
        return _opencode_stats[1]
    path = os.path.join(opencode_data_dir(), "opencode.db")
    details = []
    if os.path.exists(path):
        try:
            details = _opencode_usage_details(path)
        except (sqlite3.Error, ValueError, TypeError) as e:
            log("opencode: cannot read local usage from %s: %s" % (path, e))
            details = _opencode_stats[1] if _opencode_stats else []  # e.g. locked: keep the last read
    _opencode_stats = (time.monotonic(), details)
    return details


def _opencode_usage_details(path):
    now_ms = time.time() * 1000
    week_ms = now_ms - 7 * ONE_DAY * 1000
    conn = sqlite3.connect("file:%s?mode=ro" % urllib.parse.quote(path), uri=True, timeout=2)
    try:
        since = (int(now_ms - 30 * ONE_DAY * 1000),)
        rows = conn.execute(
            "SELECT time_created, json_extract(data, '$.providerID'), json_extract(data, '$.cost'),"
            " json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.output'),"
            " json_extract(data, '$.tokens.reasoning'), json_extract(data, '$.tokens.cache.read'),"
            " json_extract(data, '$.tokens.cache.write')"
            " FROM message WHERE time_created >= ? AND json_valid(data)"
            " AND json_extract(data, '$.role') = 'assistant'", since).fetchall()
        try:
            # OpenCode 2 writes session_message (assistant rows carry cost, tokens and
            # model.providerID). It also copied old v1 messages across with the same id: skip those.
            rows += conn.execute(
                "SELECT time_created, json_extract(data, '$.model.providerID'), json_extract(data, '$.cost'),"
                " json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.output'),"
                " json_extract(data, '$.tokens.reasoning'), json_extract(data, '$.tokens.cache.read'),"
                " json_extract(data, '$.tokens.cache.write')"
                " FROM session_message WHERE time_created >= ? AND type = 'assistant' AND json_valid(data)"
                " AND id NOT IN (SELECT id FROM message)", since).fetchall()
        except sqlite3.OperationalError as e:
            if "no such table" not in str(e):  # an older OpenCode has no session_message
                raise
    finally:
        conn.close()
    stats = {}  # providerID -> {"week": [cost, tokens], "month": [cost, tokens], "last": ms}
    for created, provider, cost, *tokens in rows:
        entry = stats.setdefault(provider or "unknown", {"week": [0.0, 0], "month": [0.0, 0], "last": 0})
        cost = to_float(cost) or 0.0
        count = int(sum(to_float(t) or 0 for t in tokens))
        periods = ("week", "month") if created >= week_ms else ("month",)
        for period in periods:
            entry[period][0] += cost
            entry[period][1] += count
        entry["last"] = max(entry["last"], created)
    details = []
    host = short_hostname()
    for provider, entry in sorted(stats.items(), key=lambda item: -item[1]["last"]):
        name = OPENCODE_PROVIDER_NAMES.get(provider) or humanize(provider).title()
        for period, span in (("week", "7 days"), ("month", "30 days")):
            cost, count = entry[period]
            details.append(("%s on %s · %s" % (name, host, span),
                            "%s · %s tokens" % (format_money(cost), compact_count(count))))
    if stats:
        last = max(entry["last"] for entry in stats.values())
        details.append(("Last used", relative_age(time.time() - last / 1000.0)))
    return details


def first_value(obj, *keys):
    for key in keys:
        if obj.get(key) is not None:
            return obj[key]
    return None


def month_before_seconds(resets):
    """Length of the calendar month ending at `resets` (monthly plans renew on a day of the month)."""
    try:
        end = datetime.strptime(resets, "%Y-%m-%dT%H:%M:%SZ")
    except (TypeError, ValueError):
        return None
    year, month = (end.year, end.month - 1) if end.month > 1 else (end.year - 1, 12)
    start = end.replace(year=year, month=month, day=min(end.day, calendar.monthrange(year, month)[1]))
    return int((end - start).total_seconds())


def opencode_window_from(slot, win):
    if not isinstance(win, dict):
        return None
    pct = to_float(first_value(win, "usagePercent", "usage_percent", "percent", "used_percent"))
    if pct is None:
        used = to_float(first_value(win, "usageDollars", "usage_dollars"))
        limit = to_float(first_value(win, "limitDollars", "limit_dollars"))
        if used is None or not limit:
            return None
        pct = used / limit * 100.0
    left = to_float(first_value(win, "resetInSec", "reset_in_sec", "reset_after_seconds"))
    resets = normalize_time(time.time() + left) if left is not None else None
    if resets is None:
        resets = normalize_time(first_value(win, "resetsAt", "resetAt", "resets_at", "reset_at"))
    _, kind, label, secs = next(s for s in OPENCODE_SLOTS if s[0] == slot)
    given = to_float(first_value(win, "windowSeconds", "window_seconds", "limit_window_seconds"))
    if given:
        secs = int(given)
    elif slot == "monthly":
        secs = month_before_seconds(resets) or secs
    return make_window(slot, kind, label, pct, resets, secs)


OPENCODE_MODEL_CONTAINERS = ("models", "byModel", "by_model", "perModel", "per_model", "modelUsage")
OPENCODE_MODEL_NAME_KEYS = ("model", "modelID", "model_id", "modelName", "name", "id")
OPENCODE_PLAN_NAMES = {"go": "go", "goplus": "go plus", "goteams": "go teams", "plus": "go plus",
                       "teams": "go teams", "team": "go teams"}


def parse_opencode_plan(data):
    """"go", "go plus" or "go teams" from the usage response; "go" when it names none of them."""
    if isinstance(data, dict):
        for container in (data, data.get("usage"), data.get("subscription")):
            if isinstance(container, dict):
                for key in ("plan", "planName", "plan_name", "tier"):
                    value = container.get(key)
                    if isinstance(value, dict):
                        value = first_value(value, "name", "id", "type")
                    plan = OPENCODE_PLAN_NAMES.get(re.sub(r"[^a-z0-9]", "", str(value or "").lower()))
                    if plan:
                        return plan
    return "go"


def opencode_slot(name):
    return OPENCODE_SLOT_NAMES.get(re.sub(r"[^a-z0-9]", "", str(name).lower()))


def opencode_model_windows(models):
    """Per-model windows as {model name: {slot: window}}. `models` is a dict keyed by model name or
    a list of entries naming their model; each model holds its windows keyed by name
    ({"rolling": ..., "weekly": ...}) or as a list tagged with window/name/type."""
    if isinstance(models, dict):
        entries = [(name, entry) for name, entry in models.items()]
    elif isinstance(models, list):
        entries = [(first_value(entry, *OPENCODE_MODEL_NAME_KEYS), entry)
                   for entry in models if isinstance(entry, dict)]
    else:
        return {}
    out = {}
    for model, entry in entries:
        if not model or not isinstance(entry, (dict, list)):
            continue
        wins = {}
        if isinstance(entry, dict):
            holder = entry
            for key in ("usage", "limits", "windows"):
                if isinstance(entry.get(key), (dict, list)):
                    holder = entry[key]
                    break
            pairs = list(holder.items()) if isinstance(holder, dict) else \
                [(first_value(w, "window", "type", "name", "id") or "", w) for w in holder if isinstance(w, dict)]
        else:
            pairs = [(first_value(w, "window", "type", "name", "id") or "", w) for w in entry if isinstance(w, dict)]
        for key, win in pairs:
            slot = opencode_slot(key)
            if slot and slot not in wins:
                w = opencode_window_from(slot, win)
                if w:
                    wins[slot] = w
        if wins:
            out[str(model)] = wins
    return out


def parse_opencode_windows(data):
    """Tolerant: the Go usage response isn't documented. The old single-allowance shape is
    {"usage": {"rolling": {"percent", "resetsAt"}, "weekly": ..., "monthly": ...}};
    also accepts window objects keyed by other names (rolling5h, weeklyUsage...)
    at the top level or under usage/limits/windows/data, or a list of them
    tagged with window/name/type. Go limits are now per model (5-hour 20% of the model's monthly
    dollar limit, weekly 50%): windows nested per model (under models/byModel..., or a list of
    entries naming their model) become `model` windows `<slot>_<model>`, and the worst of each slot
    is the headline window (`five_hour`, `weekly`, `monthly`) unless the response gives its own."""
    found = {}

    def add(name, win):
        slot = opencode_slot(name)
        if slot and slot not in found:
            w = opencode_window_from(slot, win)
            if w:
                found[slot] = w

    containers = [data]
    if isinstance(data, dict):
        containers += [data.get(key) for key in ("usage", "limits", "windows", "data")]
    models = {}
    for container in containers:
        if isinstance(container, dict):
            for key, win in container.items():
                add(key, win)
            for key in OPENCODE_MODEL_CONTAINERS:
                for model, wins in opencode_model_windows(container.get(key)).items():
                    models.setdefault(model, wins)
        elif isinstance(container, list):
            for win in container:
                if isinstance(win, dict):
                    add(first_value(win, "window", "name", "type", "id") or "", win)
    headline = []
    per_model = []
    for slot, kind, label, _ in OPENCODE_SLOTS:
        if slot not in found and models:
            worst = max((w[slot] for w in models.values() if slot in w), key=lambda w: w["percent"], default=None)
            if worst:
                found[slot] = make_window(slot, kind, label, worst["percent"], worst["resetsAt"],
                                          worst["windowSeconds"])
        if slot in found:
            headline.append(found[slot])
        for model in sorted(models):
            w = models[model].get(slot)
            if w:
                per_model.append(make_window("%s_%s" % (slot, slug(model)), "model", "%s %s" % (model, label),
                                             w["percent"], w["resetsAt"], w["windowSeconds"]))
    return headline + per_model


def fetch_opencode(key=None):
    global _opencode_shape_logged
    name = "OpenCode Go"
    # Shown whatever the Go subscription says. The database doesn't say which key paid, so a further key has none.
    details = [] if key else opencode_local_details()
    key = key or read_opencode_key()
    if not key:
        return provider_result("opencode", name, status="not_signed_in", fetched=False, details=details,
                               error="OpenCode is not signed in on this machine — run `opencode auth login`.")
    headers = {
        "Authorization": "Bearer " + key,
        "Accept": "application/json",
        "User-Agent": "meterkat/" + VERSION,
    }
    try:
        data = http_get_json(OPENCODE_USAGE_URL, headers, OPENCODE_REJECTED)
    except ProviderError as e:
        # A Zen-only key: signed in, but pay-as-you-go has no limits.
        if e.http_code == 403 and "EntitlementError" in (e.body or ""):
            return provider_result("opencode", name, status="no_plan", plan="zen", error=OPENCODE_NO_PLAN,
                                   details=details)
        raise
    windows = parse_opencode_windows(data)
    if not windows:
        if not _opencode_shape_logged:
            _opencode_shape_logged = True
            keys = sorted(str(k) for k in data) if isinstance(data, dict) else type(data).__name__
            log("opencode: unrecognised usage response, top-level keys: %s" % (keys,))
        return provider_result("opencode", name, status="error", plan="go", details=details,
                               error="Unrecognised OpenCode usage response")
    return provider_result("opencode", name, plan=parse_opencode_plan(data), windows=windows, details=details)


# --------------------------------------------------------------------------
# OpenRouter
# --------------------------------------------------------------------------

OPENROUTER_REJECTED = ("OpenRouter key rejected — check $OPENROUTER_API_KEY, the key saved with "
                       "`meterkat config set-key openrouter`, or the one saved by `opencode auth login`.")
OPENROUTER_NO_LIMITS = "This OpenRouter key has no limits to track; spend is in the details."
# limit_reset -> the key's usage field for that period.
OPENROUTER_PERIOD_USAGE = {"daily": "usage_daily", "weekly": "usage_weekly", "monthly": "usage_monthly"}


def read_openrouter_key():
    """$OPENROUTER_API_KEY, else the key saved by `meterkat config set-key openrouter`, else the
    OpenRouter API key saved by `opencode auth login`. Re-reads config.json, so a new key applies
    without a restart."""
    env = (os.environ.get("OPENROUTER_API_KEY") or "").strip()
    if env:
        return env
    cfg = read_json_file(CONFIG_PATH)
    saved = cfg.get(API_KEY_KEYS["openrouter"]) if isinstance(cfg, dict) else None
    if isinstance(saved, str) and saved.strip():
        return saved.strip()
    return opencode_api_key("OPENROUTER_API_KEY", "openrouter")


def utc_period_end(period, now=None):
    """(resetsAt, windowSeconds) of the current UTC day, week (from Monday) or month."""
    now = now or datetime.now(timezone.utc)
    day = now.replace(hour=0, minute=0, second=0, microsecond=0)
    if period == "daily":
        return iso_utc(day + timedelta(days=1)), ONE_DAY
    if period == "weekly":
        return iso_utc(day + timedelta(days=7 - day.weekday())), ONE_WEEK
    if period == "monthly":
        days = calendar.monthrange(day.year, day.month)[1]
        return iso_utc(day.replace(day=1) + timedelta(days=days)), days * ONE_DAY
    return None, None


def parse_openrouter(key_data, credits):
    """(windows, details) from GET /key's data and GET /credits' data (None if unavailable)."""
    windows, details = [], []
    free = key_data.get("free_model_daily_requests")
    free = free if isinstance(free, dict) else {}
    used, cap = to_float(free.get("used")), to_float(free.get("limit"))
    if used is not None and cap:
        resets, secs = utc_period_end("daily")
        windows.append(make_window("daily", "daily", "Free requests", used / cap * 100.0, resets, secs))
    limit = to_float(key_data.get("limit"))
    if limit is not None:
        period = key_data.get("limit_reset")
        remaining = to_float(key_data.get("limit_remaining"))
        if remaining is not None:
            spent = limit - remaining  # OpenRouter's own count, BYOK included when the key says so
        else:
            field = OPENROUTER_PERIOD_USAGE.get(period, "usage")
            spent = to_float(key_data.get(field)) or 0.0
            if key_data.get("include_byok_in_limit"):
                spent += to_float(key_data.get("byok_" + field)) or 0.0
        pct = spent / limit * 100.0 if limit > 0 else 100.0
        resets, secs = utc_period_end(period)
        windows.append(make_window("key_limit", "credit", "Key credit limit", pct, resets, secs))

    spend = [(key_data.get(field), span) for field, span in
             (("usage_daily", "today"), ("usage_weekly", "this week"), ("usage_monthly", "this month"))]
    spend = ["%s %s" % (format_money(to_float(v)), span) for v, span in spend if to_float(v) is not None]
    if spend:
        details.append(("Spend", " · ".join(spend)))
    if isinstance(credits, dict):
        total, usage = to_float(credits.get("total_credits")), to_float(credits.get("total_usage"))
        if total is not None and usage is not None:
            details.append(("Credits", "%s left of %s" % (format_money(total - usage), format_money(total))))
    if used is not None and cap:
        details.append(("Free requests", "%d of %d used today" % (used, cap)))
    return windows, details


def fetch_openrouter(key=None):
    name = "OpenRouter"
    key = key or read_openrouter_key()
    if not key:
        return provider_result("openrouter", name, status="not_signed_in", fetched=False,
                               error="No OpenRouter key on this machine — run `meterkat config set-key "
                                     "openrouter` or add OpenRouter with `opencode auth login`.")
    headers = {
        "Authorization": "Bearer " + key,
        "Accept": "application/json",
        "User-Agent": "meterkat/" + VERSION,
    }
    data = http_get_json(OPENROUTER_KEY_URL, headers, OPENROUTER_REJECTED)
    key_data = data.get("data") if isinstance(data, dict) else None
    if not isinstance(key_data, dict):
        raise ProviderError("Unexpected response from OpenRouter key endpoint", transient=True)
    try:
        credits = http_get_json(OPENROUTER_CREDITS_URL, headers, OPENROUTER_REJECTED).get("data")
    except (ProviderError, AttributeError):
        credits = None  # optional: some keys can't read the account's credits
    windows, details = parse_openrouter(key_data, credits)
    plan = "free" if key_data.get("is_free_tier") else "paid"
    if not windows:
        return provider_result("openrouter", name, status="no_plan", plan=plan, error=OPENROUTER_NO_LIMITS,
                               details=details)
    return provider_result("openrouter", name, plan=plan, windows=windows, details=details)


# --------------------------------------------------------------------------
# Shared by the providers below
# --------------------------------------------------------------------------

_shapes_logged = set()


def log_shape_once(pid, what, data, once_key=None):
    """Log an unrecognised response's top-level keys (never the values), once per provider,
    or once per `once_key` for a provider with separate things to report."""
    key = once_key or pid
    if key in _shapes_logged:
        return
    _shapes_logged.add(key)
    keys = sorted(str(k) for k in data) if isinstance(data, dict) else type(data).__name__
    log("%s: unrecognised %s, top-level keys: %s" % (pid, what, keys))


def saved_api_key(pid):
    """The key saved with `meterkat config set-key <pid>`. Re-reads config.json on every call."""
    cfg = read_json_file(CONFIG_PATH)
    saved = cfg.get(API_KEY_KEYS[pid]) if isinstance(cfg, dict) else None
    return saved.strip() if isinstance(saved, str) and saved.strip() else None


def xdg_config_home():
    return os.path.expanduser(os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"))


def add_month(iso):
    """(the same time one calendar month later, seconds between them) for a normalized ISO time."""
    try:
        start = datetime.strptime(iso, "%Y-%m-%dT%H:%M:%SZ")
    except (TypeError, ValueError):
        return None, None
    year, month = (start.year, start.month + 1) if start.month < 12 else (start.year + 1, 1)
    end = start.replace(year=year, month=month, day=min(start.day, calendar.monthrange(year, month)[1]))
    return end.strftime("%Y-%m-%dT%H:%M:%SZ"), int((end - start).total_seconds())


# --------------------------------------------------------------------------
# GitHub Copilot (verified against the live endpoint)
# --------------------------------------------------------------------------

COPILOT_REJECTED = "GitHub token rejected — run `gh auth login`."
COPILOT_NO_PLAN = "No Copilot subscription on this GitHub account."
# launchd's PATH is /usr/bin:/bin:/usr/sbin:/sbin, so look where Homebrew puts gh too.
GH_FALLBACK_PATHS = ("/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh")
# quota_snapshots key -> window id, kind, label.
COPILOT_QUOTAS = [
    ("premium_interactions", "monthly", "monthly", "Premium requests"),
    ("chat", "monthly_chat", "model", "Chat"),
    ("completions", "monthly_completions", "model", "Completions"),
]


def gh_binary():
    found = shutil.which("gh")
    if found:
        return found
    return next((p for p in GH_FALLBACK_PATHS if os.access(p, os.X_OK)), None)


def read_github_token():
    """$GH_TOKEN / $GITHUB_TOKEN, the token saved with `meterkat config set-key copilot`,
    `gh auth token`, or the OAuth token of a Copilot editor plugin. Only reads."""
    for var in ("GH_TOKEN", "GITHUB_TOKEN"):
        env = (os.environ.get(var) or "").strip()
        if env:
            return env
    source, gh_failed = github_token_lookup()
    if not source and gh_failed:
        raise ProviderError("Could not read the GitHub CLI token", transient=True,
                            fallback_status="not_signed_in", fallback_message=COPILOT_NOT_SIGNED_IN)
    return source[1] if source else None


def gh_hosts_path():
    env = os.environ.get("GH_CONFIG_DIR")
    if env:
        directory = os.path.expanduser(env)
    elif IS_WINDOWS and not os.environ.get("XDG_CONFIG_HOME") and os.environ.get("APPDATA"):
        directory = os.path.join(os.environ["APPDATA"], "GitHub CLI")
    else:
        directory = os.path.join(xdg_config_home(), "gh")
    return os.path.join(directory, "hosts.yml")


def gh_login_hint():
    """True when gh's own config (hosts.yml) records a github.com login."""
    try:
        with open(gh_hosts_path(), "r", encoding="utf-8") as f:
            return re.search(r"(?m)^github\.com:", f.read()) is not None
    except OSError:
        return False


def github_token_source():
    """(where, token) for the first GitHub token the service can read, or None. Skips the env vars,
    which the service doesn't see."""
    return github_token_lookup(retry=False)[0]


def github_token_lookup(retry=True):
    """(source, gh_failed): github_token_source's answer, and whether `gh auth token` failed even
    though gh's config shows a login (a read that probably works again shortly)."""
    saved = saved_api_key("copilot")
    if saved:
        return ("saved key", saved), False
    gh_failed = False
    gh = gh_binary()
    if gh:
        args = [gh, "auth", "token", "--hostname", "github.com"]
        if retry and gh_login_hint():
            out, failure = read_secret_with_retry(
                args, "gh auth token", timeout=5, deadline=time.monotonic() + KEYCHAIN_TOTAL_SECONDS)
        else:
            out, failure = read_secret_cmd(args, timeout=5)
        if failure is None:
            return ("GitHub CLI (gh)", out.strip()), False
        gh_failed = gh_login_hint()
    token = copilot_plugin_token()
    return ("Copilot editor plugin", token) if token else None, gh_failed


def copilot_plugin_token():
    directory = os.path.join(xdg_config_home(), "github-copilot")
    for fname in ("apps.json", "hosts.json"):
        data = read_json_file(os.path.join(directory, fname))
        if not isinstance(data, dict):
            continue
        # Keys are "github.com" (hosts.json) or "github.com:<app id>" (apps.json); prefer github.com.
        for _, entry in sorted(data.items(), key=lambda kv: not str(kv[0]).startswith("github.com")):
            if isinstance(entry, dict) and entry.get("oauth_token"):
                return str(entry["oauth_token"])
    return None


def copilot_plan(data):
    sku = str(data.get("access_type_sku") or "").lower()
    if "educational" in sku:
        return "education"
    if sku.startswith("free_limited"):
        return "free"
    plan = data.get("copilot_plan")
    # The Max plan (June 2026) isn't seen live; match its name as a whole word in either field.
    if "max" in re.split(r"[^a-z0-9]+", (str(plan or "") + "_" + sku).lower()):
        return "max"
    return plan or (humanize(sku) if sku else None)


COPILOT_CREDIT_USD = 0.01  # 1 GitHub AI Credit = $0.01
COPILOT_METERED = ("Copilot has no included allowance on this account; usage is metered against an "
                   "enterprise budget, so there is nothing to track here.")


def copilot_metered_seat(data):
    """True when the account is on AI Credits with no included allowance (Enterprise $0 seat or Standalone).
    UNPROVEN live: inferred from a token-billed premium_interactions snapshot with entitlement 0 that isn't unlimited."""
    snaps = data.get("quota_snapshots")
    quota = snaps.get("premium_interactions") if isinstance(snaps, dict) else None
    if not isinstance(quota, dict) or quota.get("unlimited") is True:
        return False
    token = data.get("token_based_billing") is True or quota.get("token_based_billing") is True
    total = to_float(quota.get("entitlement"))
    return token and total is not None and total <= 0


def copilot_credits(value):
    return "%d" % value if value == int(value) else "%.1f" % value


def parse_copilot(data):
    """(windows, details) from GET /copilot_internal/user. Unlimited quotas get no window."""
    windows, details = [], []
    resets = normalize_time(first_value(data, "quota_reset_date_utc", "quota_reset_date", "limited_user_reset_date"))
    secs = month_before_seconds(resets)
    snaps = data.get("quota_snapshots")
    if isinstance(snaps, dict):
        for key, wid, kind, label in COPILOT_QUOTAS:
            quota = snaps.get(key)
            if not isinstance(quota, dict) or quota.get("unlimited") is True:
                continue
            total = to_float(quota.get("entitlement"))
            left = to_float(first_value(quota, "remaining", "quota_remaining"))
            pct_left = to_float(quota.get("percent_remaining"))
            if pct_left is not None:
                pct = 100.0 - pct_left
            elif total and left is not None:
                pct = (total - left) / total * 100.0
            else:
                continue
            credits = quota.get("token_based_billing") is True or (
                key == "premium_interactions" and data.get("token_based_billing") is True)
            if credits and key == "premium_interactions":
                label = "AI Credits"
            windows.append(make_window(wid, kind, label, max(0.0, pct), resets, secs))
            if credits and total:
                used = to_float(quota.get("credits_used"))
                if used is None and left is not None:
                    used = total - left
                if used is not None:
                    used = max(0.0, used)
                    details.append((label, "%s of %s used (%s of %s)" % (
                        copilot_credits(used), copilot_credits(total),
                        format_money(used * COPILOT_CREDIT_USD), format_money(total * COPILOT_CREDIT_USD))))
            elif total and left is not None:
                details.append((label, "%d of %d used" % (max(0.0, total - left), total)))
            overage = to_float(quota.get("overage_count"))
            if overage and overage > 0:
                details.append(("%s overage" % label, "%d" % overage))
    else:
        # Older free-plan shape: monthly_quotas (allowance) and limited_user_quotas (remaining).
        allowance = data.get("monthly_quotas") if isinstance(data.get("monthly_quotas"), dict) else {}
        remaining = data.get("limited_user_quotas") if isinstance(data.get("limited_user_quotas"), dict) else {}
        for key, wid, kind, label in COPILOT_QUOTAS[1:]:
            total, left = to_float(allowance.get(key)), to_float(remaining.get(key))
            if total and left is not None:
                windows.append(make_window(wid, kind, label, max(0.0, (total - left) / total * 100.0),
                                           resets, secs))
                details.append((label, "%d of %d used" % (max(0.0, total - left), total)))
    return windows, details


COPILOT_NOT_SIGNED_IN = "No GitHub sign-in on this machine — run `gh auth login`."


def fetch_copilot(key=None):
    name = "GitHub Copilot"
    token = key or read_github_token()
    if not token:
        return provider_result("copilot", name, status="not_signed_in", fetched=False,
                               error=COPILOT_NOT_SIGNED_IN)
    headers = {
        "Authorization": "token " + token,
        "Accept": "application/json",
        "Editor-Version": "vscode/1.99.0",
        "X-Github-Api-Version": "2025-04-01",
        "User-Agent": "meterkat/" + VERSION,
    }
    try:
        data = http_get_json(COPILOT_USER_URL, headers, COPILOT_REJECTED)
    except ProviderError as e:
        if e.http_code == 404:
            return provider_result("copilot", name, status="no_plan", error=COPILOT_NO_PLAN)
        raise
    if not isinstance(data, dict):
        raise ProviderError("Unexpected response from GitHub Copilot endpoint", transient=True)
    if copilot_metered_seat(data):
        return provider_result("copilot", name, plan=copilot_plan(data), account=data.get("login") or None,
                               status="no_plan", error=COPILOT_METERED)
    windows, details = parse_copilot(data)
    return provider_result("copilot", name, plan=copilot_plan(data), account=data.get("login") or None,
                           windows=windows, details=details)


# --------------------------------------------------------------------------
# Gemini CLI
# UNVERIFIED: implemented from the Gemini CLI's public source and community
# reverse-engineering; not yet tested against a live account. Parsing is
# tolerant and an unknown shape reports an error with the keys logged.
# --------------------------------------------------------------------------

GEMINI_EXPIRED = "Gemini token expired — run `gemini` once to refresh it."
GEMINI_UNRECOGNISED = "Unrecognised Gemini quota response"
# Since 2026-06-18 Google One AI plans and the free tier use Antigravity CLI instead of Gemini CLI.
GEMINI_NOT_SIGNED_IN = ("Gemini CLI is not signed in on this machine — sign in with `gemini`. "
                        "On a Google One AI plan or the free tier, use Antigravity CLI (`agy`) instead.")
GEMINI_METADATA = {"ideType": "IDE_UNSPECIFIED", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"}


def gemini_dir():
    home = os.environ.get("GEMINI_CLI_HOME") if IS_WINDOWS else None
    return os.path.join(os.path.expanduser(home or "~"), ".gemini")


def gemini_account(creds, home=None):
    email = jwt_claims(creds.get("id_token") or "").get("email")
    if email:
        return str(email)
    accounts = read_json_file(os.path.join(home or gemini_dir(), "google_accounts.json"))
    if isinstance(accounts, dict) and isinstance(accounts.get("active"), str):
        return accounts["active"] or None
    return None


def gemini_project(load):
    project = load.get("cloudaicompanionProject")
    if isinstance(project, dict):
        project = project.get("id") or project.get("name")
    if isinstance(project, str) and project.strip():
        return project.strip()
    for var in ("GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_PROJECT_ID"):
        if (os.environ.get(var) or "").strip():
            return os.environ[var].strip()
    return None


def gemini_tier(load):
    for key in ("currentTier", "paidTier"):
        tier = load.get(key)
        if isinstance(tier, dict) and (tier.get("name") or tier.get("id")):
            return str(tier.get("name") or tier.get("id"))
        if isinstance(tier, str) and tier:
            return tier
    return None


def parse_gemini_windows(data):
    """retrieveUserQuota {"buckets": [{"remainingFraction", "resetTime", "modelId", "tokenType"}]}
    -> the most-constrained bucket as `daily`, plus one `daily_<model>` window per model.
    Returns [] when no bucket is readable."""
    buckets = data.get("buckets") if isinstance(data, dict) else None
    if not isinstance(buckets, list):
        return []
    parsed = []
    for bucket in buckets:
        if not isinstance(bucket, dict):
            continue
        left = to_float(bucket.get("remainingFraction"))
        if left is None:
            continue
        pct = max(0.0, min(100.0, (1.0 - left) * 100.0))
        parsed.append((pct, normalize_time(bucket.get("resetTime")), bucket.get("modelId")))
    if not parsed:
        return []
    worst = max(parsed, key=lambda p: p[0])
    windows = [make_window("daily", "daily", "Daily requests", worst[0], worst[1], ONE_DAY)]
    seen = {"daily"}
    for pct, resets, model in parsed:
        if not model:
            continue
        wid = "daily_" + slug(model)
        if wid in seen:
            continue
        seen.add(wid)
        windows.append(make_window(wid, "model", str(model), pct, resets, ONE_DAY))
    return windows


def fetch_gemini(home=None):
    name = "Gemini CLI"
    path = os.path.join(home or gemini_dir(), "oauth_creds.json")
    creds = read_json_file(path) if os.path.exists(path) else None
    if not isinstance(creds, dict) or not text_or_none(creds.get("access_token")):
        return provider_result("gemini", name, status="not_signed_in", fetched=False,
                               error=GEMINI_NOT_SIGNED_IN)
    account = gemini_account(creds, home)
    expiry = to_float(creds.get("expiry_date"))  # epoch milliseconds
    if expiry and expiry / 1000.0 < time.time():
        return provider_result("gemini", name, status="error", account=account, error=GEMINI_EXPIRED)
    headers = {
        "Authorization": "Bearer " + creds["access_token"],
        "Accept": "application/json",
        "User-Agent": "GeminiCLI/meterkat-" + VERSION,
    }
    load = http_get_json(GEMINI_LOAD_URL, headers, GEMINI_EXPIRED, json_body={"metadata": GEMINI_METADATA})
    if not isinstance(load, dict):
        log_shape_once("gemini", "loadCodeAssist response", load)
        return provider_result("gemini", name, status="error", account=account, error=GEMINI_UNRECOGNISED)
    plan = gemini_tier(load)
    project = gemini_project(load)
    if not project:
        log_shape_once("gemini", "loadCodeAssist response (no project)", load)
        return provider_result("gemini", name, status="error", plan=plan, account=account,
                               error="Gemini Code Assist has no project for this account — run `gemini` once.")
    data = http_get_json(GEMINI_QUOTA_URL, headers, GEMINI_EXPIRED, json_body={"project": project})
    windows = parse_gemini_windows(data)
    if not windows:
        log_shape_once("gemini", "quota response", data)
        return provider_result("gemini", name, status="error", plan=plan, account=account,
                               error=GEMINI_UNRECOGNISED)
    return provider_result("gemini", name, plan=plan, account=account, windows=windows)


# --------------------------------------------------------------------------
# Antigravity CLI
# UNTESTED: nobody has run this against a real Antigravity account. The report
# shape comes from the CLI's changelog (google-antigravity/antigravity-cli) and
# CodexBar's parser tests, not from a live response. Antigravity keeps its
# sign-in in the OS keyring and a Google forum reply says third-party apps may
# not reuse that token, so the companion never reads it: it runs the CLI's own
# `agy usage --output-format json` (1.5.22+), which the changelog says prints
# the /usage quota without starting a conversation. Older CLIs are refused
# rather than risk a command they'd treat as a prompt.
# --------------------------------------------------------------------------

ANTIGRAVITY_NAME = "Antigravity"
ANTIGRAVITY_TIMEOUT = 15
ANTIGRAVITY_VERSION_TIMEOUT = 5
ANTIGRAVITY_MIN_INTERVAL = 300  # serve the last good reading this long before running agy again
ANTIGRAVITY_BACKOFF = 600       # after a failure or timeout, wait this long before running agy again
ANTIGRAVITY_MAX_OUTPUT = 1 << 20
ANTIGRAVITY_MAX_STDERR = 8 << 20  # while agy runs, stderr may log this much before it is stopped
# A "not signed in" result is cached this long: shorter than a failure, so signing in shows up sooner, but
# never shorter than a good reading, so a signed-out machine doesn't run agy more often than a signed-in one.
ANTIGRAVITY_SIGNED_OUT_BACKOFF = ANTIGRAVITY_MIN_INTERVAL
ANTIGRAVITY_POLL_SLICE = 0.1  # seconds between output-size checks while agy runs
ANTIGRAVITY_OVERFLOW = "Antigravity CLI printed more than 1 MiB of output, so it was stopped."
ANTIGRAVITY_TIMED_OUT = "Antigravity CLI timed out after %ds; it will be retried later."
ANTIGRAVITY_MIN_VERSION = (1, 5, 22)  # first release with `agy usage`
ANTIGRAVITY_NOT_SIGNED_IN = "Antigravity CLI is not signed in on this machine — install it and sign in with `agy`."
ANTIGRAVITY_UNRECOGNISED = "Unrecognised Antigravity usage report"
ANTIGRAVITY_TOO_OLD = "Antigravity CLI is too old to report usage; update it to 1.5.22 or later."
ANTIGRAVITY_NO_VERSION = "Couldn't read Antigravity CLI's version, so its usage wasn't checked."
ANTIGRAVITY_CANT_START = "Antigravity CLI couldn't start; are `agy` and its runtime on the service's PATH?"
ANTIGRAVITY_FAILED = "Antigravity CLI couldn't report usage (exit %s)."
ANTIGRAVITY_API_KEY = ("Antigravity CLI is using a Gemini API key, which has no plan quota; "
                       "sign in with Google in `agy` to track it.")
ANTIGRAVITY_INELIGIBLE = "This Google account isn't eligible for Antigravity."
# Output fragments that mean the CLI has no usable sign-in (after CodexBar's agy failure mapping),
# including a sign-in prompt it printed before timing out.
ANTIGRAVITY_SIGNED_OUT_HINTS = ("not logged in", "not signed in", "unauthenticated", "authentication required",
                                "login required", "please log in", "please sign in", "sign in with google",
                                "accounts.google.com")
ANTIGRAVITY_INELIGIBLE_HINTS = ("not eligible", "eligibility check failed", "unsupported country",
                                "unsupported region", "does not support google tos")
ANTIGRAVITY_SLOTS = {
    "five_hour": ("session", "5-hour", FIVE_HOURS),
    "weekly": ("weekly", "Weekly", ONE_WEEK),
}
# Variables the child gets from the service's environment; nothing else (no API keys) is passed on.
ANTIGRAVITY_ENV_KEEP = ("HOME", "PATH", "USER", "LANG", "DBUS_SESSION_BUS_ADDRESS", "TMPDIR")
ANTIGRAVITY_ENV_PREFIXES = ("LC_", "XDG_")
ANTIGRAVITY_ENV_FLAGS = {
    "AGY_CLI_DISABLE_AUTO_UPDATE": "true",  # lowercase `true` is what agy checks (per CodexBar)
    "NO_BROWSER": "true",
    "CI": "1",
    "NO_COLOR": "1",
}
# "5h", "5-hour", "five_hour"; not the "5" of a model version such as "gemini-2.5-hydrogen".
ANTIGRAVITY_FIVE_HOUR_RE = re.compile(r"(?<![\d.])5[\s_-]*h(?:ou)?r?s?\b|five[\s_-]*h(?:ou)?rs?\b")
ANTIGRAVITY_WEEKLY_RE = re.compile(r"week|(?<!\d)7[\s_-]*d(?:ays?)?\b|seven[\s_-]*days?")
# A whole dotted version, also after "v" or "_" (v1.6.0, agy_1.5.24), never part of a longer number such
# as 20.1.2.3.
ANTIGRAVITY_VERSION_RE = re.compile(r"(?<![\d.])(\d+)\.(\d+)\.(\d+)(?!\.?\d)")

_antigravity_lock = threading.Lock()
_antigravity_cache = {}  # "ok"/"failed" -> (monotonic time, result); "version" -> ((path, mtime), version)


def antigravity_dir():
    return os.path.join(gemini_dir(), "antigravity-cli")


def antigravity_binary():
    found = shutil.which("agy")
    if found:
        return found
    # A launchd or systemd service has a short PATH. Google's install.sh writes ~/.local/bin/agy;
    # the Homebrew cask (antigravity-cli) links it into the Homebrew prefix.
    for path in ("~/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"):
        path = os.path.expanduser(path)
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    return None


def antigravity_slot(bucket):
    """`five_hour`, `weekly` or None, from the bucket's `window` ("5h", "weekly"), else its id or name."""
    for text in (bucket.get("window"), bucket.get("id") or bucket.get("bucketId") or bucket.get("bucket_id"),
                 bucket.get("name") or bucket.get("displayName") or bucket.get("display_name")):
        text = str(text or "").lower()
        if ANTIGRAVITY_FIVE_HOUR_RE.search(text) or text == "session":
            return "five_hour"
        if ANTIGRAVITY_WEEKLY_RE.search(text):
            return "weekly"
    return None


def _antigravity_fraction(value, bucket):
    """A remaining fraction from 0..1, or a percentage (above 1, up to 100) as a fraction.
    Anything else is logged once and skipped."""
    left = to_float(value)
    if left is None or not math.isfinite(left):
        return None
    if 0.0 <= left <= 1.0:
        return left
    if 1.0 < left <= 100.0:
        return left / 100.0
    log_shape_once("antigravity", "remaining value (out of range)", bucket, once_key="antigravity-range")
    return None


def antigravity_remaining(bucket):
    for key in ("remaining_fraction", "remainingFraction"):
        if bucket.get(key) is not None:
            return _antigravity_fraction(bucket.get(key), bucket)
    remaining = bucket.get("remaining")
    if isinstance(remaining, dict):
        for key in ("remaining_fraction", "remainingFraction"):
            if remaining.get(key) is not None:
                return _antigravity_fraction(remaining.get(key), bucket)
        # Proto oneof as JSON: {"case": "remainingFraction", "value": 0.5}
        if remaining.get("case") in ("remainingFraction", "remaining_fraction"):
            return _antigravity_fraction(remaining.get("value"), bucket)
    return None


def antigravity_payload(report):
    """The {"groups": [...]} payload from `agy usage --output-format json`
    ({"status": "SUCCESS", "command": {"name": "usage", "data": {...}}}), or None.
    Also takes a bare payload or one under `response`/`summary`."""
    if not isinstance(report, dict):
        return None
    command = report.get("command")
    if isinstance(command, dict) and isinstance(command.get("data"), dict):
        if str(report.get("status") or "SUCCESS").upper() != "SUCCESS" or command.get("name") not in (None, "usage"):
            return None
        return command["data"]
    for key in ("response", "summary"):
        if isinstance(report.get(key), dict) and isinstance(report[key].get("groups"), list):
            return report[key]
    return report if isinstance(report.get("groups"), list) else None


def parse_antigravity_windows(report):
    """Model groups' 5-hour and weekly buckets -> the most-used of each as `five_hour` (session) and
    `weekly` (weekly), plus `five_hour_<group>` / `weekly_<group>` (model) windows when there's more
    than one group. Disabled buckets and ones without a remaining value are left out.
    Returns [] when no bucket is readable."""
    payload = antigravity_payload(report)
    groups = payload.get("groups") if isinstance(payload, dict) else None
    if not isinstance(groups, list):
        return []
    parsed = []  # (slot, group, percent, resetsAt)
    for group in groups:
        if not isinstance(group, dict) or not isinstance(group.get("buckets"), list):
            continue
        group_name = str(group.get("name") or group.get("displayName") or group.get("display_name") or "Quota")
        for bucket in group["buckets"]:
            if not isinstance(bucket, dict) or bucket.get("disabled") is True:
                continue
            slot = antigravity_slot(bucket)
            left = antigravity_remaining(bucket)
            if slot is None or left is None:
                continue
            pct = max(0.0, min(100.0, (1.0 - left) * 100.0))
            resets = normalize_time(bucket.get("reset_time") or bucket.get("resetTime"))
            parsed.append((slot, group_name, pct, resets))
    windows = []
    for slot, (kind, label, secs) in ANTIGRAVITY_SLOTS.items():
        rows = [p for p in parsed if p[0] == slot]
        if rows:
            worst = max(rows, key=lambda p: p[2])
            windows.append(make_window(slot, kind, label, worst[2], worst[3], secs))
    if len({p[1] for p in parsed}) > 1:
        seen = {w["id"] for w in windows}
        for slot, group_name, pct, resets in parsed:
            wid = "%s_%s" % (slot, slug(group_name))
            if wid in seen:
                continue
            seen.add(wid)
            _, label, secs = ANTIGRAVITY_SLOTS[slot]
            windows.append(make_window(wid, "model", "%s %s" % (group_name, label.lower()), pct, resets, secs))
    return windows


def antigravity_env(binary):
    """A minimal environment for agy: the variables it needs to find its home, keyring and locale,
    agy's own folder first on PATH, and the non-interactive flags."""
    env = {k: v for k, v in os.environ.items()
           if k in ANTIGRAVITY_ENV_KEEP or k.startswith(ANTIGRAVITY_ENV_PREFIXES)}
    path = env.get("PATH") or "/usr/bin:/bin:/usr/sbin:/sbin"
    env["PATH"] = os.pathsep.join([os.path.dirname(os.path.realpath(binary)), path])
    if os.name == "nt" and os.environ.get("SystemRoot"):
        env["SystemRoot"] = os.environ["SystemRoot"]
    env.update(ANTIGRAVITY_ENV_FLAGS)
    return env


def _kill_group(pid):
    try:
        os.killpg(pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError, OSError):
        pass


def _read_capped(f):
    f.seek(0)
    return f.read(ANTIGRAVITY_MAX_OUTPUT).decode("utf-8", "replace")


def run_antigravity(binary, args, timeout=ANTIGRAVITY_TIMEOUT):
    """Run `agy <args>` in its own process group, in an empty directory, with a minimal environment.
    Output goes to temp files, read up to 1 MiB each. While it runs, the sizes are checked every
    ANTIGRAVITY_POLL_SLICE and agy is stopped soon after stdout passes 1 MiB or stderr 8 MiB (there's
    no hard limit: a fast writer can get somewhat past it first). The whole group is killed afterwards, so nothing agy
    started outlives the call. Returns (exit code, or None on timeout; stdout; stderr)."""
    with tempfile.TemporaryDirectory(prefix="meterkat-agy-") as cwd, \
            tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        with contextlib.ExitStack() as stack:
            try:
                if IS_WINDOWS:
                    proc = stack.enter_context(job_process([binary] + args, cwd=cwd, env=antigravity_env(binary),
                                                           stdout=out, stderr=err))
                else:
                    proc = subprocess.Popen([binary] + args, cwd=cwd, env=antigravity_env(binary),
                                            stdin=subprocess.DEVNULL, stdout=out, stderr=err, start_new_session=True)
                    stack.callback(_kill_group, proc.pid)
            except OSError:
                return 127, "", ""
            code = None
            waited = 0.0
            overflow = False
            while True:
                # Wait in short slices so a runaway CLI is stopped once it passes the output cap.
                step = min(ANTIGRAVITY_POLL_SLICE, max(timeout - waited, 0.0))
                try:
                    code = proc.wait(timeout=step)
                    break
                except subprocess.TimeoutExpired:
                    waited += step
                try:
                    # Verbose logging on stderr gets a larger cap, so it doesn't stop a good run.
                    if os.fstat(out.fileno()).st_size > ANTIGRAVITY_MAX_OUTPUT \
                            or os.fstat(err.fileno()).st_size > ANTIGRAVITY_MAX_STDERR:
                        overflow = True
                        break
                except OSError:
                    pass
                if waited >= timeout:
                    break
        if code is None:
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
        if not overflow and code is not None:
            # After a normal exit only stdout matters: verbose stderr is fine when stdout has the report.
            overflow = os.fstat(out.fileno()).st_size > ANTIGRAVITY_MAX_OUTPUT
        if overflow:
            raise ProviderError(ANTIGRAVITY_OVERFLOW, transient=True, rate_limited=True,
                                retry_after=ANTIGRAVITY_BACKOFF, fallback_message=ANTIGRAVITY_OVERFLOW)
        return code, _read_capped(out), _read_capped(err)


def antigravity_json(stdout):
    """The JSON report in `agy`'s stdout: the whole output, else its last line that parses as an object."""
    text = stdout.strip()
    try:
        return json.loads(text)
    except ValueError:
        pass
    for line in reversed(text.splitlines()):
        line = line.strip()
        if line.startswith("{"):
            try:
                return json.loads(line)
            except ValueError:
                continue
    return None


def _antigravity_hint(text, hints):
    lowered = text.lower()
    return next((h for h in hints if h in lowered), None)


def _log_antigravity_run(what, code, stderr, hint=None):
    """One log line per (what, exit code, hint): never the output itself, only its size."""
    key = "antigravity-%s-%s-%s" % (what, code, hint)
    if key in _shapes_logged:
        return
    _shapes_logged.add(key)
    log("antigravity: `agy %s` exited %s, stderr %d bytes%s"
        % (what, "timeout" if code is None else code, len(stderr.encode("utf-8")),
           ", matched %r" % hint if hint else ""))


def antigravity_version(binary):
    """(major, minor, patch) from `agy --version`, cached per binary path and mtime; None if unreadable."""
    try:
        stamp = (os.path.realpath(binary), os.stat(binary).st_mtime)
    except OSError:
        stamp = (binary, None)
    cached = _antigravity_cache.get("version")
    if cached and cached[0] == stamp:
        return cached[1]
    code, stdout, stderr = run_antigravity(binary, ["--version"], timeout=ANTIGRAVITY_VERSION_TIMEOUT)
    if code is None:
        _log_antigravity_run("--version", code, stderr)
        message = ANTIGRAVITY_TIMED_OUT % ANTIGRAVITY_VERSION_TIMEOUT
        raise ProviderError(message, transient=True, rate_limited=True, retry_after=ANTIGRAVITY_BACKOFF,
                            fallback_message=message)
    if code in (126, 127):
        raise ProviderError(ANTIGRAVITY_CANT_START)
    match = ANTIGRAVITY_VERSION_RE.search(stdout) if code == 0 else None
    if not match:
        _log_antigravity_run("--version", code, stderr)
        return None
    version = tuple(int(n) for n in match.groups())
    _antigravity_cache["version"] = (stamp, version)
    return version


def fetch_antigravity_now(binary):
    name = ANTIGRAVITY_NAME
    try:
        version = antigravity_version(binary)
    except ProviderError as e:
        if e.transient:  # a timeout or runaway output: back off and serve the last good reading
            raise
        return provider_result("antigravity", name, status="error", error=str(e))
    if version is None:
        return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_NO_VERSION)
    if version < ANTIGRAVITY_MIN_VERSION:
        return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_TOO_OLD)
    code, stdout, stderr = run_antigravity(binary, ["usage", "--output-format", "json"])
    report = antigravity_json(stdout)
    windows = parse_antigravity_windows(report) if code == 0 else []
    if windows:
        return provider_result("antigravity", name, windows=windows)
    output = stderr + "\n" + stdout
    signed_out = _antigravity_hint(output, ANTIGRAVITY_SIGNED_OUT_HINTS)
    if signed_out:
        _log_antigravity_run("usage", code, stderr, signed_out)
        return provider_result("antigravity", name, status="not_signed_in", fetched=False,
                               error=ANTIGRAVITY_NOT_SIGNED_IN)
    if code is None:
        _log_antigravity_run("usage", code, stderr)
        raise ProviderError(ANTIGRAVITY_TIMED_OUT % ANTIGRAVITY_TIMEOUT, transient=True, rate_limited=True,
                            retry_after=ANTIGRAVITY_BACKOFF, fallback_message=ANTIGRAVITY_TIMED_OUT % ANTIGRAVITY_TIMEOUT)
    if code in (126, 127):
        _log_antigravity_run("usage", code, stderr)
        return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_CANT_START)
    ineligible = _antigravity_hint(output, ANTIGRAVITY_INELIGIBLE_HINTS)
    if ineligible:
        _log_antigravity_run("usage", code, stderr, ineligible)
        return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_INELIGIBLE)
    if code == 2 and _antigravity_hint(output, ("api key", "api_key")):
        _log_antigravity_run("usage", code, stderr, "api key")
        return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_API_KEY)
    if code == 0 and report is not None:
        log_shape_once("antigravity", "usage report", report)
        return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_UNRECOGNISED)
    _log_antigravity_run("usage", code, stderr)
    return provider_result("antigravity", name, status="error", error=ANTIGRAVITY_FAILED % code)


def fetch_antigravity():
    binary = antigravity_binary()
    # agy makes ~/.gemini/antigravity-cli on first run; without it (or the CLI) there's no sign-in.
    if not binary or not os.path.isdir(antigravity_dir()):
        return provider_result("antigravity", ANTIGRAVITY_NAME, status="not_signed_in", fetched=False,
                               error=ANTIGRAVITY_NOT_SIGNED_IN)
    # Running agy is far heavier than an HTTP call, so it runs at most every ANTIGRAVITY_MIN_INTERVAL,
    # and at most every ANTIGRAVITY_BACKOFF after a failure. A timeout backs off through the poller.
    with _antigravity_lock:
        now = time.monotonic()
        for key, age in (("ok", ANTIGRAVITY_MIN_INTERVAL), ("failed", ANTIGRAVITY_BACKOFF)):
            cached = _antigravity_cache.get(key)
            if cached and cached[1].get("status") == "not_signed_in":
                age = ANTIGRAVITY_SIGNED_OUT_BACKOFF
            if cached and now - cached[0] < age:
                return cached[1]
        result = fetch_antigravity_now(binary)
        key = "ok" if result.get("status") == "ok" else "failed"
        _antigravity_cache.pop("failed", None)
        _antigravity_cache[key] = (time.monotonic(), result)
        return result


# --------------------------------------------------------------------------
# Cursor
# UNTESTED: no tester has a Cursor account; built from other open-source trackers' readings of
# Cursor's dashboard API. Tolerant parsing. Current plans (since about 2026-10-12): "The X
# Subscription" (Plus/Premium/Super/Ultra) with one weekly pool shared with Grok, and legacy
# Hobby/Pro/Pro+/Ultra with two monthly dollar pools, "Cursor Models" and "Other Models".
# Sources (read 2026-12-05):
# - POST api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage and GetPlanInfo, Bearer token,
#   Connect-Protocol-Version 1, body {}: https://github.com/wakamex/clanker-usage
#   (src/clanker_usage/providers/cursor.py) and https://github.com/junhoyeo/tokscale
#   (crates/tokscale-cli/src/commands/usage/cursor.rs): billingCycleStart/End (ms), planUsage
#   {autoPercentUsed, apiPercentUsed, totalPercentUsed, limit, remaining, includedSpend} (money in
#   cents), spendLimitUsage {individualUsed, individualLimit}; planInfo {planName, includedUsagePeriod
#   (1 or ..._MONTHLY, 2 or ..._WEEKLY), includedUsageResetsAt}.
# - POST .../GetSandUsageStatus: the weekly pool Cursor shares with Grok. usagePercent (0-100),
#   nextResetTimestampUtc, isUnified, hasNonZeroIncludedLimit, usesPooledEnterpriseAllowance:
#   tokscale (above) and https://github.com/getagentseal/codeburn (docs/providers/grokbot.md).
# - GET cursor.com/api/usage-summary with the session cookie: individualUsage.plan {used, limit,
#   autoPercentUsed, apiPercentUsed, totalPercentUsed}, individualUsage.onDemand: https://github.com/stablyai/orca
#   (src/main/rate-limits/providers/cursor/cursor-usage-mapping.ts, which also names autoPercentUsed
#   "Cursor Models" and apiPercentUsed "Other Models") and https://github.com/CursorToys/cursor-toys
#   (src/cursorUsage/types.ts).
# - GET cursor.com/api/usage request counts (older plans): kept as the last fallback.
# --------------------------------------------------------------------------

CURSOR_REJECTED = "Cursor session rejected — sign in to Cursor again."
CURSOR_EXPIRED = "Cursor token expired — open Cursor once to refresh it."
CURSOR_NO_LIMIT = "Cursor reports no included-request limit (usage-based); requests are in the details."
CURSOR_SEALED = "Cursor stores its login encrypted; Meterkat can't read it yet."
# None of Cursor's usage responses had a shape Meterkat knows. Its support for Cursor's current plans
# is untested, so the error says that instead of a bare parse error.
CURSOR_UNSUPPORTED = ("Cursor's usage response wasn't recognised. Meterkat's support for Cursor's current "
                      "plans is untested, or the response format changed.")
CURSOR_UNLIMITED_CENTS = 2147483647  # int32 max: "no limit" in spendLimitUsage
CURSOR_SEALED_PREFIX = "cursor-safe-storage:"  # Cursor 3.27+ with authTokenEncryptionAtRest: Electron safeStorage output
CURSOR_KEYS = ("cursorAuth/accessToken", "cursorAuth/cachedEmail", "cursorAuth/stripeMembershipType")


def cursor_state_db(home=None):
    """Cursor's state database, in its own data folder or the one it was started with (`--user-data-dir`)."""
    if home:
        return os.path.join(home, "User", "globalStorage", "state.vscdb")
    if IS_MAC:
        base = os.path.join(os.path.expanduser("~"), "Library", "Application Support")
    elif IS_WINDOWS and os.environ.get("APPDATA"):
        base = os.environ["APPDATA"]
    else:
        base = xdg_config_home()
    return os.path.join(base, "Cursor", "User", "globalStorage", "state.vscdb")


def read_cursor_auth(path):
    """The cursorAuth/* values from Cursor's state database, opened read-only."""
    conn = sqlite3.connect("file:%s?mode=ro" % urllib.parse.quote(path), uri=True, timeout=2)
    try:
        rows = conn.execute("SELECT key, value FROM ItemTable WHERE key IN (?, ?, ?)", CURSOR_KEYS).fetchall()
    finally:
        conn.close()
    values = {}
    for key, value in rows:
        if isinstance(value, bytes):
            value = value.decode("utf-8", "replace")
        value = str(value or "").strip()
        if len(value) >= 2 and value[0] == value[-1] == '"':  # stored JSON-encoded
            try:
                value = str(json.loads(value))
            except ValueError:
                pass
        if value:
            values[key] = value
    return values


def parse_cursor_usage(data):
    """(windows, details) from GET /api/usage, or None if no model entry is found.
    {"gpt-4": {"numRequests": N, "maxRequestUsage": M | null}, ..., "startOfMonth": ISO}"""
    if not isinstance(data, dict):
        return None
    models = [(k, v) for k, v in data.items() if isinstance(v, dict) and "numRequests" in v]
    if not models:
        return None
    models.sort(key=lambda kv: kv[0] != "gpt-4")  # gpt-4 is Cursor's "premium requests" bucket
    resets, secs = add_month(normalize_time(data.get("startOfMonth")))
    windows, details = [], []
    for index, (key, entry) in enumerate(models):
        used = to_float(entry.get("numRequests")) or 0.0
        cap = to_float(entry.get("maxRequestUsage"))
        if index == 0:
            if cap:
                windows.append(make_window("monthly", "monthly", "Included requests", used / cap * 100.0,
                                           resets, secs))
                details.append(("Included requests", "%d of %d used" % (used, cap)))
            else:
                details.append(("Requests this month", "%d (usage-based)" % used))
        elif cap:
            windows.append(make_window("monthly_" + slug(key), "model", str(key), used / cap * 100.0,
                                       resets, secs))
    return windows, details


def _finite(value):
    return value is not None and math.isfinite(value)


def _cursor_percent(value):
    pct = to_float(value)
    if pct is None or not math.isfinite(pct) or pct < 0:
        return None
    return min(pct, 100.0)


def _cursor_period(info):
    """'weekly', 'monthly' or None from planInfo.includedUsagePeriod (an enum name or number)."""
    raw = info.get("includedUsagePeriod") if isinstance(info, dict) else None
    text = str(raw).upper() if raw is not None and not isinstance(raw, bool) else ""
    if text in ("2", "WEEKLY") or text.endswith("_WEEKLY"):
        return "weekly"
    if text in ("1", "MONTHLY") or text.endswith("_MONTHLY"):
        return "monthly"
    return None


def _cursor_money(cents):
    return format_money(cents / 100.0)


def _cursor_sand(sand):
    """(percent, resets, is_unified) from GetSandUsageStatus, or None when there is no own weekly pool."""
    if not isinstance(sand, dict) or sand.get("usesPooledEnterpriseAllowance") is True \
            or sand.get("hasNonZeroIncludedLimit") is False:
        return None
    pct = _cursor_percent(sand.get("usagePercent"))
    if pct is None:
        return None
    unified = sand.get("isUnified") if isinstance(sand.get("isUnified"), bool) else None
    return pct, normalize_time(sand.get("nextResetTimestampUtc")), unified


def parse_cursor_plan(usage, plan_info=None, sand=None):
    """(windows, details, plan_name) from Cursor's current-plan responses, or None if none is readable.
    `usage` is GetCurrentPeriodUsage ({"planUsage": {...}}) or /api/usage-summary
    ({"individualUsage": {"plan": {...}}}); `plan_info` is GetPlanInfo; `sand` is GetSandUsageStatus.
    Percent fields are 0-100; money is in cents. See the sources in the section comment."""
    usage = usage if isinstance(usage, dict) else {}
    info = plan_info.get("planInfo") if isinstance(plan_info, dict) else None
    info = info if isinstance(info, dict) else {}
    plan_name = info.get("planName")
    plan_name = plan_name.strip() or None if isinstance(plan_name, str) else None

    pool = usage.get("planUsage") if isinstance(usage.get("planUsage"), dict) else None
    on_demand = None
    individual = usage.get("individualUsage")
    if pool is None and isinstance(individual, dict):
        plan_pool, overall = individual.get("plan"), individual.get("overall")
        # Team-limited members report their allowance as `overall`; a disabled `plan` mustn't hide it.
        if isinstance(plan_pool, dict) and not (plan_pool.get("enabled") is False and isinstance(overall, dict)):
            pool = plan_pool
        elif isinstance(overall, dict):
            pool = overall
        on_demand = individual.get("onDemand") if isinstance(individual.get("onDemand"), dict) else None
    if pool is not None and (pool.get("enabled") is False or usage.get("enabled") is False):
        pool = None

    start = normalize_time(usage.get("billingCycleStart"))
    resets = normalize_time(usage.get("billingCycleEnd"))
    secs = None
    if start and resets:
        secs = int((datetime.strptime(resets, "%Y-%m-%dT%H:%M:%SZ")
                    - datetime.strptime(start, "%Y-%m-%dT%H:%M:%SZ")).total_seconds())
        secs = secs if secs > 0 else None
    period = _cursor_period(info)
    if period is None and secs:
        period = "weekly" if secs <= 8 * ONE_DAY else "monthly"
    if period == "weekly":
        resets = normalize_time(info.get("includedUsageResetsAt")) or resets
        secs = ONE_WEEK
    elif not secs:
        secs = month_before_seconds(resets) or ONE_MONTH

    windows, details = [], []
    weekly = _cursor_sand(sand)
    # The X Subscription: one weekly pool shared with Grok. Older responses omit isUnified; then a
    # weekly plan period says the pool is Cursor's own.
    if weekly and (weekly[2] is True or (weekly[2] is None and period == "weekly")):
        windows.append(make_window("weekly", "weekly", CURSOR_SAND_LABEL, weekly[0],
                                   weekly[1] or (resets if period == "weekly" else None), ONE_WEEK))
    elif pool is not None:
        auto = _cursor_percent(pool.get("autoPercentUsed"))
        api = _cursor_percent(pool.get("apiPercentUsed"))
        total = _cursor_percent(pool.get("totalPercentUsed"))
        limit = to_float(pool.get("limit"))
        used = to_float(pool.get("used"))
        if used is None and limit is not None and to_float(pool.get("remaining")) is not None:
            used = limit - to_float(pool.get("remaining"))
        if total is None and used is not None and limit:
            total = _cursor_percent(used / limit * 100.0)
        if period == "weekly":
            if total is not None:
                windows.append(make_window("weekly", "weekly", "Weekly", total, resets, secs))
            else:
                for wid, label, pct in (("weekly_cursor_models", "Cursor models", auto),
                                        ("weekly_other_models", "Other models", api)):
                    if pct is not None:
                        windows.append(make_window(wid, "weekly", label, pct, resets, secs))
        else:
            # Legacy Hobby/Pro/Pro+/Ultra: two monthly dollar pools.
            for wid, label, pct in (("monthly_cursor_models", "Cursor models", auto),
                                    ("monthly_other_models", "Other models", api)):
                if pct is not None:
                    windows.append(make_window(wid, "monthly", label, pct, resets, secs))
            if not windows and total is not None:
                windows.append(make_window("monthly", "monthly", "Included usage", total, resets, secs))
        spent = used if used is not None else to_float(pool.get("includedSpend"))
        if windows and _finite(spent) and _finite(limit) and limit > 0:
            details.append(("Included usage", "%s of %s" % (_cursor_money(spent), _cursor_money(limit))))
    if not windows:
        return None

    spend = usage.get("spendLimitUsage") if isinstance(usage.get("spendLimitUsage"), dict) else None
    od_used = od_limit = None
    if spend:
        od_used, od_limit = to_float(spend.get("individualUsed")), to_float(spend.get("individualLimit"))
    elif on_demand and on_demand.get("enabled") is not False:
        od_used, od_limit = to_float(on_demand.get("used")), to_float(on_demand.get("limit"))
    if _finite(od_used):
        if _finite(od_limit) and 0 < od_limit < CURSOR_UNLIMITED_CENTS:
            details.append(("On-demand", "%s of %s" % (_cursor_money(od_used), _cursor_money(od_limit))))
        else:
            details.append(("On-demand", _cursor_money(od_used)))
    return windows, details, plan_name


CURSOR_PROBE_TIMEOUT = 8  # seconds, for the dashboard API calls that may not answer for this account
CURSOR_SAND_LABEL = "Weekly (shared with Grok)"
# What this process last returned for Cursor. `current`: a dashboard or summary reading was returned at
# least once, so a transient dashboard failure is raised (last good reading and backoff) instead of
# falling back to request counts. `sand_weekly`: the last reading had the weekly pool shared with Grok,
# so a transient GetSandUsageStatus failure is raised rather than letting the windows flip.
_cursor_seen = {"current": False, "sand_weekly": False}
_cursor_seen_in = {}  # further data folder -> the same for its account
# stripeMembershipType values (letters only, lowercased) that can only mean The X Subscription. A guess:
# Cursor hasn't documented them. Legacy values (free, pro, pro_plus, ultra, ...), the ambiguous "plus"
# and "ultra", and anything unknown aren't listed, so those accounts keep the summary fallback.
CURSOR_X_PLAN_TYPES = frozenset(("premium", "super", "xplus", "xpremium", "xsuper", "xultra"))


def cursor_known_x_subscription(plan):
    """True when a membership type names The X Subscription; False for legacy plans and unknown values."""
    if not isinstance(plan, str):
        return False
    key = re.sub(r"[^a-z]", "", plan.lower())
    return key in CURSOR_X_PLAN_TYPES or "xsubscription" in key


class _CursorCalls:
    """Runs Cursor's usage calls, keeping the first transient and the first auth failure, and logging each
    endpoint's HTTP code once when it fails (never the body or the token)."""

    def __init__(self):
        self.transient = None
        self.rejected = None

    def get(self, what, url, headers, json_body=None, timeout=None):
        """The response, or None when the call fails."""
        try:
            return http_get_json(url, headers, CURSOR_REJECTED, json_body=json_body, timeout=timeout)
        except ProviderError as e:
            if (e.transient or e.rate_limited) and e.http_code != 501:  # 501: not implemented, permanent
                self.transient = self.transient or e
            elif e.http_code in (401, 403):
                self.rejected = self.rejected or e
            key = "cursor:failed:" + what
            if key not in _shapes_logged:
                _shapes_logged.add(key)
                log("cursor: %s failed: %s" % (what, "HTTP %d" % e.http_code if e.http_code else
                                               "rate limited" if e.rate_limited else "no response"))
            return None


def fetch_cursor(home=None):
    name = "Cursor"
    seen = _cursor_seen_in.setdefault(home, {"current": False, "sand_weekly": False}) if home else _cursor_seen
    path = cursor_state_db(home)
    not_signed_in = provider_result("cursor", name, status="not_signed_in", fetched=False,
                                    error="Cursor is not signed in on this machine — open Cursor and log in.")
    if not os.path.exists(path):
        return not_signed_in
    try:
        auth = read_cursor_auth(path)
    except sqlite3.Error as e:
        raise ProviderError("Cannot read Cursor's state database: %s" % e, transient=True)
    token = auth.get("cursorAuth/accessToken")
    if not token:
        return not_signed_in
    account = auth.get("cursorAuth/cachedEmail")
    plan = auth.get("cursorAuth/stripeMembershipType")
    if token.startswith(CURSOR_SEALED_PREFIX):  # not a JWT; reading it needs the OS keychain (not supported yet)
        return provider_result("cursor", name, status="error", plan=plan, account=account, error=CURSOR_SEALED)
    claims = jwt_claims(token)
    sub = str(claims.get("sub") or "")
    user_id = sub.split("|")[-1]  # "auth0|user_XXXX" -> "user_XXXX"
    if not user_id:
        return provider_result("cursor", name, status="error", plan=plan, account=account,
                               error="Unrecognised Cursor session token — sign in to Cursor again.")
    exp = to_float(claims.get("exp"))
    if exp and exp < time.time():
        return provider_result("cursor", name, status="error", plan=plan, account=account, error=CURSOR_EXPIRED)
    cookie = {
        "Cookie": "WorkosCursorSessionToken=%s%%3A%%3A%s" % (user_id, token),
        "Accept": "application/json",
        "User-Agent": "meterkat/" + VERSION,
    }
    bearer = {"Authorization": "Bearer " + token, "Connect-Protocol-Version": "1",
              "Accept": "application/json", "User-Agent": "meterkat/" + VERSION}

    calls = _CursorCalls()
    responses = {}

    def log_shapes():
        for what, response in responses.items():
            if response is not None:
                once_key = "cursor" if what == "usage" else "cursor:" + what
                log_shape_once("cursor", what + " response", response, once_key=once_key)

    def raise_transient():
        # A timeout, 5xx or rate limit gets the poller's last good reading and backoff, not an older source.
        if calls.transient is not None:
            log_shapes()
            raise calls.transient

    # 1. Current plans: the dashboard API. A transient failure of GetCurrentPeriodUsage (timeout, 5xx other
    # than 501, rate limit, network) is raised once this process has shown a current reading. Before that
    # (no current reading yet, as on the first poll after a restart) it falls through to the summary and
    # request counts, unless the account is known to be on The X Subscription (step 2). A refused or failed
    # request-count call after it raises the transient (the poller serves the last good reading or an error).
    usage = responses["GetCurrentPeriodUsage"] = calls.get(
        "GetCurrentPeriodUsage", CURSOR_DASHBOARD_URL + "GetCurrentPeriodUsage", bearer, {}, CURSOR_PROBE_TIMEOUT)
    plan_info = sand = None
    dashboard_down = calls.transient is not None
    if dashboard_down:
        if seen["current"]:
            raise_transient()
    else:
        # Optional: the plan's name and period, and the weekly pool shared with Grok. A transient failure
        # here only matters when the last reading had that pool and the dashboard answered; otherwise
        # parse without them (a refused dashboard still falls through to the summary and request counts).
        plan_info = responses["GetPlanInfo"] = calls.get(
            "GetPlanInfo", CURSOR_DASHBOARD_URL + "GetPlanInfo", bearer, {}, CURSOR_PROBE_TIMEOUT)
        sand = responses["GetSandUsageStatus"] = calls.get(
            "GetSandUsageStatus", CURSOR_DASHBOARD_URL + "GetSandUsageStatus", bearer, {}, CURSOR_PROBE_TIMEOUT)
        if seen["sand_weekly"] and usage is not None:
            raise_transient()
    parsed = parse_cursor_plan(usage, plan_info, sand)

    # 2. The web dashboard's summary of the same pools, when the dashboard API gave nothing readable.
    # After a dashboard transient, an account known to be on The X Subscription (from the local plan or
    # the summary's) gets the transient raised: the summary's or request counts' monthly windows could
    # stand in for its weekly pool.
    if dashboard_down and cursor_known_x_subscription(plan):
        raise_transient()
    if parsed is None:
        summary = responses["usage-summary"] = calls.get("usage-summary", CURSOR_SUMMARY_URL, cookie)
        summary_plan = summary.get("membershipType") if isinstance(summary, dict) else None
        if dashboard_down and cursor_known_x_subscription(summary_plan):
            raise_transient()
        parsed = parse_cursor_plan(summary, plan_info, sand)
        if parsed and isinstance(summary_plan, str) and not plan:
            plan = summary_plan
    if parsed is not None:
        windows, details, plan_name = parsed
        seen["current"] = True
        seen["sand_weekly"] = any(w["label"] == CURSOR_SAND_LABEL for w in windows)
        return provider_result("cursor", name, plan=plan, account=account, windows=windows,
                               details=details, plan_name=plan_name)

    # 3. Older plans: request counts. Not after a transient failure once a current reading has been shown,
    # which could hide it.
    if seen["current"]:
        raise_transient()
    data = responses["usage"] = calls.get(
        "usage", CURSOR_USAGE_URL + "?user=" + urllib.parse.quote(user_id, safe=""), cookie)
    if data is None:
        raise_transient()
    legacy = parse_cursor_usage(data) if data is not None else None
    if legacy is not None:
        seen["sand_weekly"] = False
        stripe = _CursorCalls().get("stripe", CURSOR_STRIPE_URL, cookie)  # optional: the plan name only
        if isinstance(stripe, dict) and isinstance(stripe.get("membershipType"), str):
            plan = stripe["membershipType"]
        windows, details = legacy
        if not windows:
            return provider_result("cursor", name, status="no_plan", plan=plan, account=account,
                                   error=CURSOR_NO_LIMIT, details=details)
        return provider_result("cursor", name, plan=plan, account=account, windows=windows, details=details)

    raise_transient()
    # A rejected sign-in wins only when nothing failed transiently, nothing answered, and a call refused it.
    if calls.rejected is not None and all(r is None for r in responses.values()):
        raise calls.rejected
    log_shapes()
    return provider_result("cursor", name, status="error", plan=plan, account=account, error=CURSOR_UNSUPPORTED)


# --------------------------------------------------------------------------
# Z.ai GLM Coding Plan
# UNTESTED: no tester has a Z.ai key; built from other open-source trackers' readings of the Z.ai
# dashboard API. Tolerant parsing. Limits are credits with a 5-hour and a weekly window (Lite
# 2,000/10,000, Pro 12,000/60,000, Max 28,000/140,000) plus a monthly MCP tool-call allowance.
# Each limits[] entry: type (CREDIT_LIMIT, TOKENS_LIMIT, TIME_LIMIT), unit + number (unit 3 = hours,
# 5 = months, 6 = weeks: 3/5 is the 5-hour window, 6/1 the weekly one, 5/1 the monthly tool calls),
# usage (allowance), currentValue (used), remaining, percentage, nextResetTime (epoch ms); data.level
# is the plan. Sources (read 2026-12-05): https://github.com/wakamex/clanker-usage
# (src/clanker_usage/providers/zcode.py), https://github.com/TopiCsarno/yapcap (fixtures/zai/),
# https://github.com/jukanntenn/glm-plan-usage (specs/api.md).
# --------------------------------------------------------------------------

ZAI_REJECTED = ("Z.ai key rejected — check $ZAI_API_KEY, the key saved with `meterkat config set-key zai`, "
                "or the one saved by `opencode auth login`.")


def read_zai_key():
    """$ZAI_API_KEY / $Z_AI_API_KEY, the key saved with `meterkat config set-key zai`, else a Z.ai
    API key saved by `opencode auth login`."""
    for var in ("ZAI_API_KEY", "Z_AI_API_KEY"):
        env = (os.environ.get(var) or "").strip()
        if env:
            return env
    return saved_api_key("zai") or opencode_api_key("ZAI_API_KEY", "zai-coding-plan", "zai",
                                                    "zhipuai-coding-plan")


def _zai_envelope_rejected(payload):
    return isinstance(payload, dict) and str(payload.get("code")) in ("401", "403")


ZAI_UNIT_SECONDS = {3: 3600, 5: ONE_MONTH, 6: ONE_WEEK}  # the API's `unit` codes; see the section comment


def _finite_number(value):
    """A finite float, or None."""
    number = to_float(value)
    return number if number is not None and math.isfinite(number) else None


def _zai_window_seconds(item):
    """The entry's window length from its explicit unit and number, or None when the unit is unknown.
    The time left before a reset is never used: it drifts through the window."""
    unit, number = _finite_number(item.get("unit")), _finite_number(item.get("number"))
    if unit is None or int(unit) not in ZAI_UNIT_SECONDS:
        return None
    return int(min(ZAI_UNIT_SECONDS[int(unit)] * (number if number and number > 0 else 1), MAX_WINDOW_SECONDS))


def parse_zai(payload):
    """(windows, details, plan) from the quota/limit response, or None if no limit is readable.
    Accepts {"data": {"limits": [...]}} (with code/success envelope keys) or {"limits": [...]}.
    Every entry is kept, classed by the length its unit and number give: up to 6 hours is the 5-hour
    window, exactly a week weekly, a month (unit 5) `monthly_credits` or similar. TIME_LIMIT, the monthly
    MCP tool-call allowance, always has the id `monthly`. With an unknown unit, TOKENS_LIMIT is the
    5-hour window and any other type gets `zai_<type>` (kind `model`, no length)."""
    data = payload.get("data") if isinstance(payload, dict) and isinstance(payload.get("data"), dict) else payload
    limits = data.get("limits") if isinstance(data, dict) else None
    if not isinstance(limits, list):
        return None
    entries = []
    for index, item in enumerate(limits):
        if not isinstance(item, dict):
            continue
        kind = str(item.get("type") or "").upper()
        total = _finite_number(item.get("usage"))           # the allowance
        current = _finite_number(item.get("currentValue"))  # used so far
        remaining = _finite_number(item.get("remaining"))
        if current is None and total is not None and remaining is not None:
            current = total - remaining
        pct = None
        if total and total > 0 and current is not None:
            pct = current / total * 100.0  # exact; `percentage` is rounded
        if pct is None:
            pct = _finite_number(item.get("percentage"))
        if pct is None:
            continue
        entries.append((kind, total, current, pct, normalize_time(item.get("nextResetTime")), item, index))
    # TIME_LIMIT entries first, so the first of them gets `monthly` whatever the response's order.
    entries.sort(key=lambda entry: entry[0] != "TIME_LIMIT")
    placed = []
    seen = set()
    for kind, total, current, pct, resets, item, index in entries:
        unit_word = "credits" if kind == "CREDIT_LIMIT" else ("tokens" if kind == "TOKENS_LIMIT" else None)
        secs = _zai_window_seconds(item)
        type_label = (unit_word or (kind or "limit").replace("_", " ").lower()).capitalize()
        if kind == "TIME_LIMIT":
            wid, wkind, label, noun = "monthly", "monthly", "MCP tool calls", "MCP tool calls"
            secs = month_before_seconds(resets) or ONE_MONTH
        elif secs is None:
            if kind == "TOKENS_LIMIT":
                wid, wkind, label, noun, secs = "five_hour", "session", "5-hour", "5-hour", FIVE_HOURS
            else:
                wid, wkind, label, noun = "zai_" + slug(kind or "limit"), "model", type_label, type_label
        elif secs <= 6 * 3600:
            wid, wkind, label, noun = "five_hour", "session", "5-hour", "5-hour"
        elif secs == ONE_WEEK:
            wid, wkind, label, noun = "weekly", "weekly", "Weekly", "Weekly"
        elif secs == ONE_MONTH:
            wid, wkind, label, noun = "monthly_" + (unit_word or slug(kind or "limit")), "monthly", "Monthly", "Monthly"
            secs = month_before_seconds(resets) or ONE_MONTH
        else:
            wid, wkind, label, noun = "zai_" + slug(kind or "limit"), "model", type_label, type_label
        if wid in seen:  # a second entry for the same window: keep it under its own id and label
            wid = "%s_%s" % (wid, slug(kind or "limit"))
            if wid in seen:
                continue
            label = "%s (%s)" % (label, unit_word or (kind or "limit").replace("_", " ").lower())
        seen.add(wid)
        detail = None
        if total and current is not None:
            if kind == "TIME_LIMIT":
                detail = (noun, "%d of %d used" % (current, total))
            elif wkind == "model":
                detail = (noun, "{:,.0f} of {:,.0f} used".format(current, total))
            else:
                detail = ("%s %s" % (noun, unit_word or "usage"), "{:,.0f} of {:,.0f} used".format(current, total))
        placed.append((index, make_window(wid, wkind, label, pct, resets, secs), detail))
    if not placed:
        return None
    placed.sort(key=lambda entry: entry[0])  # back in the response's order
    windows = [window for _, window, _ in placed]
    details = [detail for _, _, detail in placed if detail]
    plan = first_value(data, "planName", "plan", "level", "packageName")
    return windows, details, (str(plan) if plan else None)


def fetch_zai(key=None):
    name = "Z.ai GLM"
    key = key or read_zai_key()
    if not key:
        return provider_result("zai", name, status="not_signed_in", fetched=False,
                               error="No Z.ai key on this machine — run `meterkat config set-key zai` "
                                     "or add Z.ai with `opencode auth login`.")
    rejected = None
    payload = None
    # Z.ai takes the raw key; retry with a Bearer prefix if that is refused.
    for auth in (key, "Bearer " + key):
        headers = {"Authorization": auth, "Accept": "application/json", "User-Agent": "meterkat/" + VERSION}
        try:
            payload = http_get_json(ZAI_QUOTA_URL, headers, ZAI_REJECTED)
        except ProviderError as e:
            if e.http_code == 401:
                rejected = e
                continue
            raise
        if _zai_envelope_rejected(payload):
            rejected = ProviderError(ZAI_REJECTED)
            continue
        rejected = None
        break
    if rejected is not None:
        raise rejected
    parsed = parse_zai(payload)
    if parsed is None:
        log_shape_once("zai", "quota response", payload)
        return provider_result("zai", name, status="error", error="Unrecognised Z.ai quota response")
    windows, details, plan = parsed
    return provider_result("zai", name, plan=plan, windows=windows, details=details)


# DeepSeek API (available account balance; the API does not expose plan quota windows)
def parse_deepseek_balance(payload):
    if not isinstance(payload, dict) or not isinstance(payload.get("balance_infos"), list):
        return None
    details = []
    for item in payload["balance_infos"]:
        if not isinstance(item, dict):
            continue
        currency = item.get("currency")
        balance = item.get("total_balance")
        if isinstance(currency, str) and isinstance(balance, str):
            try:
                amount = float(balance)
            except ValueError:
                continue
            details.append(("Available balance", format_money(amount, currency)))
    return details if details else []


def read_deepseek_key():
    return saved_api_key("deepseek") or (os.environ.get("DEEPSEEK_API_KEY") or "").strip()


def fetch_deepseek(key=None):
    name = "DeepSeek API"
    key = key or read_deepseek_key()
    if not key:
        return provider_result("deepseek", name, status="not_signed_in", fetched=False,
                               error="No DeepSeek API key — run `meterkat config set-key deepseek`.")
    headers = {"Authorization": "Bearer " + key, "Accept": "application/json",
               "User-Agent": "meterkat/" + VERSION}
    payload = http_get_json(DEEPSEEK_BALANCE_URL, headers, "DeepSeek API key rejected — check the saved key.")
    details = parse_deepseek_balance(payload)
    if details is None:
        log_shape_once("deepseek", "balance response", payload)
        return provider_result("deepseek", name, status="error", error="Unrecognised DeepSeek balance response")
    return provider_result("deepseek", name, plan="API", details=details)


# Token Harbor (hosted API gateway). GET /api/cli/free-tier returns the Pass and free-model
# allowance as whole percentages of one 7-day window (docs: tokenharbor.ai/docs/api/allowance).
# It has no dollar amounts, and no endpoint reads the wallet balance, so only percentages are shown.
# Verified 2026-12-05 against a live free-tier key; a Pass account's response is untested.
TOKEN_HARBOR_REJECTED = ("Token Harbor key rejected — check $TOKEN_HARBOR_API_KEY or the key saved with "
                         "`meterkat config set-key tokenharbor`.")
TOKEN_HARBOR_UNVERIFIED_EMAIL = ("Token Harbor wants the account's email address verified before API keys "
                                 "work (HTTP 403) — verify it in the dashboard.")
TOKEN_HARBOR_NO_LIMITS = ("No Token Harbor Pass, and free models are turned off for this account, so there "
                          "is no allowance to track.")


def read_token_harbor_key():
    """$TOKEN_HARBOR_API_KEY, else the key saved with `meterkat config set-key tokenharbor`."""
    return (os.environ.get("TOKEN_HARBOR_API_KEY") or "").strip() or saved_api_key("tokenharbor")


def _token_harbor_percent(used, exhausted):
    """0-100 from a whole-number percentage; the exhausted flag wins, as the docs say the two
    don't always flip on the same request."""
    if exhausted is True:
        return 100.0
    pct = to_float(used)
    return None if pct is None else max(0.0, min(100.0, pct))


def parse_token_harbor(payload):
    """(windows, details, plan) from the allowance response, or None if it isn't one. A Pass
    account gets a "Pass" window with the free allowance in the details; any other account gets
    the free allowance as the window. No window means free models are off and there's no Pass."""
    if not isinstance(payload, dict) or not isinstance(payload.get("on_plan"), bool):
        return None
    on_plan = payload["on_plan"]
    name = payload.get("plan_name")
    plan = name.strip() if isinstance(name, str) and name.strip() else ("Pass" if on_plan else "Free")
    free_on = payload.get("models_enabled") is not False
    free_pct = _token_harbor_percent(payload.get("used_pct"), payload.get("exhausted"))
    plan_pct = _token_harbor_percent(payload.get("plan_used_pct"), payload.get("plan_exhausted"))
    resets = normalize_time(payload.get("reset_at") or payload.get("period_ends_at"))
    details = []
    if on_plan:
        pct, label = plan_pct, "Pass"
        if free_on and free_pct is not None:
            details.append(("Free models", "%d%% of this week used" % round(free_pct)))
    else:
        pct, label = (free_pct if free_on else None), "Free models"
    if on_plan and pct is None:
        return None
    if not on_plan and free_on and pct is None:
        return None
    if not free_on and not on_plan:
        details.append(("Free models", "Turned off for this account"))
    if payload.get("activated") is False:
        details.append(("Window", "Starts with your first request"))
    windows = [] if pct is None else [make_window("weekly", "weekly", label, pct, resets, ONE_WEEK)]
    return windows, details, plan


def fetch_token_harbor(key=None):
    name = "Token Harbor"
    key = key or read_token_harbor_key()
    if not key:
        return provider_result("tokenharbor", name, status="not_signed_in", fetched=False,
                               error="No Token Harbor key — run `meterkat config set-key tokenharbor`.")
    headers = {"Authorization": "Bearer " + key, "Accept": "application/json",
               "User-Agent": "meterkat/" + VERSION}
    try:
        payload = http_get_json(TOKEN_HARBOR_URL, headers, TOKEN_HARBOR_REJECTED)
    except ProviderError as e:
        if e.http_code == 403 and "email_verification_required" in (e.body or ""):
            raise ProviderError(TOKEN_HARBOR_UNVERIFIED_EMAIL, http_code=403)
        raise
    parsed = parse_token_harbor(payload)
    if parsed is None:
        log_shape_once("tokenharbor", "allowance response", payload)
        return provider_result("tokenharbor", name, status="error", error="Unrecognised Token Harbor allowance response")
    windows, details, plan = parsed
    if not windows:
        return provider_result("tokenharbor", name, status="no_plan", plan=plan, error=TOKEN_HARBOR_NO_LIMITS,
                               details=details)
    return provider_result("tokenharbor", name, plan=plan, windows=windows, details=details)


# Kimi Code (Moonshot's subscription coding plan)
def kimi_credential_paths(home=None):
    """Where Kimi Code CLI keeps its sign-in, in the order to try: $KIMI_SHARE_DIR alone when it is set,
    else ~/.kimi and ~/.kimi-code (newer installs), the most recently written first, so a fresh sign-in
    or sign-out in either wins over a stale file in the other. Same file name and layout in both.
    `home` is a further account's folder, tried alone."""
    custom = home or os.environ.get("KIMI_SHARE_DIR")
    share_dirs = [custom] if custom else ["~/.kimi", "~/.kimi-code"]
    paths = [os.path.join(os.path.expanduser(d), "credentials", "kimi-code.json") for d in share_dirs]

    def mtime(path):
        try:
            return os.stat(path).st_mtime
        except OSError:
            return float("-inf")
    return sorted(paths, key=mtime, reverse=True)  # stable: ~/.kimi first on a tie


def kimi_credentials(home=None):
    """(path, token) from the newest credentials file, or (None, None) when there is none or it has no
    access token: a signed-out CLI's file doesn't fall back to an older folder's stale token."""
    for path in kimi_credential_paths(home):
        if not os.path.exists(path):
            continue
        credentials = read_json_file(path)
        token = credentials.get("access_token") if isinstance(credentials, dict) else None
        if isinstance(token, str) and token.strip():
            return path, token.strip()
        return None, None
    return None, None


def read_kimi_token(home=None):
    """Read Kimi Code CLI's OAuth access token without changing its credentials."""
    return kimi_credentials(home)[1]


def kimi_plan_name(payload):
    """The plan's display name from `user.membership.level` (for example LEVEL_INTERMEDIATE ->
    "Intermediate"), or None when the response doesn't have it."""
    user = payload.get("user") if isinstance(payload, dict) else None
    membership = user.get("membership") if isinstance(user, dict) else None
    level = membership.get("level") if isinstance(membership, dict) else None
    if not isinstance(level, str):
        return None
    level = level.strip()
    if level.upper().startswith("LEVEL_"):
        level = level[len("LEVEL_"):]
    level = level.replace("_", " ").strip()
    return (level.title() if level.isupper() else level) or None


def _kimi_used_percent(item):
    """Return used percent from the Kimi Code usage API's used/remaining fields."""
    limit = to_float(item.get("limit"))
    used = to_float(item.get("used"))
    if used is None and limit is not None:
        remaining = to_float(item.get("remaining"))
        if remaining is not None:
            used = limit - remaining
    if used is not None and limit is not None and limit > 0:
        return max(0.0, min(100.0, used / limit * 100.0))
    return None


def _kimi_reset(item):
    return normalize_time(first_value(item, "resetTime", "reset_time", "resetAt", "reset_at"))


def parse_kimi(payload):
    """Parse Kimi Code's usage response. Shapes (UNTESTED; read 2026-12-05 from
    https://github.com/steipete/CodexBar docs/kimi.md and Sources/CodexBarCore/Providers/Kimi/KimiModels.swift,
    and https://github.com/Javis603/token-monitor src/shared/providers/kimi/limits.js):
    - newer: `usages` {limit_5h, limit_7d, limit_month_total, limit_month_code}, each {used_ratio (0-1),
      reset_time}: `five_hour`, `weekly` and `monthly`. limit_month_code is Kimi Code's share of the
      monthly total, not its own limit, so it isn't shown. The plans from about late September 2026
      (Go/Plus/Pro/Max/Ultra) reportedly have the monthly pool and no weekly one.
    - older: top-level `usage` {limit, used, remaining, resetTime}, the weekly quota; `monthly` only when
      its name says month. `limits[]` [{window: {duration, timeUnit: "TIME_UNIT_MINUTE"}, detail: {...}}]:
      up to 5 hours is `five_hour`, a longer one `kimi_<name>` (kind `model`).
    A window's period never comes from the time left before its reset."""
    if not isinstance(payload, dict):
        return None
    windows, seen = [], set()

    def add(wid, kind, label, pct, resets, seconds):
        if wid in seen:
            return
        seen.add(wid)
        windows.append(make_window(wid, kind, label, pct, resets, seconds))

    pools = payload.get("usages")
    if isinstance(pools, dict):
        for key, wid, kind, label, seconds in (("limit_5h", "five_hour", "session", "5-hour", FIVE_HOURS),
                                               ("limit_7d", "weekly", "weekly", "Weekly", ONE_WEEK),
                                               ("limit_month_total", "monthly", "monthly", "Monthly", None)):
            pool = pools.get(key)
            ratio = _finite_number(pool.get("used_ratio", pool.get("usedRatio"))) if isinstance(pool, dict) else None
            if ratio is None or ratio < 0:
                continue
            resets = _kimi_reset(pool)
            add(wid, kind, label, ratio * 100.0, resets, seconds or month_before_seconds(resets) or ONE_MONTH)
    usage = payload.get("usage")
    if isinstance(usage, dict):
        pct = _kimi_used_percent(usage)
        if pct is not None:
            resets = _kimi_reset(usage)
            name = str(usage.get("name") or "").strip()
            if "month" in name.lower():
                add("monthly", "monthly", name or "Monthly", pct, resets, month_before_seconds(resets) or ONE_MONTH)
            else:
                add("weekly", "weekly", name or "Weekly", pct, resets, ONE_WEEK)
    limits = payload.get("limits")
    if isinstance(limits, list):
        for item in limits:
            if not isinstance(item, dict):
                continue
            detail = item.get("detail") if isinstance(item.get("detail"), dict) else item
            pct = _kimi_used_percent(detail)
            if pct is None:
                continue
            window = item.get("window") if isinstance(item.get("window"), dict) else {}
            duration = _finite_number(window.get("duration") or item.get("duration") or detail.get("duration"))
            time_unit = str(window.get("timeUnit") or item.get("timeUnit") or detail.get("timeUnit") or "").upper()
            if duration is None or duration <= 0:
                seconds = FIVE_HOURS
            elif "MINUTE" in time_unit:
                seconds = duration * 60
            elif "HOUR" in time_unit:
                seconds = duration * 3600
            elif "DAY" in time_unit:
                seconds = duration * ONE_DAY
            else:
                seconds = duration
            seconds = min(seconds, MAX_WINDOW_SECONDS)
            label = str(item.get("name") or item.get("title") or detail.get("name") or
                        ("5-hour" if seconds <= FIVE_HOURS else "Usage"))
            kind = "session" if seconds <= FIVE_HOURS else "model"
            wid = "five_hour" if seconds <= FIVE_HOURS else "kimi_" + slug(label)
            add(wid, kind, label, pct, _kimi_reset(detail), seconds)
    return windows or None


def fetch_kimi(home=None):
    name = "Moonshot Kimi"
    token = read_kimi_token(home)
    if not token:
        return provider_result("kimi", name, status="not_signed_in", fetched=False,
                               error="Kimi Code CLI is not signed in on this machine — run `kimi` and sign in.")
    headers = {"Authorization": "Bearer " + token, "Accept": "application/json",
               "User-Agent": "meterkat/" + VERSION}
    payload = http_get_json(KIMI_USAGE_URL, headers, "Kimi Code token rejected — run `kimi` to sign in again.")
    windows = parse_kimi(payload)
    if windows is None:
        log_shape_once("kimi", "usage response", payload)
        return provider_result("kimi", name, status="error", error="Unrecognised Kimi Code usage response")
    plan = payload.get("plan") or payload.get("membership")
    return provider_result("kimi", name, plan=str(plan) if plan else "Kimi Code", windows=windows,
                           plan_name=kimi_plan_name(payload))


# MiniMax Token Plan
def read_minimax_config(home=None):
    config_dir = os.path.expanduser(home or os.environ.get("MMX_CONFIG_DIR") or "~/.mmx")
    path = os.path.join(config_dir, "config.json")
    config = read_json_file(path)
    return config if isinstance(config, dict) else {}


MINIMAX_STATUS_NO_LIMIT = 3  # documented window status: 1 active, 2 exhausted, 3 no limit
MINIMAX_NO_LIMITS = "This MiniMax plan has no usage limits to track."


def minimax_percent(value):
    """A used percentage from a number or a string such as "8%" or "8", capped at 100 (a boosted or
    over-limit account can report more); None for anything else."""
    if isinstance(value, str):
        value = value.strip()
        if value.endswith("%"):
            value = value[:-1].strip()
    pct = to_float(value)
    if pct is None or not math.isfinite(pct) or pct < 0:
        return None
    return min(pct, 100.0)


def minimax_windows(payload):
    """Returns (windows, saw_no_limit), or None when the response isn't a MiniMax quota response.

    Two shapes, per window of each model row:
    - Token Plan counts (`current_*_total_count` / `current_*_usage_count`). Their meaning has changed
      across response versions; the explicit remaining percentage disambiguates them when present, and
      without it the API's legacy meaning is remaining count.
    - M Plan percentages (`current_*_used_percent`, documented at
      platform.minimax.io/docs/m-plan/usage-rules.md). Used when the row has no usable counts. A window
      with status 3 ("no limit") is left out.
    """
    if not isinstance(payload, dict) or not isinstance(payload.get("model_remains"), list):
        return None
    by_period = {"five_hour": [], "weekly": []}
    saw_no_limit = False
    for model in payload["model_remains"]:
        if not isinstance(model, dict):
            continue
        label = str(model.get("model_name") or "MiniMax")
        for period, total_key, used_key, reset_key, kind, prefix in (
            ("five_hour", "current_interval_total_count", "current_interval_usage_count",
             "end_time", "session", "current_interval"),
            ("weekly", "current_weekly_total_count", "current_weekly_usage_count",
             "weekly_end_time", "weekly", "current_weekly"),
        ):
            total = to_float(model.get(total_key))
            reported = to_float(model.get(used_key))
            remaining_pct = to_float(model.get(prefix + "_remaining_percent"))
            resets = normalize_time(model.get(reset_key))
            seconds = FIVE_HOURS if period == "five_hour" else ONE_WEEK
            if total is None or total <= 0 or reported is None or reported < 0 or reported > total:
                if to_float(model.get(prefix + "_status")) == MINIMAX_STATUS_NO_LIMIT:
                    saw_no_limit = True
                    continue
                used_percent = minimax_percent(model.get(prefix + "_used_percent"))
                if used_percent is not None:
                    by_period[period].append((label, used_percent, resets, kind, seconds))
                continue
            remaining_count = reported
            if remaining_pct is not None:
                reported_as_remaining = reported / total * 100.0
                reported_as_used = (total - reported) / total * 100.0
                if min(abs(reported_as_remaining - remaining_pct), abs(reported_as_used - remaining_pct)) > 1:
                    continue
                if abs(reported_as_used - remaining_pct) < abs(reported_as_remaining - remaining_pct):
                    remaining_count = total - reported
            used_percent = max(0.0, min(100.0, (total - remaining_count) / total * 100.0))
            by_period[period].append((label, used_percent, resets, kind, seconds))
    windows = []
    for period, entries in by_period.items():
        if not entries:
            continue
        wid = period
        highest = max(entries, key=lambda entry: entry[1])
        aggregate_label = ("5-hour" if period == "five_hour" else "Weekly")
        windows.append(make_window(wid, highest[3], aggregate_label, highest[1], highest[2], highest[4]))
        if len(entries) > 1:
            for label, percent, resets, kind, seconds in entries:
                windows.append(make_window(period + "_" + slug(label), kind,
                                           label if period == "five_hour" else label + " weekly",
                                           percent, resets, seconds))
    return windows, saw_no_limit


def parse_minimax_quota(payload):
    """Convert MiniMax model rows (Token Plan counts or M Plan percentages) to usage windows.

    Returns None when nothing is readable. Returns [] when the response is understood but every window
    is "no limit" (status 3)."""
    parsed = minimax_windows(payload)
    if parsed is None:
        return None
    windows, saw_no_limit = parsed
    if windows:
        return windows
    return [] if saw_no_limit else None


def minimax_fetch_windows(url, headers, auth_message, label):
    """One MiniMax quota request. Returns parse_minimax_quota's result; raises ProviderError."""
    payload = http_get_json(url, headers, auth_message)
    if isinstance(payload, dict) and isinstance(payload.get("base_resp"), dict):
        if to_float(payload["base_resp"].get("status_code")) not in (None, 0):
            raise ProviderError("MiniMax rejected the credentials: " +
                                str(payload["base_resp"].get("status_msg") or "request failed"))
    windows = parse_minimax_quota(payload)
    if windows is None:
        log_shape_once("minimax", label + " quota response", payload, once_key="minimax " + label)
    return windows


def minimax_fallback_applies(error):
    """Whether a failed Token Plan request could be fixed by the M Plan endpoint. A timeout, a network
    error, a 5xx or a 429 says nothing about the route, and must surface so backoff and the last good
    reading keep working. A rejection or a missing route (4xx other than 429, or a base_resp refusal)
    does."""
    if error.transient or error.rate_limited:
        return False
    return error.http_code is None or (400 <= error.http_code < 500 and error.http_code != 429)


def fetch_minimax(home=None):
    name = "MiniMax"
    cfg = read_minimax_config(home)
    oauth = cfg.get("oauth") if isinstance(cfg.get("oauth"), dict) else {}
    token = oauth.get("access_token") or cfg.get("api_key")
    if not isinstance(token, str) or not token.strip():
        return provider_result("minimax", name, status="not_signed_in", fetched=False,
                               error="MiniMax CLI is not signed in on this machine — run `mmx auth login`.")
    token = token.strip()
    region = oauth.get("region") or cfg.get("region") or "global"
    base_url = (cfg.get("base_url") or oauth.get("resource_url") or
                MINIMAX_USAGE_BASES.get(region, MINIMAX_USAGE_BASES["global"])).rstrip("/")
    headers = {"Authorization": "Bearer " + token, "Accept": "application/json",
               "User-Agent": "meterkat/" + VERSION}
    if token.startswith("sk-api-"):
        payload = http_get_json(base_url + "/account/query_balance", headers,
                                "MiniMax API key rejected — check `~/.mmx/config.json`.")
        if not isinstance(payload, dict) or "available_amount" not in payload:
            log_shape_once("minimax", "account balance response", payload)
            return provider_result("minimax", name, status="error", error="Unrecognised MiniMax balance response")
        balance = payload.get("available_amount")
        return provider_result("minimax", name, status="no_plan", plan="API",
                               details=[("Available balance", str(balance))] if balance is not None else [])
    auth_message = "MiniMax token rejected — run `mmx auth login` to refresh it."
    first_error = None
    try:
        windows = minimax_fetch_windows(base_url + "/v1/token_plan/remains", headers, auth_message, "Token Plan")
    except ProviderError as e:
        if not minimax_fallback_applies(e):
            raise
        first_error, windows = e, None
    plan = "Token Plan"
    if windows is None and base_url in MINIMAX_USAGE_BASES.values():
        # M Plan accounts report percentages on a different route (not tested against a real account).
        try:
            windows = minimax_fetch_windows(base_url + "/backend/account/token_plan/remains_percent",
                                            headers, auth_message, "M Plan")
        except ProviderError as e:
            # The first error is the main one. The second wins when it says to retry later (so backoff and
            # the last good reading apply), or when the first only said the route doesn't exist.
            if first_error is None or e.transient or e.rate_limited or \
                    (first_error.http_code in (404, 405, 410) and e.http_code not in (404, 405, 410)):
                raise
            raise first_error
        plan = "M Plan"
    if windows is None:
        if first_error is not None:
            raise first_error
        return provider_result("minimax", name, status="error", error="Unrecognised MiniMax quota response")
    if not windows:
        return provider_result("minimax", name, status="no_plan", plan=plan, error=MINIMAX_NO_LIMITS)
    return provider_result("minimax", name, plan=plan, windows=windows)


# Alibaba Cloud Model Studio Coding Plan (Qwen, GLM, Kimi, MiniMax, and others)
def _bailian_credentials(home=None):
    config_dir = os.path.expanduser(home or os.environ.get("BAILIAN_CONFIG_DIR") or "~/.bailian")
    config = read_json_file(os.path.join(config_dir, "config.json"))
    return (config if isinstance(config, dict) else {}), config_dir


def _bailian_api_response(payload):
    """Find the Coding Plan response nested in the console gateway envelope."""
    current = payload
    for _ in range(5):
        if not isinstance(current, dict):
            return None
        if "codingPlanInstanceInfos" in current:
            return current
        current = current.get("data") or current.get("Data") or current.get("result") or current.get("Result")
    return None


def _bailian_window(quota, prefix):
    if not isinstance(quota, dict):
        return None
    used = to_float(quota.get(prefix + "UsedQuota"))
    total = to_float(quota.get(prefix + "TotalQuota"))
    if used is None or total is None or total <= 0:
        return None
    return max(0.0, min(100.0, used / total * 100.0)), normalize_time(quota.get(prefix + "QuotaNextRefreshTime"))


def parse_bailian_coding_plan(payload):
    response = _bailian_api_response(payload)
    if response is None:
        return None, None
    instances = response.get("codingPlanInstanceInfos")
    if not isinstance(instances, list):
        return None, None
    instance = next((row for row in instances if isinstance(row, dict) and row.get("status") == "VALID"), None)
    if instance is None:
        return [], None
    quota = instance.get("codingPlanQuotaInfo")
    if not isinstance(quota, dict):
        return None, instance
    windows = []
    for prefix, wid, kind, label, duration in (
        ("per5Hour", "five_hour", "session", "5-hour", FIVE_HOURS),
        ("perWeek", "weekly", "weekly", "Weekly", ONE_WEEK),
        ("perBillMonth", "monthly", "monthly", "Monthly", ONE_MONTH),
    ):
        parsed = _bailian_window(quota, prefix)
        if parsed is not None:
            percent, resets = parsed
            windows.append(make_window(wid, kind, label, percent, resets, duration))
    return windows, instance


def fetch_bailian_coding_plan(home=None):
    name = "Alibaba Coding Plan"
    cfg, _ = _bailian_credentials(home)
    token = cfg.get("access_token")
    if not isinstance(token, str) or not token.strip():
        return provider_result("bailian", name, status="not_signed_in", fetched=False,
                               error="Bailian CLI console login not found — run `bl auth login --console`.")
    region = str(cfg.get("console_region") or "cn-beijing")
    site = str(cfg.get("console_site") or "domestic")
    gateways = {
        ("cn-beijing", "domestic"): ("bailian-cs.console.aliyun.com", "BroadScopeAspnGateway"),
        ("cn-beijing", "international"): ("bailian-cs.console.alibabacloud.com", "BroadScopeAspnGateway"),
        ("ap-southeast-1", "domestic"): ("modelstudio-cs.console.aliyun.com", "IntlBroadScopeAspnGateway"),
        ("ap-southeast-1", "international"): ("bailian-singapore-cs.alibabacloud.com", "IntlBroadScopeAspnGateway"),
    }
    host, action = gateways.get((region, site), gateways[("cn-beijing", "domestic")])
    data = {
        "queryCodingPlanInstanceInfoRequest": {
            "commodityCode": "sfm_codingplan_public_intl" if site == "international" else "sfm_codingplan_public_cn",
            "onlyLatestOne": True,
        },
        "cornerstoneParam": {
            "protocol": "V2", "console": "ONE_CONSOLE", "productCode": "p_efm",
            "switchUserType": 3, "consoleSite": "BAILIAN_ALIYUN",
        },
    }
    if isinstance(cfg.get("console_switch_agent"), int):
        data["cornerstoneParam"]["switchAgent"] = cfg["console_switch_agent"]
    params = json.dumps({"Api": BAILIAN_CODING_PLAN_API, "V": "1.0", "Data": data})
    url = "https://%s/cli/api.json?%s" % (
        host, urllib.parse.urlencode({"action": action, "product": "sfm_bailian", "api": BAILIAN_CODING_PLAN_API}))
    body = urllib.parse.urlencode({"params": params, "region": region}).encode("utf-8")
    headers = {"Authorization": "Bearer " + token.strip(), "Accept": "application/json",
               "Content-Type": "application/x-www-form-urlencoded", "User-Agent": "meterkat/" + VERSION}
    try:
        request = urllib.request.Request(url, data=body, headers=headers, method="POST")
        with open_url(request, HTTP_TIMEOUT) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        if error.code in (401, 403):
            return provider_result("bailian", name, status="error",
                                   error="Bailian console session expired — run `bl auth login --console`.")
        raise ProviderError("HTTP %d from %s" % (error.code, host), transient=error.code >= 500,
                            http_code=error.code)
    except urllib.error.URLError as error:
        raise ProviderError("Network error: %s" % getattr(error, "reason", error), transient=True)
    except (socket.timeout, TimeoutError):
        raise ProviderError("Timed out after %ds" % HTTP_TIMEOUT, transient=True)
    except (http.client.HTTPException, OSError) as error:
        raise ProviderError("Network error: %s" % (isinstance(error, OSError) and str(error) or type(error).__name__), transient=True)
    except (json.JSONDecodeError, UnicodeDecodeError):
        raise ProviderError("Bailian returned invalid JSON", transient=True)
    windows, instance = parse_bailian_coding_plan(payload)
    if windows is None:
        log_shape_once("bailian", "Coding Plan quota response", payload)
        return provider_result("bailian", name, status="error", error="Unrecognised Coding Plan response")
    if not windows:
        return provider_result("bailian", name, status="no_plan", plan="Coding Plan",
                               error="No active Alibaba Coding Plan subscription was found.")
    plan = instance.get("instanceType") if isinstance(instance, dict) else None
    return provider_result("bailian", name, plan=str(plan or "Coding Plan"), windows=windows)


# --------------------------------------------------------------------------
# Several accounts of one provider
# --------------------------------------------------------------------------

UNREADABLE = object()  # a sign-in file is there but can't be read right now
BACKUP_FOLDER = re.compile(r"bak|backup", re.I)
FIRST_ACCOUNT = "default"  # names a provider's first account when it has others and the provider gives no name
FIRST_ID = "first"  # the first account's id in `hiddenAccounts` when its files don't say whose it is

account_key = api_cost.account_key


KEY_ID_ROUNDS = 600_000
_key_ids = {}  # (provider id, digest of a key) -> its account id


def key_account_id(pid, key):
    """A short id for the account of an API key, the same on every computer that has the key. Slow to
    compute on purpose, so nobody can test guesses of the key against it."""
    key = key.encode("utf-8", "surrogatepass")
    slot = (pid, hashlib.sha256(key).digest())  # memory only
    if slot not in _key_ids:
        _key_ids[slot] = hashlib.pbkdf2_hmac(
            "sha256", key, ("meterkat account id " + pid).encode("utf-8"), KEY_ID_ROUNDS).hex()[:12]
    return _key_ids[slot]


def text_or_none(value):
    return value.strip() or None if isinstance(value, str) else None


def codex_sign_in(home):
    """The ChatGPT sign-in in a Codex folder: {"key", "email", "expired"}, None without one, or UNREADABLE."""
    path = os.path.join(home, "auth.json")
    auth = read_json_file(path)
    if auth is None and os.path.exists(path):
        return UNREADABLE
    tokens = auth.get("tokens") if isinstance(auth, dict) else None
    if not isinstance(tokens, dict) or not text_or_none(tokens.get("access_token")):
        return None
    claims = jwt_claims(tokens.get("id_token") or "")
    claims = claims if isinstance(claims, dict) else {}
    auth_claims = claims.get("https://api.openai.com/auth")
    auth_claims = auth_claims if isinstance(auth_claims, dict) else {}
    email = claims.get("email") if isinstance(claims.get("email"), str) else None
    workspace = tokens.get("account_id") or auth_claims.get("chatgpt_account_id")
    user = auth_claims.get("chatgpt_user_id") or auth_claims.get("user_id") or claims.get("sub") or email
    expires = to_float((jwt_claims(tokens["access_token"]) or {}).get("exp"))
    return {"key": account_key("openai", workspace, user) if workspace or user else None, "email": email,
            "expired": bool(expires and expires < time.time()), "token": tokens["access_token"]}


def claude_sign_in(home):
    """The sign-in of a Claude Code config folder, as codex_sign_in. Doesn't touch the keychain."""
    path = claude_account_file(home)
    if read_json_file(path) is None and os.path.exists(path):
        return UNREADABLE
    account = read_claude_account(home)
    who = account.get("accountUuid") or account.get("emailAddress")
    creds = read_json_file(os.path.join(home, ".credentials.json"))
    oauth = creds.get("claudeAiOauth") if isinstance(creds, dict) else None
    oauth = oauth if isinstance(oauth, dict) else {}
    token = text_or_none(oauth.get("accessToken"))
    if not who and not token:
        return None
    # On a Mac the token in use is in the keychain, so this file's date says nothing.
    expires = None if IS_MAC else to_float(oauth.get("expiresAt"))
    return {"key": account_key("claude", who, account.get("organizationUuid")) if who else None,
            "email": text_or_none(account.get("emailAddress")),
            "expired": bool(expires and expires / 1000.0 < time.time()), "token": token}


# Provider id -> (primary folder, default folder name, sign-in reader, the CLI's folder variable).
ACCOUNT_FOLDERS = {
    "claude": (claude_config_dir, ".claude", claude_sign_in, "CLAUDE_CONFIG_DIR"),
    "openai": (codex_home, ".codex", codex_sign_in, "CODEX_HOME"),
}


def account_homes(pid, cfg=None):
    """Folders that may hold a sign-in of this provider, the primary one first: the CLI's own folder, the
    ones next to it in the home folder (~/.codex_2, ~/.claude-work) and those from `config add-folder`. Leaves
    out a folder next to it that leads elsewhere, itself or its sign-in file, and a further folder that can't be opened yet."""
    primary, name, _, _ = ACCOUNT_FOLDERS[pid]
    if cfg is None:
        cfg = read_json_file(CONFIG_PATH)
    folders = cfg.get("accountFolders") if isinstance(cfg, dict) else None
    listed = folders.get(pid) if isinstance(folders, dict) else None
    listed = [os.path.expanduser(p) for p in listed if isinstance(p, str) and p] if isinstance(listed, list) else []
    default = os.path.join(os.path.expanduser("~"), name)
    parent = os.path.realpath(os.path.dirname(default))

    def leads_elsewhere(home):
        for path in [home] + [os.path.join(home, file) for file in ("auth.json", ".claude.json", ".credentials.json")]:
            real = os.path.realpath(path)
            if not (api_cost.is_inside(real, [parent]) and os.path.relpath(real, parent).startswith(name)):
                return True
        return False

    siblings = [p for p in sorted(glob.glob(glob.escape(default) + "*"))
                if p != default and not BACKUP_FOLDER.search(os.path.basename(p)) and not leads_elsewhere(p)]
    homes = [primary()]
    seen = {os.path.realpath(homes[0])}
    for home in [default] + siblings + listed:
        if os.path.realpath(home) not in seen and os.path.isdir(home) and api_cost.can_open(home):
            seen.add(os.path.realpath(home))
            homes.append(home)
    return homes


def find_accounts(pid, cfg=None, remembered=None):
    """One entry per account, the primary first: {"home", "key", "email", "known"}. The primary is
    listed even when it isn't signed in; its key is None when its account isn't known. `known` is the
    account's own key, without the stand-in made from the folder. `homes` is every folder signed in to the
    account, `home` the one to use. `remembered`
    ({folder: sign-in}) stands in for a file that can't be read right now."""
    read = ACCOUNT_FOLDERS[pid][2]
    remembered = {} if remembered is None else remembered
    accounts, by_key = [], {}
    for home in account_homes(pid, cfg):
        try:
            info = read(home) if api_cost.can_open(home) else UNREADABLE
        except Exception as e:  # one broken folder mustn't hide the others
            log("%s: couldn't read the sign-in in %s: %s" % (pid, tilde(home), describe_error(e)))
            info = None
        unreadable = info is UNREADABLE
        if unreadable:
            info = remembered.get(home)
        else:
            remembered[home] = info
        if info is None and accounts:
            continue
        info = info or {}
        key = known = info.get("key")
        if key is None and accounts:
            key = account_key(pid, "folder", os.path.realpath(home))
        entry = {"home": home, "homes": [home], "key": key, "email": info.get("email"), "known": known,
                 "expired": info.get("expired", False), "token": info.get("token")}
        twin = by_key.get(key) if key else None
        if twin is not None:
            # The same account in two folders: use the one whose token still works.
            homes = twin["homes"] + [home]
            if twin["expired"] and not entry["expired"]:
                twin.update(entry)
            twin["homes"] = homes
            continue
        if key:
            by_key[key] = entry
        accounts.append(entry)
    return accounts


def _minimax_token(home=None):
    cfg = read_minimax_config(home)
    oauth = cfg.get("oauth") if isinstance(cfg.get("oauth"), dict) else {}
    return text_or_none(oauth.get("access_token")) or text_or_none(cfg.get("api_key"))


def _gemini_token(home=None):
    creds = read_json_file(os.path.join(home or gemini_dir(), "oauth_creds.json"))
    return text_or_none(creds.get("access_token")) if isinstance(creds, dict) else None


def _cursor_token(home=None):
    path = cursor_state_db(home)
    try:
        return read_cursor_auth(path).get("cursorAuth/accessToken") if os.path.exists(path) else None
    except sqlite3.Error:
        return None


# Providers that take further accounts only from the config, because nothing on disk points to them.
# Provider id -> reader of the first account's key. Copilot's may start `gh`, so its accounts are
# compared by the login GitHub returns.
NAMED_KEYS = {
    "copilot": None,
    "deepseek": read_deepseek_key,
    "opencode": read_opencode_key,
    "openrouter": read_openrouter_key,
    "tokenharbor": read_token_harbor_key,
    "zai": read_zai_key,
}
# Provider id -> reader of the token in a folder, or in the CLI's own one when called without.
ADDED_FOLDERS = {
    "bailian": lambda home=None: text_or_none(_bailian_credentials(home)[0].get("access_token")),
    "cursor": _cursor_token,
    "gemini": _gemini_token,
    "kimi": read_kimi_token,
    "minimax": _minimax_token,
}


def folder_login(pid, home=None):
    """Whose sign-in a CLI folder holds, when its files say so: a Gemini email or a Cursor user."""
    if pid == "gemini":
        creds = read_json_file(os.path.join(home or gemini_dir(), "oauth_creds.json"))
        return gemini_account(creds, home) if isinstance(creds, dict) else None
    if pid == "cursor":
        claims = jwt_claims(_cursor_token(home) or "")
        return text_or_none(claims.get("sub")) if isinstance(claims, dict) else None
    return None


def gh_active_user():
    """The github.com user `gh` is switched to, from its config file."""
    try:
        with open(gh_hosts_path(), "r", encoding="utf-8") as f:
            host = re.search(r"(?ms)^github\.com:\n(.*?)(?=^\S|\Z)", f.read())
    except OSError:
        return None
    user = re.search(r"(?m)^    user: *(\S+)", host.group(1)) if host else None
    return user.group(1) if user else None


def _copilot_sign_in():
    for var in ("GH_TOKEN", "GITHUB_TOKEN"):
        env = (os.environ.get(var) or "").strip()
        if env:
            return env
    return saved_api_key("copilot") or gh_active_user() or copilot_plugin_token()


def sign_in_mark(pid, home=None):
    """Something that changes when another account signs in where this provider's first account (or the one
    in `home`) is read from, or None when that can't be told. A login where the files name one, else
    the credential itself, which some CLIs also renew for the same account. Kept in memory only."""
    try:
        if pid == "copilot":
            return _copilot_sign_in()
        if pid in NAMED_KEYS:
            return NAMED_KEYS[pid]()
        if pid in ADDED_FOLDERS:
            token = ADDED_FOLDERS[pid](home)
            claims = jwt_claims(token or "")
            claims = claims if isinstance(claims, dict) else {}
            return (folder_login(pid, home) or text_or_none(claims.get("sub")) or text_or_none(claims.get("user_id"))
                    or token)
    except Exception as e:
        log("%s: couldn't check for another sign-in: %s" % (pid, describe_error(e)))
    return None


def named_keys(pid, cfg):
    """{name: key} saved with `config set-key <pid> --name <name>`."""
    keys = cfg.get("accountKeys") if isinstance(cfg, dict) else None
    keys = keys.get(pid) if isinstance(keys, dict) else None
    return {n: k.strip() for n, k in keys.items() if n and isinstance(k, str) and k.strip()} \
        if isinstance(keys, dict) else {}


def added_accounts(pid, cfg=None, remembered=None):
    """The accounts added in the config after the first one: {"key" (its account id), "was" (its id before
    2.5.49), "label", "where", "fetch" (arguments for the provider's fetch), "secret"}. A key or token
    that another account already uses is left out. `remembered` ({folder: last id}) is read and updated,
    so a database that is locked for a moment doesn't turn its account into another."""
    remembered = {} if remembered is None else remembered
    if cfg is None:
        cfg = read_json_file(CONFIG_PATH)
    found = []
    if pid in NAMED_KEYS:
        for name, key in named_keys(pid, cfg).items():
            found.append({"key": key_account_id(pid, key), "was": account_key(pid, "key", name.lower()), "label": name,
                          "where": 'saved key "%s"' % name, "fetch": {"key": key}, "secret": key})
        first = NAMED_KEYS[pid]
    elif pid in ADDED_FOLDERS:
        folders = cfg.get("accountFolders") if isinstance(cfg, dict) else None
        listed = folders.get(pid) if isinstance(folders, dict) else None
        for home in listed if isinstance(listed, list) else []:
            if not isinstance(home, str) or not home:
                continue
            home = os.path.expanduser(home)
            try:
                secret, login = ADDED_FOLDERS[pid](home), folder_login(pid, home)
            except Exception as e:  # one broken folder mustn't hide the others
                log("%s: couldn't read the sign-in in %s: %s" % (pid, tilde(home), describe_error(e)))
                continue
            folder_id = account_key(pid, "folder", os.path.realpath(home))
            if login:
                remembered[home] = account_key(pid, "login", login.lower())
            elif secret:
                remembered.pop(home, None)
            found.append({"key": remembered.get(home, folder_id), "was": folder_id,
                          "label": tilde(home), "where": tilde(home), "fetch": {"home": home}, "secret": secret})
        first = ADDED_FOLDERS[pid]
    if not found:
        return []
    try:
        used = {first()} if first else set()
    except Exception as e:
        log("%s: couldn't read the first account: %s" % (pid, describe_error(e)))
        used = set()
    accounts, ids = [], set()
    for account in found:
        if (account["secret"] and account["secret"] in used) or account["key"] in ids:
            continue
        used.add(account["secret"])
        ids.add(account["key"])
        accounts.append(account)
    return accounts


def hidden_accounts(pid, cfg=None):
    """The ids of the provider's accounts hidden with `config hide-account`: never checked, never served."""
    if cfg is None:
        cfg = read_json_file(CONFIG_PATH)
    hidden = cfg.get("hiddenAccounts") if isinstance(cfg, dict) else None
    ids = hidden.get(pid) if isinstance(hidden, dict) else None
    return {i for i in ids if isinstance(i, str)} if isinstance(ids, list) else set()


def list_accounts(pid, cfg, source=None):
    """Every account of a provider, for `detect --json`: {"id" (for hide-account), "accountId" (as in
    /v1/usage, when known), "name", "source", "kind", "expired", "hidden"}. `kind` is "first", "found" (a folder
    next to the first), "folder" or "key" (both added in the config). `source` is where the first one is."""
    hidden = hidden_accounts(pid, cfg)
    if pid in ACCOUNT_FOLDERS:
        listed = cfg.get("accountFolders") if isinstance(cfg.get("accountFolders"), dict) else {}
        listed = {os.path.realpath(os.path.expanduser(p)) for p in listed.get(pid) or [] if isinstance(p, str)}
        found = [{"id": a["key"] or FIRST_ID, "accountId": a["key"], "name": a["email"] or tilde(a["home"]),
                  "source": tilde(a["home"]), "expired": a["expired"],
                  "kind": "first" if i == 0 else "folder" if os.path.realpath(a["home"]) in listed else "found"}
                 for i, a in enumerate(find_accounts(pid, cfg)) if i or source]
    else:
        mark = NAMED_KEYS[pid]() if source and NAMED_KEYS.get(pid) else None
        found = [{"id": FIRST_ID, "accountId": key_account_id(pid, mark) if mark else None, "name": FIRST_ACCOUNT,
                  "source": source, "expired": False, "kind": "first"}] if source else []
        found += [{"id": a["key"], "accountId": a["key"], "name": a["label"], "source": a["where"], "expired": False,
                   "kind": "key" if pid in NAMED_KEYS else "folder"} for a in added_accounts(pid, cfg)]
    for account in found:
        account["hidden"] = account["id"] in hidden
    return found


def name_accounts(results, labels):
    """Give each of one provider's results its own `account`, from its label when it has no name."""
    used = set()
    for result, label in zip(results, labels):
        if result.get("status") == "not_signed_in":
            continue
        name = result.get("account") or label
        if name.strip().lower() in used:
            name = "%s (%s)" % (name, label)
        used.add(name.strip().lower())
        result["account"] = name


def same_account(provider, wanted):
    """Whether `wanted` (an email, an accountId, or part of the name) means this provider entry."""
    wanted, name = wanted.strip().lower(), str(provider.get("account") or "").strip().lower()
    return bool(wanted) and (wanted == str(provider.get("accountId") or "").lower() or wanted in name)


def pick_accounts(entries, wanted):
    """The entries `wanted` means: an exact name or id beats a part of one."""
    exact = [p for p in entries if wanted.strip().lower() in (str(p.get("account") or "").strip().lower(),
                                                              str(p.get("accountId") or "").lower())]
    return exact or [p for p in entries if same_account(p, wanted)]


# --------------------------------------------------------------------------
# History
# --------------------------------------------------------------------------

def history_path():
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
    return os.path.join(os.path.expanduser(base), "meterkat", "history.json")


def cost_ledger_path():
    return os.path.join(os.path.dirname(history_path()), "costs.json")


def epoch_seconds(iso):
    try:
        return datetime.strptime(iso, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()
    except (TypeError, ValueError):
        return None


def downsample(points, limit):
    """At most `limit` points: keeps the first and last, and the peak of each bucket between."""
    if len(points) <= limit:
        return points
    middle = points[1:-1]
    buckets = limit - 2
    size = len(middle) / float(buckets)
    result = [points[0]]
    for i in range(buckets):
        chunk = middle[int(i * size):int((i + 1) * size)]
        if chunk:
            result.append(max(chunk, key=lambda p: p[1]))
    result.append(points[-1])
    return result


class History:
    """Per-window usage points ({"provider|window": [[epoch, percent], ...]}) kept on disk.
    `owners` says whose a "provider|window" series is ({provider: accountId}): the first primary
    account seen. Any other account's are "provider#accountId|window"."""

    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.owners = {}
        self.series = self._load()
        self.last_seen = {}  # series key -> time of the latest reading, stored or not

    def _load(self):
        if not os.path.exists(self.path):
            return {}
        data = read_json_file(self.path)
        raw = data.get("series") if isinstance(data, dict) else None
        if not isinstance(raw, dict):
            log("history: ignoring unreadable %s" % self.path)
            return {}
        series = {}
        for key, points in raw.items():
            if not isinstance(points, list):
                continue
            clean = []
            for point in points:
                if isinstance(point, list) and len(point) == 2:
                    t, pct = to_float(point[0]), to_float(point[1])
                    if t is not None and pct is not None:
                        clean.append([int(t), pct])
            series[str(key)] = clean
        owners = data.get("owners")
        if isinstance(owners, dict):
            self.owners = {str(k): v for k, v in owners.items() if isinstance(v, str)}
        return series

    def _key(self, provider, window, account, primary):
        owner = self.owners.get(provider)
        if account is None and owner is not None:
            account = "unknown"  # never the owner's: it may be anyone's
        if account in (None, owner) or (owner is None and primary):
            return "%s|%s" % (provider, window)
        return "%s#%s|%s" % (provider, account, window)

    def adopt(self, provider, old, new):
        """Give the series kept under an account's `old` id to its `new` one, unless that has its own."""
        with self.lock:
            before, after = "%s#%s|" % (provider, old), "%s#%s|" % (provider, new)
            if old == new or any(key.startswith(after) for key in self.series):
                return
            for key in [key for key in self.series if key.startswith(before)]:
                self.series[after + key[len(before):]] = self.series.pop(key)

    def record(self, snapshot):
        """Append each ok window's percent when it changed or HISTORY_MIN_GAP passed; save once.
        A change also stores the last reading before it, so a flat stretch then a jump reads as
        that and not as a slow climb since the last stored point.
        Points are stamped with the provider's fetchedAt, so last good data
        re-served during an outage or 429 backoff is never recorded as new."""
        now = int(time.time())
        changed = False
        with self.lock:
            for provider, primary in with_primary(snapshot):
                fetched = epoch_seconds(provider.get("fetchedAt"))
                if provider.get("status") != "ok" or fetched is None:
                    continue
                t = int(fetched)
                account = provider.get("accountId")
                if primary and account and provider.get("id") not in self.owners:
                    self.owners[provider.get("id")] = account
                for w in provider.get("windows") or []:
                    pct = to_float(w.get("percent"))
                    if pct is None:
                        continue
                    key = self._key(provider.get("id"), w.get("id"), account, primary)
                    points = self.series.setdefault(key, [])
                    if points and t <= points[-1][0]:
                        continue
                    seen = self.last_seen.get(key)
                    self.last_seen[key] = t
                    if points:
                        last_t, last_pct = points[-1]
                        if last_pct == pct and t - last_t < HISTORY_MIN_GAP:
                            continue
                        if last_pct != pct and seen is not None and last_t < seen < t:
                            points.append([seen, last_pct])
                    points.append([t, pct])
                    changed = True
            if changed:
                self._prune(now)
                self._save()

    def _prune(self, now):
        cutoff = now - HISTORY_MAX_AGE
        for key in list(self.series):
            points = [p for p in self.series[key] if p[0] >= cutoff][-HISTORY_MAX_POINTS:]
            if points:
                self.series[key] = points
            else:
                del self.series[key]

    def _save(self):
        directory = os.path.dirname(self.path)
        tmp = self.path + ".tmp"
        try:
            os.makedirs(directory, exist_ok=True)
            os.chmod(directory, 0o700)
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w") as f:
                json.dump({"version": 1, "series": self.series, "owners": self.owners}, f, separators=(",", ":"))
            os.chmod(tmp, 0o600)
            os.replace(tmp, self.path)
        except OSError as e:
            log("history: cannot write %s: %s" % (self.path, e))

    def points(self, provider, window, since, account=None, primary=True):
        with self.lock:
            return [list(p) for p in self.series.get(self._key(provider, window, account, primary), [])
                    if p[0] >= since]


def with_primary(snapshot):
    """(provider entry, whether it's the provider's first account) for each entry of a snapshot. An entry
    says `primary: false` when it comes first only because the first account is hidden."""
    seen = set()
    for p in snapshot.get("providers") or []:
        yield p, p.get("id") not in seen and p.get("primary", True)
        seen.add(p.get("id"))


HISTORY_RESET_DROP = 5.0  # percent points: a fall this big between two readings is a reset


def _is_reset(before, after):
    return before > after and (after <= 0 or before - after >= HISTORY_RESET_DROP)


def without_dips(points, low_is_refill=False):
    """Time-ordered [epoch, percent] points without the falls that one later step takes back: the CLI
    switched to another account and back, or one bad reading. A refilled allowance is used up again in
    smaller steps, so only a step of at least half the fall, back to within HISTORY_RESET_DROP points
    of the percent before it, counts. Swift's and Kotlin's `withoutDips` have the same rule.
    `low_is_refill` keeps every fall to under HISTORY_RESET_DROP, where a refill's first reading lands:
    the rate guard would rather trip on one bad 0 than miss heavy use after a real refill."""
    out, i = [], 0
    while i < len(points):
        if out and _is_reset(out[-1][1], points[i][1]) and not (low_is_refill and points[i][1] < HISTORY_RESET_DROP):
            level, fall = out[-1][1], out[-1][1] - points[i][1]
            i = next((j for j in range(i + 1, len(points))
                      if abs(points[j][1] - level) < HISTORY_RESET_DROP
                      and (points[j][1] - points[j - 1][1]) * 2 >= fall), i)
        out.append(points[i])
        i += 1
    return out


def last_reset_index(points):
    """Index of the first point of the latest cycle in time-ordered [epoch, percent] points.
    A reset is a fall to 0 from above 0, or a fall of HISTORY_RESET_DROP points or more; a smaller
    fall (a provider's one- or two-point correction) is not. 0 when there is none."""
    start = 0
    for i in range(1, len(points)):
        if _is_reset(points[i - 1][1], points[i][1]):
            start = i
    return start


def recent_points(points, minutes, now):
    """The points of the last `minutes`, plus the one before them: the percent the span started at."""
    first = next((i for i, p in enumerate(points) if p[0] > now - minutes * 60), len(points))
    return points[max(first - 1, 0):]


def history_payload(history, snapshot, provider=None, window=None, recent_minutes=None):
    """GET /v1/history: the current cycle of every window in the snapshot, ending at now.
    `recent_minutes` adds `recent` to each series: that span without downsampling or dips.
    A provider's further accounts are in `accountSeries`, because older clients look a series up by
    provider and window alone and would mix the accounts."""
    now = int(time.time())
    series, account_series = [], []
    for p, primary in with_primary(snapshot):
        if provider and p.get("id") != provider:
            continue
        for w in p.get("windows") or []:
            if window and w.get("id") != window:
                continue
            resets, secs = w.get("resetsAt"), to_float(w.get("windowSeconds"))
            end = epoch_seconds(resets)
            since = end - secs if end is not None and secs else now - 86400
            points = history.points(p.get("id"), w.get("id"), since, p.get("accountId"), primary) if history else []
            pct = to_float(w.get("percent"))
            if p.get("status") == "ok" and not p.get("stale") and pct is not None:
                if points and points[-1][0] >= now:
                    points[-1] = [now, pct]
                else:
                    points.append([now, pct])
            if end is None and secs and secs > 0:
                # No reset time (an idle window): the 24 hours may hold several finished windows;
                # serve only the latest one.
                cycle = without_dips(points)
                since = cycle[last_reset_index(cycle)][0] if cycle else now
                points = [p for p in points if p[0] >= since]
            prediction = usage_prediction(w, points, now) if p.get("status") == "ok" and not p.get("stale") and pct is not None else None
            entry = {
                "provider": p.get("id"),
                "window": w.get("id"),
                "resetsAt": resets,
                "windowSeconds": w.get("windowSeconds"),
                "points": downsample(points, HISTORY_SERVED_POINTS),
                "prediction": prediction,
            }
            if p.get("account"):
                entry["account"] = p["account"]
            if recent_minutes is not None:
                # Dips go first: one that began before the span would hide the level it came from.
                entry["recent"] = recent_points(without_dips(points, low_is_refill=True), recent_minutes, now)
            (series if primary else account_series).append(entry)
    result = {"generatedAt": now_iso(), "series": series}
    if account_series:
        result["accountSeries"] = account_series
    return result


def usage_prediction(window, points, now):
    """Project usage from the last 5% of the window, with a cycle-average fallback.
    A provider can refill an allowance and leave the reset time alone. Both rates then count from
    the refill, whose time is returned as `cycleStartedAt`."""
    resets = epoch_seconds(window.get("resetsAt"))
    seconds = to_float(window.get("windowSeconds"))
    current = to_float(window.get("percent"))
    if resets is None or seconds is None or seconds <= 0 or current is None or resets <= now:
        return None
    start = resets - seconds
    span = seconds * 0.05
    cycle = without_dips(sorted((float(x), float(y)) for x, y in points if start <= x <= now))
    trend_start, refilled, base = max(start, now - span), None, 0.0
    first = last_reset_index(cycle)
    if first:
        # The refill came after the last reading before the fall. A refill can be partial, or go
        # unseen for hours, so what the first reading after it shows isn't counted as use.
        refilled = start = cycle[first - 1][0]
        base = cycle[first][1]
        cycle = cycle[first:]
    recent = [p for p in cycle if p[0] >= trend_start]
    use_trend = len(recent) >= 2 and recent[-1][0] - recent[0][0] >= span * 0.25
    if use_trend:
        mean_x = sum(x for x, _ in recent) / len(recent)
        mean_y = sum(y for _, y in recent) / len(recent)
        variance = sum((x - mean_x) ** 2 for x, _ in recent)
        rate = sum((x - mean_x) * (y - mean_y) for x, y in recent) / variance if variance else 0.0
        basis = "recent_trend"
    else:
        elapsed = now - start
        if elapsed <= 0:
            return None
        rate = (current - base) / elapsed
        basis = "window_average"
    rate = max(rate, 0.0)
    remaining = resets - now
    seconds_to_limit = (100.0 - current) / rate if current < 100 and rate > 0 else None
    runs_out = now + seconds_to_limit if seconds_to_limit is not None and seconds_to_limit < remaining else None
    return {
        "current": current,
        "ratePerHour": rate * 3600.0,
        "projectedAtReset": current + rate * remaining,
        "runsOutAt": normalize_time(runs_out) if runs_out is not None else None,
        "basis": basis,
        "trendMinutes": (min(span, now - refilled) if refilled is not None else span) / 60.0,
        "cycleStartedAt": normalize_time(refilled) if refilled is not None else None,
    }


# --------------------------------------------------------------------------
# Snapshot + cache
# --------------------------------------------------------------------------

PROVIDERS = [
    ("claude", "Claude", fetch_claude),
    ("openai", "ChatGPT", fetch_openai),
    ("opencode", "OpenCode Go", fetch_opencode),
    ("openrouter", "OpenRouter", fetch_openrouter),
    ("copilot", "GitHub Copilot", fetch_copilot),
    ("gemini", "Gemini CLI", fetch_gemini),
    ("cursor", "Cursor", fetch_cursor),
    ("zai", "Z.ai GLM", fetch_zai),
    ("kimi", "Moonshot Kimi", fetch_kimi),
    ("minimax", "MiniMax", fetch_minimax),
    ("bailian", "Alibaba Coding Plan", fetch_bailian_coding_plan),
    ("deepseek", "DeepSeek API", fetch_deepseek),
    ("tokenharbor", "Token Harbor", fetch_token_harbor),
    ("antigravity", "Antigravity", fetch_antigravity),
]
PROVIDER_IDS = [pid for pid, _, _ in PROVIDERS]


FETCHERS = {pid: fn for pid, _, fn in PROVIDERS}


class SignInChanged(ProviderError):
    """Another account signed in during a check, so neither this reading nor the last one is its."""

    def __init__(self):
        super().__init__(SIGN_IN_CHANGED, transient=True)


SIGN_IN_CHANGED = "The sign-in changed during the check; it will be read again shortly."


def computer_id():
    cfg = read_json_file(CONFIG_PATH)
    return str(cfg.get("companionId") or short_hostname()) if isinstance(cfg, dict) else short_hostname()


def disabled_providers(cfg=None):
    """Provider ids turned off with `meterkat config disable`. Re-reads config.json unless given one."""
    if cfg is None:
        cfg = read_json_file(CONFIG_PATH)
    ids = cfg.get("disabledProviders") if isinstance(cfg, dict) else None
    return {pid for pid in ids if pid in PROVIDER_IDS} if isinstance(ids, list) else set()


# --------------------------------------------------------------------------
# Detection: which providers this machine can track, without network calls
# --------------------------------------------------------------------------

def tilde(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path.startswith(home + os.sep) else path


def _env_hint(pid, *variables):
    """A hint for a key that's only in this shell, which the background service can't read."""
    var = next((v for v in variables if (os.environ.get(v) or "").strip()), None)
    if not var:
        return None
    return "$%s is set in this shell, but the background service can't read it. Save it as a key." % var


def _detect_claude():
    if IS_MAC:
        for service in claude_keychain_services():
            # Without -w this only checks that the item exists, so there's no Keychain prompt.
            if run_cmd(["security", "find-generic-password", "-s", service], timeout=5) is not None:
                return "macOS Keychain", None
    path = os.path.join(claude_config_dir(), ".credentials.json")
    creds = read_json_file(path)
    oauth = creds.get("claudeAiOauth") if isinstance(creds, dict) else None
    if isinstance(oauth, dict) and oauth.get("accessToken"):
        return tilde(path), None
    return None, "Run `claude` and log in."


def _detect_openai():
    path = os.path.join(codex_home(), "auth.json")
    auth = read_json_file(path)
    tokens = auth.get("tokens") if isinstance(auth, dict) else None
    if isinstance(tokens, dict) and tokens.get("access_token"):
        return tilde(path), None
    if isinstance(auth, dict) and auth.get("OPENAI_API_KEY"):
        return None, "Codex CLI uses an API key. Plan usage needs `codex login` with ChatGPT."
    return None, "Run `codex login` with ChatGPT."


def _detect_opencode():
    if opencode_saved_key("opencode-go", "opencode"):
        return "OpenCode (opencode auth login)", None
    return None, _env_hint("opencode", "OPENCODE_API_KEY") or "Run `opencode auth login` with an OpenCode Go key."


def _detect_openrouter():
    if saved_api_key("openrouter"):
        return "saved key", None
    if opencode_saved_key("openrouter"):
        return "OpenCode (opencode auth login)", None
    return None, _env_hint("openrouter", "OPENROUTER_API_KEY") or "Add an OpenRouter API key."


def _detect_copilot():
    source = github_token_source()
    if source:
        return source[0], None
    return None, _env_hint("copilot", "GH_TOKEN", "GITHUB_TOKEN") or "Run `gh auth login`, or add a GitHub token."


def _detect_gemini():
    path = os.path.join(gemini_dir(), "oauth_creds.json")
    creds = read_json_file(path)
    if isinstance(creds, dict) and creds.get("access_token"):
        return tilde(path), None
    return None, ("Run `gemini` and sign in with Google. On a Google One AI plan or the free tier, "
                  "use Antigravity CLI (`agy`) instead.")


def _detect_antigravity():
    # The sign-in is in the OS keyring, which the companion doesn't read; the CLI and its folder stand in.
    binary = antigravity_binary()
    if binary and os.path.isdir(antigravity_dir()):
        return "Antigravity CLI (%s)" % tilde(binary), None
    if binary:
        return None, "Run `agy` and sign in with Google."
    return None, "Install Antigravity CLI (`agy`) and sign in with Google."


def _detect_cursor():
    path = cursor_state_db()
    if os.path.exists(path):
        try:
            token = read_cursor_auth(path).get("cursorAuth/accessToken")
            if token and token.startswith(CURSOR_SEALED_PREFIX):
                return None, CURSOR_SEALED  # signed in, but nothing to poll with: don't offer to enable it
            if token:
                return "Cursor app", None
        except sqlite3.Error:
            pass
    return None, "Open Cursor and log in."


def _detect_zai():
    if saved_api_key("zai"):
        return "saved key", None
    if opencode_saved_key("zai-coding-plan", "zai", "zhipuai-coding-plan"):
        return "OpenCode (opencode auth login)", None
    return None, _env_hint("zai", "ZAI_API_KEY", "Z_AI_API_KEY") or "Add a Z.ai GLM Coding Plan key."


def _detect_kimi():
    path = kimi_credentials()[0]
    if path:
        return tilde(path), None
    return None, "Run `kimi` and sign in to Kimi Code."


def _detect_minimax():
    cfg = read_minimax_config()
    oauth = cfg.get("oauth") if isinstance(cfg.get("oauth"), dict) else {}
    if oauth.get("access_token") or cfg.get("api_key"):
        config_dir = os.path.expanduser(os.environ.get("MMX_CONFIG_DIR") or "~/.mmx")
        return tilde(os.path.join(config_dir, "config.json")), None
    return None, "Run `mmx auth login` to sign in to MiniMax."


def _detect_bailian_coding_plan():
    cfg, config_dir = _bailian_credentials()
    if cfg.get("access_token"):
        return tilde(os.path.join(config_dir, "config.json")), None
    return None, "Run `bl auth login --console` to sign in to Alibaba Model Studio."


DETECTORS = {
    "claude": _detect_claude,
    "openai": _detect_openai,
    "opencode": _detect_opencode,
    "openrouter": _detect_openrouter,
    "copilot": _detect_copilot,
    "gemini": _detect_gemini,
    "cursor": _detect_cursor,
    "zai": _detect_zai,
    "kimi": _detect_kimi,
    "minimax": _detect_minimax,
    "bailian": _detect_bailian_coding_plan,
    "deepseek": lambda: ("saved key", None) if saved_api_key("deepseek") else (None, _env_hint("deepseek", "DEEPSEEK_API_KEY") or "Add a DeepSeek API key."),
    "tokenharbor": lambda: ("saved key", None) if saved_api_key("tokenharbor") else (None, _env_hint("tokenharbor", "TOKEN_HARBOR_API_KEY") or "Add a Token Harbor API key."),
    "antigravity": _detect_antigravity,
}


def detect_providers(cfg):
    """For each provider: whether the service can find credentials (`source` says where), a `hint`
    when it can't, whether it's enabled, and whether it takes a key from `config set-key`. Reads
    local files only; never prints or returns a secret."""
    disabled = disabled_providers(cfg)
    result = []
    for pid, name, _ in PROVIDERS:
        try:
            source, hint = DETECTORS[pid]()
            if pid in ACCOUNT_FOLDERS:
                others = [tilde(a["home"]) for a in find_accounts(pid, cfg)[1:]]
            else:
                others = [a["where"] for a in added_accounts(pid, cfg)]
            accounts = list_accounts(pid, cfg, source)
            if others:
                source, hint = ", ".join(([source] if source else []) + others), None
        except Exception as e:  # one unreadable file mustn't hide the rest
            accounts, source, hint = [], None, "Couldn't check: %s" % (e if isinstance(e, OSError) else describe_error(e))
        result.append({
            "id": pid,
            "name": name,
            "found": bool(source),
            "source": source,
            "hint": hint,
            "enabled": pid not in disabled,
            "accounts": accounts,
            "addsAccounts": "key" if pid in NAMED_KEYS else
                            "folder" if pid in ACCOUNT_FOLDERS or pid in ADDED_FOLDERS else None,
            "takesKey": pid in API_KEY_KEYS,
            "savedKey": bool(cfg.get(API_KEY_KEYS[pid])) if pid in API_KEY_KEYS else False,
        })
    return result


def cmd_detect(args, cfg):
    providers = detect_providers(cfg)
    if args.json:
        print(json.dumps({"version": VERSION, "providers": providers}, indent=2))
        return 0
    for p in providers:
        state = "" if p["enabled"] else " (disabled)"
        if p["found"]:
            print("  found    %-15s %s%s" % (p["name"], p["source"], state))
        else:
            print("  missing  %-15s %s%s" % (p["name"], p["hint"], state))
    return 0


def without_providers(snapshot, disabled):
    if not disabled:
        return snapshot
    return dict(snapshot, providers=[p for p in snapshot.get("providers") or [] if p.get("id") not in disabled])


EXPIRED_TOKEN_ERRORS = (CLAUDE_EXPIRED, OPENAI_EXPIRED, GEMINI_EXPIRED, CURSOR_EXPIRED)


def reset_pending(snapshot, now):
    """True while a window's reset time passed in the last RESET_CATCHUP_SECONDS, so the
    snapshot still shows the old cycle (providers can lag their own reset by a minute or more)."""
    return any(now - RESET_CATCHUP_SECONDS <= t <= now for t in _reset_times(snapshot))


def next_reset(snapshot, now):
    """Epoch of the soonest reset still ahead, or None."""
    return min((t for t in _reset_times(snapshot) if t > now), default=None)


def _reset_times(snapshot):
    for provider in (snapshot or {}).get("providers") or []:
        if provider.get("status") != "ok" or provider.get("stale"):
            continue
        for w in provider.get("windows") or []:
            t = epoch_seconds(w.get("resetsAt"))
            if t is not None:
                yield t


class Poller:
    """Fetches snapshots, caches them, and shields the provider APIs."""

    def __init__(self, cache_seconds=DEFAULT_CACHE_SECONDS, history=None):
        self.cache_seconds = max(0, cache_seconds)
        self.history = history  # records every snapshot built, if set
        self.lock = threading.Lock()          # guards snapshot + snapshot_time
        self.updated = threading.Condition(self.lock)  # notified when a new snapshot is stored
        self.refresh_lock = threading.Lock()  # one provider fetch at a time
        self.state_lock = threading.Lock()    # guards refreshing
        self.refreshing = False
        self.poll_seconds = 0  # set by start_polling; /health reports it for `meterkat watch`
        self.snapshot = None
        self.snapshot_time = 0.0
        # The next three are kept per account: under the provider id for the primary one, else "id#accountId".
        self.last_good = {}   # -> (monotonic time, result)
        self.backoff_until = {}  # -> monotonic time
        self.backoff_message = {}  # -> what to report during its backoff, when it isn't a rate limit
        self.cost_cache = {}
        self.cost_cache_time = 0.0
        self.cost_scanning = False  # guarded by state_lock
        self.cost_files = {}  # parsed log files, kept between scans
        self.sign_ins = {}  # provider id -> {folder: last sign-in read from it}
        self.marks = {}  # slot -> sign_in_mark (or the account's key) its readings belong to

    def _jobs(self, active):
        """[(provider id, name, fetch, slot, account)] with one job per account. `account` is None for a
        provider that has only ever one."""
        jobs = []
        for provider in active:
            pid = provider[0]
            every = self._provider_jobs(*provider)
            hidden = hidden_accounts(pid)
            shown = [job for job in every if (job[4] or {}).get("key") not in hidden
                     and not (job[3] == pid and FIRST_ID in hidden)] if hidden else every
            if shown and shown[0][3] != pid:
                shown = [job[:4] + (dict(job[4], primary=False),) for job in shown]
            jobs += shown
        return jobs

    def _provider_jobs(self, pid, name, fn):
        if fn not in (fetch_claude, fetch_openai):
            try:
                return self._added_jobs(pid, name, fn)
            except Exception as e:  # one provider's config mustn't break the others
                log("%s: couldn't list its accounts: %s" % (pid, describe_error(e)))
                return [(pid, name, fn, pid, None)]
        try:
            accounts = find_accounts(pid, remembered=self.sign_ins.setdefault(pid, {}))
        except Exception as e:
            log("%s: couldn't look for more accounts: %s" % (pid, describe_error(e)))
            return [(pid, name, fn, pid, None)]
        jobs = []
        for i, account in enumerate(accounts):
            slot = pid if i == 0 else "%s#%s" % (pid, account["key"])
            self._forget_others(slot, account["known"] or account["token"])
            jobs.append((pid, name, functools.partial(self._fetch_signed_in, pid, fn, account), slot, account))
        return jobs

    def _forget_others(self, slot, mark):
        """Drop a slot's last good reading and back-off when another account has signed in there."""
        if mark is None:
            return
        if self.marks.get(slot, mark) != mark:
            for state in (self.last_good, self.backoff_until, self.backoff_message):
                state.pop(slot, None)
        self.marks[slot] = mark

    def _added_jobs(self, pid, name, fn):
        """The jobs of a provider whose further accounts come from the config."""
        try:
            added = added_accounts(pid, remembered=self.sign_ins.setdefault(pid, {}))
        except Exception as e:
            log("%s: couldn't read the added accounts: %s" % (pid, describe_error(e)))
            added = []
        if fn is not FETCHERS.get(pid):
            return [(pid, name, fn, pid, None)]
        mark = sign_in_mark(pid)
        self._forget_others(pid, mark)
        # A key says whose account it is. A folder's sign-in may not, so without a second account it gets no
        # id and keeps its place in the history.
        first = {"key": key_account_id(pid, mark) if mark and pid in NAMED_KEYS and pid != "copilot" else None,
                 "label": FIRST_ACCOUNT if added else None, "added": False, "home": None}
        jobs = [(pid, name, functools.partial(self._fetch_unchanged, pid, fn, mark, None), pid, first)]
        for account in added:
            if self.history is not None:
                self.history.adopt(pid, account["was"], account["key"])
            slot, home = "%s#%s" % (pid, account["key"]), account["fetch"].get("home")
            fetch = functools.partial(fn, **account["fetch"])
            if home:
                mark = sign_in_mark(pid, home)
                self._forget_others(slot, mark)
                fetch = functools.partial(self._fetch_unchanged, pid, fetch, mark, home)
            jobs.append((pid, name, fetch, slot, dict(account, added=True, home=home)))
        return jobs

    @staticmethod
    def _fetch_unchanged(pid, fetch, mark, home):
        """The usage, unless the sign-in changed during the check: it could be either account's."""
        result = fetch()
        if mark is not None and sign_in_mark(pid, home) not in (mark, None):
            raise SignInChanged()
        return result

    @staticmethod
    def _fetch_signed_in(pid, fn, account):
        """One account's usage. A reading taken while another account signed in to its folder is thrown
        away: it could be either one's."""
        primary, _, sign_in, _ = ACCOUNT_FOLDERS[pid]
        if not api_cost.can_open(account["home"]):
            raise ProviderError("Meterkat can't open %s. If this computer asks for permission, answer it."
                                % tilde(account["home"]), transient=True)
        result = fn() if account["home"] == primary() else fn(account["home"])
        now = sign_in(account["home"])
        if now is UNREADABLE:
            raise ProviderError(SIGN_IN_CHANGED, transient=True)
        changed = (now or {}).get("key") != account["known"]
        if not changed and account["known"] is None and account["token"]:
            changed = (now or {}).get("token") != account["token"]
        if changed:
            raise SignInChanged()
        return result

    def _fetch_account(self, pid, name, fn, slot, account):
        # A copy: the original is kept as the slot's last good reading.
        result = dict(self._fetch_one(pid, name, fn, slot))
        result["account"] = text_or_none(result.get("account"))
        if account is None:
            return result
        if "added" in account:
            if result.get("status") == "not_signed_in":
                return result
            if account["key"]:
                result["accountId"] = account["key"]
            elif result.get("account"):
                result["accountId"] = account_key(pid, "login", result["account"].lower())
            if not result.get("account"):
                # The apps join accounts by name. This one's name is only a label, which another computer
                # can use for another account, so say which account it is.
                if account["home"] or (account["label"] and pid in ADDED_FOLDERS):
                    result["accountIdentity"] = account_key(pid, "computer", computer_id(), account["home"] or "")
                elif account["key"]:
                    result["accountIdentity"] = account["key"]
            if account["added"] and result.get("error"):
                result["error"] += " (%s)" % account["where"]
            return result
        if account["key"] and result.get("status") != "not_signed_in":
            result["accountId"] = account["key"]
            result["account"] = result.get("account") or account["email"]
        if result.get("error") and account["home"] != ACCOUNT_FOLDERS[pid][0]():
            command = "claude" if pid == "claude" else "codex"
            _, default, _, variable = ACCOUNT_FOLDERS[pid]
            # Claude Code keeps the usual folder's sign-in elsewhere once the variable names that folder.
            usual = account["home"] == os.path.join(os.path.expanduser("~"), default)
            if IS_WINDOWS:  # its shells have no `VAR=value command`
                result["error"] += (" Unset %s first." % variable if usual
                                    else " Set %s=%s first." % (variable, tilde(account["home"])))
            else:
                setting = "env -u " + variable if usual else "%s=%s" % (variable, tilde(account["home"]))
                result["error"] = result["error"].replace("`" + command, "`%s %s" % (setting, command))
        return result

    def _fetch_one(self, pid, name, fn, slot=None):
        slot = slot or pid
        before = self.last_good.get(slot)
        result = self._fetch_result(pid, name, fn, slot)
        if before and self.marks.get(slot) and result.get("status") == "ok" and not result.get("account"):
            result["account"] = before[1].get("account")
        # Keep the account on failures so the phone still matches this
        # machine to the same login on other computers.
        good = self.last_good.get(slot)
        if not result.get("account") and result.get("status") != "not_signed_in" and good:
            result = dict(result, account=good[1].get("account"))
        return result

    def _fetch_result(self, pid, name, fn, slot=None):
        slot = slot or pid
        now = time.monotonic()
        if self.backoff_until.get(slot, 0) > now:
            good = self.last_good.get(slot)
            if good and now - good[0] < LAST_GOOD_MAX_AGE:
                return without_expired_resets(good[1])
            return provider_result(pid, name, status="error",
                                   error=self.backoff_message.get(slot) or "Rate limited by provider; retrying shortly.")
        try:
            result = fn()
        except ProviderError as e:
            if e.rate_limited:
                self.backoff_until[slot] = now + max(e.retry_after or 0, 120)
                if e.fallback_message:
                    self.backoff_message[slot] = e.fallback_message
                else:
                    self.backoff_message.pop(slot, None)
            if isinstance(e, SignInChanged):
                self.last_good.pop(slot, None)
            good = self.last_good.get(slot)
            if e.transient and good and now - good[0] < LAST_GOOD_MAX_AGE:
                log("%s: %s (serving last good data)" % (slot, e))
                return without_expired_resets(good[1])
            log("%s: %s" % (slot, e))
            if e.transient and e.fallback_status:
                return provider_result(pid, name, status=e.fallback_status, fetched=False,
                                       error=hide_credentials(e.fallback_message or str(e)))
            return provider_result(pid, name, status=e.status, error=hide_credentials(str(e)))
        except Exception as e:  # never let one provider break the snapshot
            log("%s: unexpected error: %s" % (slot, describe_error(e)))
            return provider_result(pid, name, status="error", error="Companion error: %s" % type(e).__name__)
        if result.get("status") == "ok":
            self.last_good[slot] = (now, result)
        elif result.get("error") in EXPIRED_TOKEN_ERRORS:
            # CLIs renew their token only when next used, so an idle one expires
            # while it still works. Keep the last limits, marked stale; their
            # old fetchedAt keeps them out of the history.
            good = self.last_good.get(slot)
            if good and now - good[0] < EXPIRED_LAST_GOOD_MAX_AGE:
                return dict(without_expired_resets(good[1]), stale=True, error=result["error"])
        return result

    @staticmethod
    def _name_all(providers, jobs):
        """The results with a name on each account of a provider that has several, and without an added
        account that turned out to be the same login as one before it."""
        kept, groups = [], {}
        for result, job in zip(providers, jobs):
            account = job[4]
            if account is not None and account.get("label", True):
                group = groups.setdefault(job[0], [])
                login = str(result.get("account") or "").strip().lower()
                if account.get("added") and login and login in [str(r.get("account") or "").strip().lower()
                                                                for r, _ in group]:
                    continue
                group.append((result, account["label"] if "label" in account else tilde(account["home"])))
            kept.append(result)
        for group in groups.values():
            if len(group) > 1:
                name_accounts([result for result, _ in group], [label for _, label in group])
        return kept

    def _cost_accounts(self, providers):
        """Whose logs to read, for api_cost.estimates: every account with a folder, hidden ones too, so that
        what they used isn't added to another's."""
        accounts = {}
        for pid in ACCOUNT_FOLDERS:
            resets = {}
            for p in providers:
                window = next((w for w in p.get("windows") or [] if w.get("id") == "weekly"), {})
                # An unused window's reset moves along with the clock.
                if p.get("id") == pid and p.get("accountId") and to_float(window.get("percent")):
                    resets[p["accountId"]] = epoch_seconds(window.get("resetsAt"))
            try:
                found = find_accounts(pid, remembered=dict(self.sign_ins.get(pid) or {}))
            except Exception as e:
                log("%s: couldn't look for more accounts: %s" % (pid, describe_error(e)))
                found = []
            accounts[pid] = [{"key": a["key"], "homes": a["homes"], "reset": resets.get(a["key"])} for a in found]
        return accounts

    @staticmethod
    def _cost_of(estimate, provider, primary):
        """The API cost to serve with an entry. An account that signed in since the scan has none yet, unless
        the scan didn't know whose the first one's is."""
        pid = provider.get("id")
        slot, first = "%s#%s" % (pid, provider.get("accountId")), estimate.get(pid)
        if slot in estimate:
            return estimate[slot]
        known = any(cost is first for name, cost in estimate.items() if name.startswith("%s#" % pid))
        return first if primary and not (known and provider.get("accountId")) else None

    def scan_costs_in_background(self, providers=()):
        """Reading the CLIs' logs takes minutes on a busy machine, so it never holds up
        plan usage: snapshots carry the last estimate, and a finished scan patches the
        current snapshot. `providers` are the entries just fetched."""
        if self.cost_cache_time and time.monotonic() - self.cost_cache_time < COST_SCAN_SECONDS:
            return
        with self.state_lock:
            if self.cost_scanning:
                return
            self.cost_scanning = True

        def run():
            try:
                estimate = api_cost.estimates(ledger_path=cost_ledger_path(), caches=self.cost_files,
                                              accounts=self._cost_accounts(providers))
                with self.lock:
                    self.cost_cache = estimate
                    self.cost_cache_time = time.monotonic()
                    if self.snapshot is not None:
                        # A copy: handlers may be serializing the old one.
                        self.snapshot = dict(self.snapshot, providers=[
                            dict(p, apiCost=cost) if cost else {k: v for k, v in p.items() if k != "apiCost"}
                            for p, cost in [(p, self._cost_of(estimate, p, primary))
                                            for p, primary in with_primary(self.snapshot)]])
            except Exception as e:  # local logs must never break plan usage
                log("api cost: scan failed: %s" % describe_error(e))
                with self.lock:
                    self.cost_cache_time = time.monotonic()  # retry after the usual wait
            finally:
                with self.state_lock:
                    self.cost_scanning = False

        try:
            threading.Thread(target=run, name="cost-scan", daemon=True).start()
        except RuntimeError:
            with self.state_lock:
                self.cost_scanning = False

    def build(self):
        # Re-read config.json each time so `meterkat config disable/enable` applies without a restart.
        disabled = disabled_providers()
        active = [p for p in PROVIDERS if p[0] not in disabled]
        jobs = self._jobs(active)
        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(jobs))) as pool:
            providers = [f.result() for f in [pool.submit(self._fetch_account, *job) for job in jobs]]
        # A folder left behind after signing out isn't an account; only the primary one says "not signed in".
        kept = [(p, job) for p, job in zip(providers, jobs) if job[3] == job[0] or p.get("status") != "not_signed_in"]
        providers, jobs = [p for p, _ in kept], [job for _, job in kept]
        for provider, job in zip(providers, jobs):
            if job[4] and job[4].get("primary") is False:
                provider["primary"] = False
        providers = self._name_all(providers, jobs)
        self.scan_costs_in_background(providers)
        for provider, primary in with_primary({"providers": providers}):
            provider.setdefault("stale", False)
            estimate = self._cost_of(self.cost_cache, provider, primary)
            if estimate:
                provider["apiCost"] = estimate
        snapshot = {
            "generatedAt": now_iso(),
            "host": short_hostname(),
            "companionVersion": VERSION,
            "providers": providers,
        }
        if self.history is not None:
            try:
                self.history.record(snapshot)
            except Exception as e:  # history must never break the snapshot
                log("history: record failed: %s" % describe_error(e))
        return snapshot

    def get(self, force=False):
        """Returns the cached snapshot. A stale one is served immediately
        while a background refresh runs, so clients (the phone tries its LAN
        route with a short timeout) never wait on a slow provider. Only the
        very first fetch and ?refresh=1 block."""
        if not force:
            with self.lock:
                if self.snapshot is not None:
                    age = time.monotonic() - self.snapshot_time
                    if age >= self.cache_seconds:
                        self.refresh_in_background()
                    elif age >= RESET_RETRY_SECONDS and reset_pending(self.snapshot, time.time()):
                        self.refresh_in_background(RESET_RETRY_SECONDS)
                    return self.snapshot
        return self._refresh(min_age=MIN_REFRESH_SECONDS if force else self.cache_seconds)

    def refresh_in_background(self, min_age=None):
        min_age = self.cache_seconds if min_age is None else min_age
        with self.state_lock:
            if self.refreshing:
                return
            self.refreshing = True

        def run():
            try:
                self._refresh(min_age=min_age)
            finally:
                with self.state_lock:
                    self.refreshing = False

        threading.Thread(target=run, name="snapshot-refresh", daemon=True).start()

    def start_polling(self, interval):
        """Refresh every `interval` seconds even with no clients, so the history keeps growing."""
        if interval <= 0:
            return
        self.poll_seconds = interval
        # Skip a round when a client just refreshed; never hit providers more than every 15 s.
        min_age = max(MIN_REFRESH_SECONDS, min(interval, self.cache_seconds))

        def run():
            while True:
                time.sleep(self._poll_delay(interval))
                try:
                    with self.lock:
                        catching_up = reset_pending(self.snapshot, time.time())
                    self._refresh(min_age=RESET_RETRY_SECONDS if catching_up else min_age)
                except Exception as e:
                    log("poll failed: %s" % describe_error(e))

        threading.Thread(target=run, name="snapshot-poll", daemon=True).start()

    def _poll_delay(self, interval):
        """`interval`, but wake just after the next reset, and every RESET_RETRY_SECONDS
        until the providers report the new cycle."""
        now = time.time()
        with self.lock:
            snapshot = self.snapshot
        if reset_pending(snapshot, now):
            return min(interval, RESET_RETRY_SECONDS)
        upcoming = next_reset(snapshot, now)
        if upcoming is not None and upcoming - now < interval:
            return max(1.0, upcoming - now + 2)
        return interval

    def _refresh(self, min_age):
        with self.refresh_lock:
            # Another caller may have refreshed while we waited for the lock.
            with self.lock:
                if self.snapshot is not None and time.monotonic() - self.snapshot_time < min_age:
                    return self.snapshot
            snapshot = self.build()
            with self.lock:
                self.snapshot = snapshot
                self.snapshot_time = time.monotonic()
                self.updated.notify_all()
            return snapshot

    def wait_newer(self, since, timeout):
        """Returns the cached snapshot once its generatedAt differs from
        `since`, or the current one after `timeout` seconds. Never starts a
        provider fetch, so watchers ride on the background poll."""
        deadline = time.monotonic() + max(0.0, timeout)
        with self.lock:
            while self.snapshot is None or self.snapshot.get("generatedAt") == since:
                left = deadline - time.monotonic()
                if left <= 0:
                    break
                self.updated.wait(left)
            snapshot = self.snapshot
        return snapshot if snapshot is not None else self.get()


# --------------------------------------------------------------------------
# Config
# --------------------------------------------------------------------------

def import_old_config():
    """Copies the `aiusage` install's config folder here, once: it keeps the token, saved keys and
    disabled providers. A marker in the old folder stops a later import of its outdated token."""
    marker = os.path.join(OLD_CONFIG_DIR, OLD_CONFIG_MARKER)
    if not os.path.isdir(OLD_CONFIG_DIR) or os.path.exists(marker):
        return
    if not os.path.exists(CONFIG_PATH):
        shutil.copytree(OLD_CONFIG_DIR, CONFIG_DIR, dirs_exist_ok=True)
    try:
        with open(marker, "w"):
            pass
    except OSError as e:
        log("can't mark %s as imported: %s" % (OLD_CONFIG_DIR, e))


def load_config():
    if not IS_WINDOWS:
        import_old_config()
    cfg = read_json_file(CONFIG_PATH)
    if not isinstance(cfg, dict):
        if os.path.exists(CONFIG_PATH):
            # Never replace a hand-edited file: that would drop the token and overrides.
            sys.exit("meterkat: %s is not a readable JSON object; fix it or delete it for a new token."
                     % CONFIG_PATH)
        cfg = {}
    changed = False
    if not cfg.get("token"):
        cfg["token"] = secrets.token_urlsafe(24)
        changed = True
    if not isinstance(cfg.get("port"), int):
        cfg["port"] = DEFAULT_PORT
        changed = True
    if not cfg.get("companionId"):
        cfg["companionId"] = secrets.token_hex(6)  # stable name for Home Assistant and discovery
        changed = True
    if changed:
        save_config(cfg)
    if not cfg.get("localKey"):
        try:
            # Never leaves this machine; see is_local_request().
            save_config(dict(cfg, localKey=secrets.token_urlsafe(24)))
            cfg["localKey"] = devices.read_config(CONFIG_PATH).get("localKey")
        except OSError as e:
            log("can't save a local key: %s" % e)  # a read-only config from before 2.5.36 still works
    return cfg


def save_config(cfg, changing=()):
    os.makedirs(CONFIG_DIR, exist_ok=True)
    try:
        os.chmod(CONFIG_DIR, 0o700)
    except OSError:
        pass
    # The running service adds paired devices to this file, and another command may have changed
    # the token since `cfg` was read; keep both. `changing` names the kept keys this command sets.
    with devices.file_lock(CONFIG_PATH):
        devices.write_config(CONFIG_PATH, devices.keep_disk_keys(CONFIG_PATH, cfg, changing))


# --------------------------------------------------------------------------
# Terminal output
# --------------------------------------------------------------------------

BOLD, DIM, RED, GREEN, YELLOW, CYAN = 1, 2, 31, 32, 33, 36


def use_color():
    return sys.stdout.isatty() and not os.environ.get("NO_COLOR") and os.environ.get("TERM") != "dumb"


def paint(text, *codes):
    """`text` in ANSI styles when stdout is a color terminal, unchanged otherwise."""
    if not codes or not use_color():
        return text
    return "\033[%sm%s\033[0m" % (";".join(str(c) for c in codes), text)


def fit(text, width):
    return text if len(text) <= width else text[:max(width - 1, 0)] + "\u2026"


# --------------------------------------------------------------------------
# Pairing
# --------------------------------------------------------------------------

def tailscale_binary():
    found = shutil.which("tailscale")
    if found:
        return found
    app = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
    return app if os.path.exists(app) else None


def tailscale_hosts():
    """Return (ipv4 list, MagicDNS name or None)."""
    ts = tailscale_binary()
    ips = []
    dns = None
    out = run_cmd([ts, "ip", "-4"], timeout=5) if ts else None
    if out:
        ips = [line.strip() for line in out.splitlines() if re.fullmatch(r"\d+\.\d+\.\d+\.\d+", line.strip())]
    out = run_cmd([ts, "status", "--json"], timeout=5) if ts else None
    if out:
        try:
            status = json.loads(out)
            self_node = status.get("Self") or {}
            dns = (self_node.get("DNSName") or "").rstrip(".") or None
            if not ips:
                ips = [ip for ip in self_node.get("TailscaleIPs") or [] if ":" not in ip]
        except Exception:
            pass
    if not ips:
        # The Mac App Store build's bundled CLI refuses to run outside an
        # interactive session (e.g. under launchd), but the tailnet address
        # is still on an interface.
        ips = [ip for ip in interface_ipv4s() if _is_tailscale_ip(ip)]
    return ips, dns


def _is_tailscale_ip(ip):
    try:
        a, b = [int(x) for x in ip.split(".")[:2]]
        return a == 100 and 64 <= b <= 127
    except Exception:
        return False


def interface_ipv4s():
    """Every IPv4 address configured on this machine's interfaces."""
    out = run_cmd(["ip", "-4", "-o", "addr", "show"]) if not IS_MAC else None
    if not out:
        out = run_cmd([shutil.which("ifconfig") or "/sbin/ifconfig"])
    return re.findall(r"inet (?:addr:)?(\d+\.\d+\.\d+\.\d+)", out or "")


def lan_ipv4s():
    ips = []
    # Default-route interface first; 10/8 is often routed through a VPN.
    for target in (("8.8.8.8", 80), ("10.255.255.255", 1)):
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(target)
            ips.append(s.getsockname()[0])
            s.close()
        except Exception:
            pass
    ips += interface_ipv4s()
    result = []
    for ip in ips:
        # Public addresses are not LAN: the token would cross the internet in plain HTTP.
        if ip.startswith("127.") or ip.startswith("169.254.") or ip == "0.0.0.0" or _address_kind(ip) != "local":
            continue
        if ip not in result:
            result.append(ip)
    return result


def _address_kind(host):
    """'remote' for Tailscale and public addresses, 'local' for LAN ones (like the app's isRemoteAddress)."""
    host = host.lower()
    if host.endswith(".ts.net") or _is_tailscale_ip(host):
        return "remote"
    if host.endswith(".local") or "." not in host:
        return "local"
    try:
        return "local" if ipaddress.ip_address(host).is_private else "remote"
    except ValueError:
        return "remote"


def normalize_base_url(raw):
    """Add http:// when there is no scheme and strip trailing slashes (like CompanionConfig)."""
    if not isinstance(raw, str) or not raw.strip():
        return None
    value = raw.strip()
    if "://" not in value:
        value = "http://" + value
    return value.rstrip("/")


def mask_token(token):
    return "%s...%s" % (token[:4], token[-4:]) if len(token) > 12 else "****"


def pairing_link(code, local=None, remote=None, name=None):
    """`name` (this machine's hostname) becomes the client's name in the app."""
    parts = ["%s=%s" % (key, urllib.parse.quote(value, safe=""))
             for key, value in (("local", local), ("remote", remote), ("name", name)) if value]
    parts.append("code=" + urllib.parse.quote(code, safe=""))
    return "meterkat://pair?" + "&".join(parts)


CANDIDATES_TTL = 30
_candidates_cache = {}  # (port, bind_host) -> (monotonic time, candidates)
PAIRING_CODE_TTL = 300


class PairingCodes:
    """Short-lived, single-use bootstrap codes held only in companion memory.

    A code has a role: "viewer" (the default) or "owner" (`meterkat pair --owner`)."""
    def __init__(self):
        self._codes = {}
        self._lock = threading.Lock()

    def issue(self, token, role="viewer", issuer=None):
        """`issuer` is the id of the owner device that asked for the code, None for this machine."""
        code = secrets.token_urlsafe(24)
        with self._lock:
            now = time.monotonic()
            self._codes = {key: value for key, value in self._codes.items() if value[0] > now}
            self._codes[code] = (now + PAIRING_CODE_TTL, token, role, issuer)
        return code

    def peek_role(self, code):
        """The role a live code would grant, without using it up; None when it's unknown or expired."""
        with self._lock:
            entry = self._codes.get(code)
            if entry and entry[0] > time.monotonic():
                return entry[2]
        return None

    def issuer(self, code):
        with self._lock:
            entry = self._codes.get(code)
            return entry[3] if entry else None

    def cancel_unless(self, code, token, device_exists):
        """Drops the code when the shared token changed since, or the owner who made it was revoked."""
        with self._lock:
            entry = self._codes.get(code)
            if entry and (entry[1] != token or (entry[3] and not device_exists(entry[3]))):
                del self._codes[code]

    def redeem_with_role(self, code):
        """Uses the code up: (shared token, role), or None."""
        with self._lock:
            entry = self._codes.pop(code, None)
            if entry and entry[0] > time.monotonic():
                return entry[1], entry[2]
        return None

    def redeem(self, code):
        redeemed = self.redeem_with_role(code)
        return redeemed[0] if redeemed else None


def wsl_network_mode():
    if not sys.platform.startswith("linux") or "microsoft" not in platform.release().lower():
        return None
    return (run_cmd(["wslinfo", "--networking-mode"], timeout=2) or "").strip().lower() or "unknown"


def pairing_candidates(port, bind_host="0.0.0.0"):
    """Addresses the phone may reach us on, Tailscale first: [{label, kind, url}]."""
    cached = _candidates_cache.get((port, bind_host))
    if cached and time.monotonic() - cached[0] < CANDIDATES_TTL:
        return cached[1]
    wsl_mode = wsl_network_mode()
    cands = []  # (label, kind, host)
    if bind_host not in ("0.0.0.0", "", "::"):
        kind = _address_kind(bind_host)
        loopback = bind_host in LOOPBACK or bind_host.startswith("127.") or bind_host.lower() == "localhost"
        if not wsl_mode or kind == "remote" or (wsl_mode == "mirrored" and not loopback):
            cands.append(("Bound address", kind, bind_host))
    else:
        ts_ips, ts_dns = tailscale_hosts()
        for ip in ts_ips:
            cands.append(("Tailscale IP", "remote", ip))
        if ts_dns:
            cands.append(("Tailscale MagicDNS", "remote", ts_dns))
        if wsl_mode in (None, "mirrored"):
            for ip in lan_ipv4s():
                cands.append(("LAN", "local", ip))
        if not cands and not wsl_mode:
            cands.append(("Hostname", "local", short_hostname() + ".local"))
    result = []
    for label, kind, host in cands:
        if ":" in host:  # IPv6 literal
            host = "[%s]" % host
        result.append({"label": label, "kind": kind, "url": "http://%s:%d" % (host, port)})
    _candidates_cache[(port, bind_host)] = (time.monotonic(), result)
    return result


def pairing_info(cfg, port, bind_host="0.0.0.0", pairing_codes=None, role="viewer", issuer=None):
    """The GET /v1/pairing payload. config.json localURL/remoteURL override detection."""
    cands = pairing_candidates(port, bind_host)

    def pick(key, kind):
        override = normalize_base_url(cfg.get(key))
        if override:
            return override
        return next((c["url"] for c in cands if c["kind"] == kind), None)

    local = pick("localURL", "local")
    remote = pick("remoteURL", "remote")
    host = short_hostname()
    mode = wsl_network_mode()
    warning = {}
    if mode == "mirrored":
        warning["warning"] = "WSL mirrored networking requires a reachable host address and an inbound firewall rule for this port."
    elif mode:
        warning["warning"] = ("WSL guest addresses may be unreachable from phones. Use Tailscale inside WSL "
                              "or configure a local URL that forwards to the companion.")
    return {
        **warning,
        "host": host,
        "port": port,
        "version": VERSION,
        "local": local,
        "remote": remote,
        "role": role,
        "link": pairing_link(pairing_codes.issue(cfg["token"], role, issuer) if pairing_codes else secrets.token_urlsafe(24), local, remote, host),
        "candidates": cands,
    }


def print_pairing(cfg, port, bind_host="0.0.0.0", every_address=True, pairing_codes=None, info=None):
    external_info = info is not None
    codes = pairing_codes or PairingCodes()
    info = info or pairing_info(cfg, port, bind_host, codes)
    role = info.get("role", "viewer")
    print("")
    print(paint("Pair your phone" if role == "viewer" else "Owner pairing link", BOLD))
    if role == "owner":
        print(paint("  Whoever redeems this link can see this machine's paired devices and revoke them.", YELLOW))
        print(paint("  It works once, for 5 minutes. Share it only with a device you own.", YELLOW))
    print("")
    rows = [
        ("Name", info["host"], "the client's name in the app"),
        ("Local network", info["local"] or "none found", None),
        ("Remote", info["remote"] or "none (install Tailscale, or `meterkat config set remote-url URL`)", None),
        ("Token", mask_token(cfg["token"]), tilde(CONFIG_PATH)),
        ("Companion", "%s, port %d" % (VERSION, port), None),
    ]
    for label, value, note in rows:
        print("  %-14s %s%s" % (label, value, paint("  (%s)" % note, DIM) if note else ""))
    print("")
    if info.get("warning"):
        print(paint(info["warning"], YELLOW))
    if not (info["local"] or info["remote"]) and info.get("warning"):
        return info
    print("Pairing link:")
    print("  %s" % info["link"])
    if every_address and len(info["candidates"]) > 1:
        print("")
        print("Every address found, to pair with just one:")
        for c in info["candidates"]:
            print("  %-19s %-7s %s" % (c["label"], c["kind"], c["url"]))
            if not external_info:
                one = pairing_link(codes.issue(cfg["token"], role), name=info["host"], **{c["kind"]: c["url"]})
                print(paint("  %-19s %s" % ("", one), DIM))
    print("")
    if sys.stdout.isatty():
        print(qr.render(info["link"]))
        print("")
        print("Scan with the Meterkat app (Settings > Clients > Pair a client > Scan QR code),")
        print("or the iPhone Camera. It's added as %s." % paint(info["host"], BOLD))
    else:
        print("Run `meterkat pair` in a terminal to show the QR code, or open the link on the phone.")
    print("")
    sys.stdout.flush()
    return info


# --------------------------------------------------------------------------
# HTTP server
# --------------------------------------------------------------------------

_headless_cache = (0.0, None)


def machine_info():
    """{"platform": "macos"|"linux", "headless": bool}. A Linux machine is headless when none of
    its login sessions is a graphical one (the service itself has no DISPLAY on a desktop either)."""
    global _headless_cache
    if IS_MAC:
        return {"platform": "macos", "headless": False}
    if sys.platform == "win32":
        return {"platform": "windows", "headless": False}
    when, cached = _headless_cache
    if cached is None or time.monotonic() - when > 60:
        headless = True
        sessions = run_cmd(["loginctl", "list-sessions", "--no-legend"])
        if sessions is None:
            headless = not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))
        else:
            for line in sessions.splitlines():
                parts = line.split()
                kind = run_cmd(["loginctl", "show-session", parts[0], "-p", "Type", "--value"]) if parts else None
                if (kind or "").strip() in ("x11", "wayland", "mir"):
                    headless = False
                    break
        cached = headless
        _headless_cache = (time.monotonic(), cached)
    return {"platform": "linux" if sys.platform.startswith("linux") else sys.platform, "headless": cached}


PROXY_HEADERS = ("X-Forwarded-For", "Forwarded", "X-Real-IP", "Tailscale-User-Login")
LOCAL_HEADER = "X-Meterkat-Local"
PAIR_NAME_MAX = 200  # bytes of "name" we'll look at in a pairing request


def behind_proxy(cfg):
    """True when a reverse proxy on this machine may pass on requests without naming their source:
    `meterkat config behind-proxy on`, or, on Linux, an https:// URL override (the companion itself
    only speaks HTTP). On macOS it has to be turned on, because older Mac apps send no local key."""
    if isinstance(cfg.get("behindProxy"), bool):
        return cfg["behindProxy"]
    return not IS_MAC and any((normalize_base_url(cfg.get(key)) or "").lower().startswith("https://")
                              for key in URL_KEYS.values())


def is_local_request(handler, cfg):
    """True for a request from this machine itself. Anything that arrived through a reverse proxy
    comes from 127.0.0.1 too. Most proxies (`tailscale serve`, Caddy) name the real source in a
    header; for one that may not, the caller has to show the local key from config.json."""
    if handler.client_address[0] not in LOOPBACK or any(h in handler.headers for h in PROXY_HEADERS):
        return False
    key = cfg.get("localKey")
    shown = handler.headers.get(LOCAL_HEADER) or ""
    if isinstance(key, str) and key and hmac.compare_digest(shown.encode(), key.encode()):
        return True
    return not behind_proxy(cfg)


def source_address(handler, cfg):
    """The client's address for lockouts and audit lines: behind a local reverse proxy, the last
    X-Forwarded-For hop, which the proxy added itself. The client can write the earlier ones, and
    all of them when `behind-proxy on` says that the proxy adds none."""
    ip = handler.client_address[0]
    trusted = ip in LOOPBACK and cfg.get("behindProxy") is not True
    forwarded = handler.headers.get_all("X-Forwarded-For") if trusted else None
    return forwarded[-1].split(",")[-1].strip() or ip if forwarded else ip


class Principal:
    """Who a request is: the shared token (older apps, the host's own CLI) or a paired device."""

    def __init__(self, kind, device=None, local=False):
        self.kind = kind  # "shared" or "device"
        self.device = device
        self.local = local

    @property
    def role(self):
        return self.device["role"] if self.device else "shared"

    @property
    def label(self):
        return 'device %s "%s"' % (self.device["id"], self.device["name"]) if self.device else "the shared token"

    @property
    def can_manage_devices(self):
        """Owner devices anywhere; the shared token only from this machine."""
        if self.device:
            return self.device["role"] == "owner"
        return self.local


def make_handler(poller, cfg, port, bind_host, pairing_codes=None, store=None, guard=None):
    pairing_codes = pairing_codes or PairingCodes()
    store = store or devices.DeviceStore(CONFIG_PATH)
    live = devices.LiveConfig(store.path, cfg)
    guard = guard or devices.AuthGuard()

    class Handler(BaseHTTPRequestHandler):
        server_version = "MeterkatCompanion/" + VERSION
        sys_version = ""

        timeout = CONNECTION_TIMEOUT

        def log_message(self, fmt, *args):
            log("%s %s" % (self.client_address[0], devices.printable(fmt % args)))

        def _send_json(self, code, obj, headers=None):
            body = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            for key, value in (headers or {}).items():
                self.send_header(key, value)
            if code == 401:
                self.send_header("WWW-Authenticate", 'Bearer realm="meterkat"')
            self.end_headers()
            self.wfile.write(body)

        def _bears(self, token):
            header = (self.headers.get("Authorization") or "").strip()
            return hmac.compare_digest(header.encode(), ("Bearer " + token).encode())

        def _principal(self):
            """The caller, or None. Marks the shared token or device as active."""
            header = (self.headers.get("Authorization") or "").strip()
            local = is_local_request(self, live.get())
            if self._bears(live.get()["token"]):
                store.touch("shared")
                return Principal("shared", local=local)
            if header[:7].lower() == "bearer ":
                device = store.authenticate(header[7:].strip())
                if device:
                    store.touch(device["id"])
                    return Principal("device", device, local=local)
            return None

        def _authenticate(self):
            """The caller, or None after sending 401 (or 429 while this address is locked out)."""
            ip = source_address(self, live.get())
            exempt = is_local_request(self, live.get())
            wait = 0 if exempt else guard.retry_after(ip)
            if wait:
                self._send_json(429, {"error": "too_many_attempts"}, {"Retry-After": str(wait)})
                return None
            principal = self._principal()
            if principal is None:
                if not exempt:
                    guard.fail(ip)
                self._send_json(401, {"error": "unauthorized"})
                return None
            guard.ok(ip)
            return principal

        def _manager(self):
            """The caller when it may manage devices, else None after sending 401/403."""
            principal = self._authenticate()
            if principal is None:
                return None
            if not principal.can_manage_devices:
                self._send_json(403, {"error": "forbidden", "message": "This token can't manage devices."})
                return None
            return principal

        def _device_list(self, principal):
            return {
                "host": short_hostname(),
                "companionVersion": VERSION,
                "devices": [devices.public(r, principal.device is not None and r["id"] == principal.device["id"])
                            for r in store.records()],
                "sharedToken": {"label": devices.SHARED_LABEL, "lastUsedAt": store.shared_last_used(),
                                "current": principal.kind == "shared"},
                "you": {"role": principal.role,
                        "deviceId": principal.device["id"] if principal.device else None},
            }

        def _still_valid(self, principal):
            if principal.device:
                return store.exists(principal.device["id"])
            return self._bears(live.get()["token"])

        def _audit(self, text):
            text = devices.printable(text)
            log(text)
            devices.append_audit(CONFIG_DIR, text)

        def do_GET(self):
            parts = urllib.parse.urlsplit(self.path)
            path = parts.path.rstrip("/") or "/"
            if path == "/health":
                return self._send_json(200, {"ok": True, "version": VERSION, "pollSeconds": poller.poll_seconds})
            if path in ("/v1/usage", "/v1/history"):
                principal = self._authenticate()
                if principal is None:
                    return
                query = urllib.parse.parse_qs(parts.query)
                # History never forces a provider fetch; it charts whatever is cached.
                force = path == "/v1/usage" and query.get("refresh", ["0"])[0] in ("1", "true", "yes")
                since = query.get("since", [None])[0] if path == "/v1/usage" and not force else None
                try:
                    if since is not None:
                        # Long-poll for `meterkat watch`: wait for the next snapshot without fetching.
                        try:
                            wait = min(MAX_WAIT_SECONDS, max(0.0, float(query.get("wait", ["60"])[0])))
                        except ValueError:
                            wait = 60.0
                        # Wait in short slices, so a device revoked meanwhile gets a 401 within seconds
                        # instead of the next snapshot.
                        deadline = time.monotonic() + wait
                        while True:
                            snap = poller.wait_newer(since, min(REVOKE_CHECK_SECONDS, max(0.0, deadline - time.monotonic())))
                            if not self._still_valid(principal):
                                return self._send_json(401, {"error": "unauthorized"})
                            if snap.get("generatedAt") != since or time.monotonic() >= deadline:
                                break
                    else:
                        snap = poller.get(force=force)
                    # Filter here too, so a provider disabled since the last build disappears at once.
                    snap = without_providers(snap, disabled_providers())
                except Exception as e:
                    log("snapshot failed: %s" % describe_error(e))
                    return self._send_json(500, {"error": "snapshot failed"})
                if path == "/v1/usage":
                    return self._send_json(200, dict(snap, companionId=cfg.get("companionId")))
                recent = to_float(query.get("recent", [None])[0])
                if recent is not None and not 0 < recent < float("inf"):
                    recent = None
                return self._send_json(200, history_payload(poller.history, snap,
                                                            query.get("provider", [None])[0],
                                                            query.get("window", [None])[0],
                                                            recent_minutes=recent))
            if path == "/v1/me":
                principal = self._authenticate()
                if principal is None:
                    return
                return self._send_json(200, {"role": principal.role, "kind": principal.kind,
                                             "deviceId": principal.device["id"] if principal.device else None,
                                             "name": principal.device["name"] if principal.device else None,
                                             "host": short_hostname(), "companionVersion": VERSION,
                                             **machine_info()})
            if path == "/v1/devices":
                principal = self._manager()
                if principal is None:
                    return
                return self._send_json(200, self._device_list(principal))
            if path == "/v1/pairing":
                # The link carries a pairing code, so only this machine (the Mac app, the CLI) gets it.
                if not is_local_request(self, live.get()):
                    return self._send_json(403, {"error": "forbidden"})
                principal = self._authenticate()
                if principal is None:
                    return
                if principal.kind != "shared":
                    return self._send_json(403, {"error": "forbidden"})
                role = urllib.parse.parse_qs(parts.query).get("role", ["viewer"])[0]
                if role not in devices.ROLES:
                    return self._send_json(400, {"error": "bad_role"})
                # Re-read the URL overrides so `meterkat config set` applies without a restart.
                current = read_json_file(CONFIG_PATH)
                current = current if isinstance(current, dict) else {}
                merged = dict(live.get(), localURL=current.get("localURL"), remoteURL=current.get("remoteURL"))
                try:
                    info = pairing_info(merged, port, bind_host, pairing_codes, role=role)
                except Exception as e:
                    log("pairing info failed: %s" % describe_error(e))
                    return self._send_json(500, {"error": "pairing failed"})
                return self._send_json(200, info)
            return self._send_json(404, {"error": "not found"})

        def do_DELETE(self):
            path = urllib.parse.urlsplit(self.path).path.rstrip("/")
            if not path.startswith("/v1/devices/"):
                return self._send_json(404, {"error": "not found"})
            principal = self._manager()
            if principal is None:
                return
            ident = urllib.parse.unquote(path[len("/v1/devices/"):])
            try:
                # Only the machine itself may revoke the last owner.
                gone = store.revoke(ident, host=principal.kind == "shared" and principal.local)
            except devices.DeviceError as e:
                code = {"not_found": 404, "last_owner": 409, "config_unreadable": 503}.get(e.code, 400)
                return self._send_json(code, {"error": e.code, "message": e.message})
            self._audit("revoked device %s \"%s\" (%s) by %s from %s"
                        % (gone["id"], gone["name"], gone["role"], principal.label, source_address(self, live.get())))
            self._send_json(200, {"revoked": devices.public(gone),
                                  "selfRevoked": bool(principal.device and principal.device["id"] == gone["id"])})

        def do_POST(self):
            path = urllib.parse.urlsplit(self.path).path.rstrip("/") or "/"
            if path not in ("/v1/pair", "/v1/devices/pairing-codes"):
                return self._send_json(404, {"error": "not found"})
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length < 0 or length > 4096:
                    raise ValueError("bad length")
                raw = self.rfile.read(length).decode("utf-8") if length else ""
                body = json.loads(raw) if raw.strip() else {}
                if not isinstance(body, dict):
                    raise ValueError("not an object")
            except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
                return self._send_json(400, {"error": "invalid request"})
            if path == "/v1/devices/pairing-codes":
                return self._issue_viewer_code(body)
            return self._redeem(body)

        def _issue_viewer_code(self, body):
            """An owner (or this machine's shared token) hands out a viewer pairing code."""
            principal = self._manager()
            if principal is None:
                return
            if body.get("role", "viewer") != "viewer":
                return self._send_json(403, {"error": "forbidden",
                                             "message": "Owner pairing codes come from `meterkat pair --owner` on the host."})
            current = read_json_file(CONFIG_PATH)
            current = current if isinstance(current, dict) else {}
            merged = dict(live.get(), localURL=current.get("localURL"), remoteURL=current.get("remoteURL"))
            info = pairing_info(merged, port, bind_host, pairing_codes, role="viewer",
                                issuer=principal.device["id"] if principal.device else None)
            info["expiresInSeconds"] = PAIRING_CODE_TTL
            self._audit("issued a viewer pairing code for %s from %s" % (principal.label, source_address(self, live.get())))
            self._send_json(200, info)

        def _redeem(self, body):
            ip = source_address(self, live.get())
            exempt = is_local_request(self, live.get())
            wait = 0 if exempt else guard.retry_after(ip)
            if wait:
                return self._send_json(429, {"error": "too_many_attempts"}, {"Retry-After": str(wait)})
            code = body.get("code")
            if not isinstance(code, str) or not code:
                return self._send_json(400, {"error": "invalid pairing code"})
            name = body.get("name")
            name = name.strip() if isinstance(name, str) else ""
            pairing_codes.cancel_unless(code, live.get()["token"], store.exists)
            issuer = pairing_codes.issuer(code)
            role = pairing_codes.peek_role(code)
            if role == "owner" and not name:
                # An owner token must belong to a named device, and old clients send no name.
                return self._send_json(400, {"error": "name_required",
                                             "message": "This owner pairing link needs a client that names itself."})
            redeemed = pairing_codes.redeem_with_role(code)
            if redeemed is None:
                if not exempt:
                    guard.fail(ip)
                return self._send_json(401, {"error": "pairing code expired or already used"})
            role = redeemed[1]
            if not name:
                # Older clients send no name and keep getting the shared token.
                return self._send_json(200, {"token": redeemed[0]})
            try:
                token, record = store.mint(name, role, issuer, shared=redeemed[0])
            except devices.DeviceError as e:
                if e.code in ("issuer_revoked", "token_changed"):
                    return self._send_json(401, {"error": "pairing code expired or already used"})
                return self._send_json(503 if e.code == "config_unreadable" else 409, {"error": e.code, "message": e.message})
            self._audit("paired device %s \"%s\" (%s) from %s" % (record["id"], record["name"], role, ip))
            return self._send_json(200, {"token": token, "deviceId": record["id"], "role": role,
                                         "name": record["name"]})

    return Handler


CONNECTION_TIMEOUT = 30  # seconds a connection may sit without sending or taking data
MAX_CONNECTIONS = 128
MAX_REMOTE_CONNECTIONS = 96  # the rest is kept for this machine
MAX_CONNECTIONS_PER_ADDRESS = 32  # not for this machine: a reverse proxy sends everyone from there


class CompanionServer(ThreadingHTTPServer):
    """Closes new connections over the limits, so idle ones can't use up threads."""
    daemon_threads = True

    def __init__(self, *args, **kwargs):
        self._open = {}
        self._open_lock = threading.Lock()
        super().__init__(*args, **kwargs)

    def verify_request(self, request, client_address):
        ip = client_address[0]
        with self._open_lock:
            mine = self._open.get(ip, 0)
            others = sum(count for address, count in self._open.items() if address not in LOOPBACK)
            if (sum(self._open.values()) >= MAX_CONNECTIONS if ip in LOOPBACK
                    else others >= MAX_REMOTE_CONNECTIONS or mine >= MAX_CONNECTIONS_PER_ADDRESS):
                return False
            self._open[ip] = mine + 1
        return True

    def process_request(self, request, client_address):
        try:
            super().process_request(request, client_address)
        except BaseException:  # no thread was started, so nothing else gives the slot back
            self._release(client_address)
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self._release(client_address)

    def _release(self, client_address):
        with self._open_lock:
            left = self._open.get(client_address[0], 0) - 1
            if left > 0:
                self._open[client_address[0]] = left
            else:
                self._open.pop(client_address[0], None)


class DualStackServer(CompanionServer):
    """IPv6 server (for --host ::) that also accepts IPv4 clients as ::ffff:a.b.c.d."""
    address_family = socket.AF_INET6

    def server_bind(self):
        try:
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        except (AttributeError, OSError):
            pass
        super().server_bind()


def serve(args, cfg):
    port = args.port or cfg["port"]
    poller = Poller(args.cache_seconds, History(history_path()))
    server_class = DualStackServer if ":" in args.host else CompanionServer
    store = devices.DeviceStore(CONFIG_PATH)
    try:
        pairing_codes = PairingCodes()
        server = server_class((args.host, port), make_handler(poller, cfg, port, args.host, pairing_codes, store))
    except OSError as e:
        print("Cannot listen on %s:%d (%s)." % (args.host, port, e.strerror or e), file=sys.stderr)
        print("If the service is already running, check it with `meterkat status`.", file=sys.stderr)
        return 1
    announcer = start_announcing(cfg, port)
    poller.refresh_in_background()  # warm the cache before the first client asks
    poller.start_polling(args.poll_seconds)
    if sys.stdout.isatty():
        print_pairing(cfg, port, args.host, pairing_codes=pairing_codes)
    else:  # keep the token out of service logs
        log("Pair with `meterkat pair` or the Meterkat Mac app.")
    log("Listening on http://%s:%d (GET /v1/usage, GET /v1/history, GET /v1/pairing, GET /health)"
        % (args.host, port))
    def stop(*_):
        raise KeyboardInterrupt  # so the finally block below runs on `systemctl stop` too
    try:
        signal.signal(signal.SIGTERM, stop)
    except ValueError:  # not the main thread (tests)
        pass
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        store.flush()
        if announcer:
            announcer.stop()
        server.server_close()


def start_announcing(cfg, port):
    """Publishes `_meterkat._tcp` so Home Assistant can offer to set this companion up. Best effort."""
    if cfg.get("announce") is False:
        return None
    announcer = discovery.Announcer(short_hostname(), port, {
        "version": VERSION, "id": cfg.get("companionId"), "host": short_hostname(), "path": "/v1/usage"})
    if announcer.start():
        log("Announcing %s on the local network" % discovery.SERVICE_TYPE)
        return announcer
    return None


# --------------------------------------------------------------------------
# pair / once / status / config / restart
# --------------------------------------------------------------------------

def cmd_pair(args, cfg):
    port = args.port or cfg["port"]
    code, info = local_get(port, "/v1/pairing" + ("?role=owner" if getattr(args, "owner", False) else ""),
                           cfg["token"])
    if code != 200:
        print("meterkat: start or restart the companion before pairing.", file=sys.stderr)
        return 1
    print_pairing(cfg, port, args.host, info=info)
    png = getattr(args, "png", None)
    if not png:
        return 0
    png = os.path.expanduser(png)
    # The pairing code needs a private file on either platform.
    try:
        if os.name == "nt":
            ensure_private_directory(os.path.dirname(os.path.abspath(png)))
            flags = os.O_EXCL | os.O_BINARY
        else:
            flags = os.O_TRUNC | os.O_NOFOLLOW
        fd = os.open(png, os.O_WRONLY | os.O_CREAT | flags, 0o600)
    except OSError as e:
        print("Cannot write %s: %s" % (png, e.strerror or e))
        return 1
    with os.fdopen(fd, "wb") as f:
        try:
            if hasattr(os, "fchmod"):
                os.fchmod(fd, 0o600)  # an existing file keeps its old mode otherwise
        except OSError:
            pass
        f.write(qr.png(info["link"]))
    print("Wrote the pairing QR code to %s" % png)
    return 0


def device_rows(store, now=None):
    """Rows for `meterkat devices`: paired devices newest first, then the shared token."""
    rows = [devices.public(r) for r in store.records()]
    rows.append({"id": "shared", "name": devices.SHARED_LABEL, "role": "shared", "createdAt": None,
                 "lastUsedAt": store.shared_last_used(), "hint": None, "current": False})
    return rows


def format_when(iso, now=None):
    if not iso:
        return "never"
    return "%s (%s)" % (devices.local_stamp(iso), devices.relative(iso, now))


def cmd_devices(args, cfg):
    store = devices.DeviceStore(CONFIG_PATH)
    action = getattr(args, "devices_action", None) or "list"
    if action == "revoke":
        return revoke_device(store, args)
    rows = device_rows(store)
    if getattr(args, "json", False):
        print(json.dumps({"host": short_hostname(), "devices": rows[:-1], "sharedToken": rows[-1]}, indent=2))
        return 0
    paired = rows[:-1]
    if not paired:
        print("No paired devices yet. Pair one with `meterkat pair`.")
    header = ("NAME", "ROLE", "AUTHORIZED", "LAST ACTIVE", "ID")
    table = [header] + [
        (r["name"], r["role"], format_when(r["createdAt"]) if r["createdAt"] else "-",
         format_when(r["lastUsedAt"]), r["id"] + ("  …" + r["hint"] if r["hint"] else ""))
        for r in rows]
    widths = [max(len(row[i]) for row in table) for i in range(len(header))]
    print("")
    for i, row in enumerate(table):
        line = "  ".join(cell.ljust(widths[n]) for n, cell in enumerate(row)).rstrip()
        print(paint(line, BOLD) if i == 0 else line)
    print("")
    print("The shared token is what the iPhone, Android and Mac apps use until they pair again with their own. It can't")
    print("be revoked on its own: `meterkat config rotate-token` replaces it, and every client that still")
    print("holds it must pair again.")
    print("Revoke a device: meterkat devices revoke <id or name>")
    return 0


def revoke_device(store, args):
    records = [r for r in store.records()]
    try:
        target = devices.resolve(records, args.device, by_name=True)
    except devices.DeviceError as e:
        print("meterkat: %s" % e.message, file=sys.stderr)
        return 1
    print("Revoke %s \"%s\" (%s, last active %s)?" % (target["id"], target["name"], target["role"],
                                                      format_when(target.get("lastUsedAt"))))
    if not args.yes:
        if not sys.stdin.isatty():
            print("meterkat: not a terminal; pass --yes to revoke.", file=sys.stderr)
            return 1
        if not ask_yes_no("It stops working immediately. Revoke it?", False):
            print("Not revoked.")
            return 1
    try:
        gone = store.revoke(target["id"], host=True)
    except devices.DeviceError as e:
        print("meterkat: %s" % e.message, file=sys.stderr)
        return 1
    devices.append_audit(CONFIG_DIR, "revoked device %s \"%s\" (%s) by the host CLI (user %s)"
                         % (gone["id"], gone["name"], gone["role"], getpass.getuser()))
    print("Revoked %s \"%s\". The running service rejects its token from now on." % (gone["id"], gone["name"]))
    return 0


def print_current_pairing(cfg, port, bind_host="0.0.0.0", every_address=True):
    code, info = local_get(port, "/v1/pairing", cfg["token"])
    if code != 200:
        print("meterkat: start or restart the companion before pairing.", file=sys.stderr)
        return False
    print_pairing(cfg, port, bind_host, every_address=every_address, info=info)
    return True


def cmd_once(args, cfg):
    print(json.dumps(Poller(0).build(), indent=2))
    return 0


def cmd_usage(args, cfg):
    """Print the running companion's snapshot for local tools and AI agents."""
    port = args.port or cfg["port"]
    path = "/v1/usage?refresh=1" if args.refresh else "/v1/usage"
    code, snapshot = local_get(port, path, cfg["token"], timeout=HTTP_TIMEOUT + 5)
    if code == 401:
        print("meterkat: the running companion rejected the token; run `meterkat restart`.", file=sys.stderr)
        return 1
    if code != 200 or not isinstance(snapshot, dict):
        print("meterkat: usage unavailable on 127.0.0.1:%d; run `meterkat status`." % port,
              file=sys.stderr)
        return 1
    if args.provider:
        snapshot = dict(snapshot, providers=[p for p in snapshot.get("providers", [])
                                             if p["id"] == args.provider])
    if args.account:
        found = pick_accounts(snapshot.get("providers") or [], args.account)
        if not found:
            print("meterkat: no account matches %r." % args.account, file=sys.stderr)
            return 1
        snapshot = dict(snapshot, providers=found)
    snapshot = usage_with_predictions(snapshot, port, cfg["token"], args.provider)
    print(json.dumps(snapshot, indent=2))
    return 0


def _plain_number(value):
    """A finite JSON number as a float. None for anything else, a numeric string included."""
    return _finite_number(value) if isinstance(value, (int, float)) else None


def window_pace(provider, window, now):
    """Usage against an even pace: {"percent": share of the window's time gone when the provider was
    read, "delta": percent used minus that, in points}. None without a live reset time, a length and a
    current reading. `paceDelta` in Shared/UsageModels.swift and `Pace` in Android's UsageMath.kt do the
    same sum with the time gone by now, so there an old reading drifts towards under pace."""
    if provider.get("status") != "ok" or provider.get("stale"):
        return None
    used, seconds = _plain_number(window.get("percent")), _plain_number(window.get("windowSeconds"))
    resets = epoch_seconds(window.get("resetsAt"))
    if used is None or seconds is None or seconds <= 0 or resets is None or resets <= now:
        return None
    fetched = epoch_seconds(provider.get("fetchedAt"))
    read = fetched if fetched is not None and fetched <= now else now
    gone = min(max(1 - (resets - read) / seconds, 0), 1) * 100
    delta = round(min(max(used, 0), 100) - gone, 1)
    return {"percent": round(gone, 1), "delta": delta or 0.0}  # `or`: no -0.0


def usage_with_predictions(snapshot, port, token, provider=None):
    """CLI output only: add `pace` (window_pace) and `prediction` (ratePerHour, runsOutAt,
    projectedAtReset, copied from /v1/history) to each window that has one. A history failure
    leaves out only the predictions."""
    if not isinstance(snapshot.get("providers"), list):
        return snapshot
    path = "/v1/history"
    if provider:
        path += "?" + urllib.parse.urlencode([("provider", provider)])
    try:
        code, history = local_get(port, path, token, timeout=HTTP_TIMEOUT + 5)
    except Exception:
        code, history = None, None
    found = {}
    for s in history_series(history) if code == 200 else []:
        if isinstance(s.get("prediction"), dict):
            found[(s.get("provider"), s.get("account"), s.get("window"))] = s["prediction"]
    now = time.time()
    providers = []
    for p in snapshot["providers"]:
        if isinstance(p.get("windows"), list):
            windows = []
            for w in p["windows"]:
                if isinstance(w, dict):
                    pace, pred = window_pace(p, w, now), found.get((p.get("id"), p.get("account") or None, w.get("id")))
                    if pace is not None:
                        w = dict(w, pace=pace)
                    if pred is not None:
                        w = dict(w, prediction={k: pred.get(k)
                                                for k in ("ratePerHour", "runsOutAt", "projectedAtReset")})
                windows.append(w)
            p = dict(p, windows=windows)
        providers.append(p)
    return dict(snapshot, providers=providers)


def history_series(history):
    """Every series of a /v1/history response: the primary accounts' and the others'."""
    if not isinstance(history, dict):
        return []
    lists = [history.get(k) for k in ("series", "accountSeries")]
    return [s for items in lists if isinstance(items, list) for s in items if isinstance(s, dict)]


def cmd_history(args, cfg):
    """Print usage history and the companion's per-window rate projections."""
    port = args.port or cfg["port"]
    query = []
    if args.provider:
        query.append(("provider", args.provider))
    if args.window:
        query.append(("window", args.window))
    path = "/v1/history"
    if query:
        path += "?" + urllib.parse.urlencode(query)
    code, history = local_get(port, path, cfg["token"], timeout=HTTP_TIMEOUT + 5)
    if code == 401:
        print("meterkat: the running companion rejected the token; run `meterkat restart`.", file=sys.stderr)
        return 1
    if code != 200 or not isinstance(history, dict):
        print("meterkat: usage history unavailable on 127.0.0.1:%d; run `meterkat status`." % port,
              file=sys.stderr)
        return 1
    print(json.dumps(history, indent=2))
    return 0


# --------------------------------------------------------------------------
# reset (internal testing: only there with METERKAT_INTERNAL=1)
# --------------------------------------------------------------------------

RESET_ATTEMPTS_PATH = os.path.join(CONFIG_DIR, "reset-attempts.json")
RESET_TIMEOUT = 25
# What coding agents set in the shells they start. An agent can clear it, so this only stops accidents.
AGENT_ENV = ("AI_AGENT", "AGENT", "CLAUDECODE", "CODEX_SANDBOX", "CODEX_THREAD_ID", "COPILOT_CLI", "CURSOR_AGENT",
             "GEMINI_CLI", "OPENCODE")


def internal_build():
    return os.environ.get("METERKAT_INTERNAL") == "1"


def load_reset_attempts():
    """The attempts still without an answer. Raises OSError or ValueError when the file is there but can't
    be read: taking that for "none" would send a second request for a reset that may be used already."""
    try:
        with open(RESET_ATTEMPTS_PATH, "r", encoding="utf-8") as f:
            attempts = json.load(f)
    except FileNotFoundError:
        return {}
    if not isinstance(attempts, dict) or not all(
            isinstance(a, dict) and all(isinstance(a.get(k), str) and a[k] for k in ("credit", "request"))
            for a in attempts.values()):
        raise ValueError("not a list of attempts")
    return attempts


def save_reset_attempt(account, attempt):
    """Keeps `attempt` for `account` (None forgets it). Raises OSError when it can't be saved."""
    attempts = load_reset_attempts()
    if attempt is None:
        attempts.pop(account, None)
    else:
        attempts[account] = attempt
    os.makedirs(CONFIG_DIR, mode=0o700, exist_ok=True)
    tmp = RESET_ATTEMPTS_PATH + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(attempts, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, RESET_ATTEMPTS_PATH)


def next_reset_credit(rows):
    """The usable reset-credits row that expires first; one without an expiry comes last."""
    usable = []
    for row in rows:
        if row.get("status") != "available" or not isinstance(row.get("id"), str) or not row["id"]:
            continue
        expires = normalize_time(row.get("expires_at"))
        if expires is None or expires > now_iso():
            usable.append((expires is None, expires or "", row))
    return min(usable, key=lambda u: u[:2])[2] if usable else None


def _printable(value, limit=120):
    return "".join(c for c in value if c.isprintable()).strip()[:limit] if isinstance(value, str) else ""


def cmd_reset(args, cfg):
    """Uses one saved Codex limit reset, after the person at the terminal confirms it. A used reset
    can't be given back, so nothing here retries by itself: an attempt without an answer keeps its
    request id, and running the command again repeats that same request."""
    if not (sys.stdin.isatty() and sys.stdout.isatty()) or any(os.environ.get(k) for k in AGENT_ENV):
        print("meterkat: a person has to run this in their own terminal.", file=sys.stderr)
        return 2
    with contextlib.ExitStack() as stack:
        try:
            stack.enter_context(devices.file_lock(os.path.join(CONFIG_DIR, "reset"), blocking=False))
        except OSError:
            print("meterkat: couldn't acquire the reset lock. Nothing was sent.", file=sys.stderr)
            return 1
        home = None
        if getattr(args, "account", None):
            found = pick_accounts([{"account": a["email"] or tilde(a["home"]), "accountId": a["key"], "home": a["home"]}
                                   for a in find_accounts("openai")], args.account)
            if len(found) != 1:
                print("meterkat: %d Codex accounts match %r. Nothing was sent." % (len(found), args.account),
                      file=sys.stderr)
                return 1
            home = found[0]["home"]
        return _reset_one(home)


def _reset_one(home=None):
    auth = read_json_file(os.path.join(home or codex_home(), "auth.json"))
    tokens = auth.get("tokens") if isinstance(auth, dict) else None
    if not isinstance(tokens, dict) or not tokens.get("access_token"):
        print("meterkat: Codex isn't signed in with ChatGPT on this computer. Run `codex login`.", file=sys.stderr)
        return 1
    claims = jwt_claims(tokens.get("id_token") or "")
    claims = claims if isinstance(claims, dict) else {}
    auth_claims = claims.get("https://api.openai.com/auth")
    account_id = tokens.get("account_id") or (
        auth_claims.get("chatgpt_account_id") if isinstance(auth_claims, dict) else None)
    headers = openai_headers(tokens["access_token"], account_id)
    try:
        usage = http_get_json(OPENAI_USAGE_URL, headers, OPENAI_EXPIRED)
        listing = http_get_json(OPENAI_RESETS_URL, headers, OPENAI_EXPIRED)
    except ProviderError as e:
        print("meterkat: couldn't read your saved resets (%s). Nothing was sent now." % (
            "HTTP %d" % e.http_code if e.http_code else "no answer"), file=sys.stderr)
        return 1
    usage = usage if isinstance(usage, dict) else {}
    rows = listing.get("credits") if isinstance(listing, dict) else None
    if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
        print("meterkat: couldn't read your saved resets. Nothing was sent.", file=sys.stderr)
        return 1
    email = _printable(usage.get("email") or claims.get("email"))
    if not email:
        print("meterkat: ChatGPT didn't say which account this is. Nothing was sent.", file=sys.stderr)
        return 1
    auth_claims = auth_claims if isinstance(auth_claims, dict) else {}
    # Never the email instead: another key would hide an attempt that got no answer.
    user = auth_claims.get("chatgpt_user_id") or auth_claims.get("user_id") or claims.get("sub")
    if not user:
        print("meterkat: couldn't read the Codex sign-in on this computer. Nothing was sent. Run `codex login`.",
              file=sys.stderr)
        return 1
    account = hashlib.sha256(("%s %s" % (account_id, user)).encode("utf-8")).hexdigest()[:16]

    try:
        attempt = load_reset_attempts().get(account)
    except (OSError, ValueError):
        print("meterkat: couldn't read %s, which may hold an attempt that got no answer. Nothing was sent.\n"
              "Check your usage before you fix or delete that file." % RESET_ATTEMPTS_PATH, file=sys.stderr)
        return 1
    if attempt is not None:
        credit = next((row for row in rows if row.get("id") == attempt["credit"]), None)
        if credit is not None and credit.get("status") == "redeeming":
            print("Your last reset is still being applied. Check your usage in a few minutes.")
            return 1
        if credit is not None and credit.get("status") not in ("available", "redeemed", "expired"):
            print("ChatGPT doesn't say yet what became of your last reset. Nothing was sent now. "
                  "Check your usage, then run this again later.")
            return 1
        if credit is None or credit.get("status") != "available":
            try:
                save_reset_attempt(account, None)
            except OSError:
                pass  # the next run checks it again
            print("The reset from your last attempt is no longer available, so it was used or it expired. "
                  "Nothing was used now.")
            return 0
        print("Your last attempt got no answer. This repeats the same request, so it can't use a second reset.\n")
    else:
        credit = next_reset_credit(rows)
        if credit is None:
            print("There's no saved reset on %s." % email)
            return 0
        summary = usage.get("rate_limit_reset_credits")
        if isinstance(summary, dict) and _count(summary.get("applicable_available_count")) == 0:
            print("%s has a saved reset, but no limit would change now. Nothing was used." % email)
            return 0

    expires = normalize_time(credit.get("expires_at"))
    left = _time_left(expires) if expires else None
    print("Account:  %s" % email)
    print("Plan:     %s" % (_printable(usage.get("plan_type")).replace("_", " ") or "not stated by ChatGPT"))
    print("Resets:   %s" % (_printable(credit.get("title")) or _printable(credit.get("reset_type")).replace("_", " ")
                            or "not stated by ChatGPT"))
    if _printable(credit.get("description")):
        print("          %s" % _printable(credit["description"], 300))
    for window in parse_openai_windows(usage):
        print("          %s: %g%% used now" % (window["label"], window["percent"]))
    print("Expires:  %s" % ("%s (in %s)" % (local_time(expires), left) if left else "no date given"))
    print("\nThis uses the reset up. It can't be undone.")
    try:
        answer = input("Type RESET to use it, or anything else to stop: ")
    except (EOFError, KeyboardInterrupt):
        answer = ""
    if answer.strip() != "RESET":
        print("Stopped. Nothing was sent now.")
        return 0

    if attempt is None:
        attempt = {"credit": credit["id"], "request": str(uuid.uuid4())}
        try:
            save_reset_attempt(account, attempt)
        except OSError:
            print("meterkat: couldn't save the attempt, so nothing was sent.", file=sys.stderr)
            return 1
    try:
        reply = http_get_json(OPENAI_RESETS_URL + "/consume", headers, OPENAI_EXPIRED, timeout=RESET_TIMEOUT,
                              json_body={"redeem_request_id": attempt["request"], "credit_id": attempt["credit"]})
    except ProviderError as e:
        print("No clear answer from ChatGPT (%s). The reset may or may not have been used.\n"
              "Check your usage, then run this again: it repeats the same request." % (
                  "HTTP %d" % e.http_code if e.http_code else "no answer"), file=sys.stderr)
        return 1
    code = reply.get("code") if isinstance(reply, dict) else None
    done = {
        "reset": ("Done. Your limits were reset.", 0),
        "already_redeemed": ("This reset was already used.", 0),
        "nothing_to_reset": ("No limit would change, so ChatGPT didn't use the reset.", 0),
        "no_credit": ("ChatGPT says this reset is no longer available.", 1),
    }.get(code)
    if done is None:
        print("ChatGPT gave an answer Meterkat doesn't know. Check your usage, then run this again: "
              "it repeats the same request.", file=sys.stderr)
        return 1
    try:
        save_reset_attempt(account, None)
    except OSError:
        pass  # the next run sees that the credit is gone
    print(done[0])
    return done[1]


# --------------------------------------------------------------------------
# watch
# --------------------------------------------------------------------------

WATCH_DEFAULTS = {"session": 85.0}  # every other kind: WATCH_DEFAULT_OTHER
WATCH_DEFAULT_OTHER = 95.0
WATCH_LIMIT_EXIT = 3
WATCH_NO_READING_EXIT = 4
WATCH_RATE_EXIT = 5
WATCH_PACE_EXIT = 6
WATCH_PACE_KINDS = ("session", "weekly")
WATCH_PACE_DEFAULT = 10
WATCH_SAME_CYCLE = 300  # seconds a provider's reset time may drift between readings; the apps use the same
WATCH_WAIT_SECONDS = 300
WATCH_MAX_READING_AGE = 15 * 60  # older provider data is no usable reading
WATCH_FALLBACK_SLEEP = 30  # an old companion without long-poll answers at once


def parse_thresholds(specs):
    """`--at 85` sets every kind; `--at session=90 --at model=off` sets one.
    Returns {kind: percent or None (off)}, with "*" for every other kind."""
    out = dict(WATCH_DEFAULTS, **{"*": WATCH_DEFAULT_OTHER})
    for spec in specs or []:
        kind, sep, value = spec.rpartition("=")
        kind = kind.strip().lower() if sep else "*"
        if kind != "*" and kind not in WINDOW_KINDS:
            raise ValueError("unknown window kind %r (use one of: %s)" % (kind, ", ".join(WINDOW_KINDS)))
        value = value.strip().lower()
        if value in ("off", "none"):
            pct = None
        else:
            try:
                pct = float(value.rstrip("%"))
            except ValueError:
                raise ValueError("bad threshold %r: give a percent such as 85, or off" % spec)
            if not 0 < pct <= 100:
                raise ValueError("bad threshold %r: give a percent from 1 to 100" % spec)
        if kind == "*":
            out = {k: pct for k in out}
        else:
            out[kind] = pct
    return out


def threshold_for(thresholds, kind):
    return thresholds.get(kind, thresholds.get("*"))


def parse_rates(specs):
    """`--rate 10/10m` sets every kind; `--rate session=10/10m --rate model=off` sets one.
    Minutes as `10m` or `1h` (a bare number is minutes). Returns {kind or "*": (points, minutes) or
    None (off)}; empty when no spec is given, so no rate check runs."""
    out = {}
    for spec in specs or []:
        kind, sep, value = spec.rpartition("=")
        kind = kind.strip().lower() if sep else "*"
        if kind != "*" and kind not in WINDOW_KINDS:
            raise ValueError("unknown window kind %r (use one of: %s)" % (kind, ", ".join(WINDOW_KINDS)))
        value = value.strip().lower()
        if value in ("off", "none"):
            rate = None
        else:
            m = re.match(r"^([0-9]+(?:\.[0-9]+)?)\s*/\s*([0-9]+(?:\.[0-9]+)?)\s*(m|min|h)?$", value)
            if not m:
                raise ValueError("bad rate %r: give POINTS/MINUTES such as 10/10m or 15/1h, or off" % spec)
            points, minutes = float(m.group(1)), float(m.group(2))
            if m.group(3) == "h":
                minutes *= 60
            if not (math.isfinite(points) and math.isfinite(minutes)):
                raise ValueError("bad rate %r: too large" % spec[:40])
            if points <= 0:
                raise ValueError("bad rate %r: points must be above 0" % spec)
            if minutes <= 0:
                raise ValueError("bad rate %r: minutes must be above 0" % spec)
            rate = (points, minutes)
        if kind == "*":
            out = {k: rate for k in WINDOW_KINDS}
            out["*"] = rate
        else:
            out[kind] = rate
    return out


def parse_pace(value):
    """`--pace [POINTS]` -> the tolerance in percent points, or None when the flag isn't given."""
    if value is None:
        return None
    try:
        points = float(value)
    except ValueError:
        points = None
    if points is None or not 0 <= points <= 100:
        raise ValueError("bad pace %r: give the points allowed above even pace, from 0 to 100" % value)
    return points or 0.0  # `or`: no -0.0


def watch_rise(points, minutes, now):
    """Percent points gained in the last `minutes` of one window's history: the latest percent minus
    the lowest within the span, counting only points after the most recent reset. When no point falls
    on the start of the span, its percent is read off the line between the points on either side, so
    neither slow polling nor an outage inflates the rise. None when fewer than two points qualify."""
    pts = []
    for p in points or []:
        try:
            pts.append((float(p[0]), float(p[1])))
        except (TypeError, ValueError, IndexError):
            continue
    pts = without_dips(sorted(pts), low_is_refill=True)
    cycle = [p for p in pts[last_reset_index(pts):] if p[0] <= now + 60]
    start = now - minutes * 60
    span = [p for p in cycle if p[0] >= start]
    before = cycle[:len(cycle) - len(span)]
    if span and before:
        (t0, y0), (t1, y1) = before[-1], span[0]
        span.insert(0, (start, y0 + (y1 - y0) * (start - t0) / (t1 - t0)))
    if len(span) < 2:
        return None
    return round(span[-1][1] - min(y for _, y in span), 9)


def watch_rate_check(snapshot, history, provider_id, rates, now=None):
    """One poll -> (verdicts, trips). verdicts: {window id: bool} for windows that have a rate verdict
    (a threshold, a live window and two or more points); trips: RATE events for the windows over."""
    now = now if now is not None else time.time()
    p = next((x for x in snapshot.get("providers") or [] if x.get("id") == provider_id), None)
    if p is None or p.get("status") != "ok":
        return {}, []
    series = {s.get("window"): s for s in history.get("series") or []
              if isinstance(s, dict) and s.get("provider") == provider_id}
    base = {"provider": provider_id, "generatedAt": snapshot.get("generatedAt")}
    verdicts, trips = {}, []
    for w in p.get("windows") or []:
        kind, wid = w.get("kind"), w.get("id")
        rate = rates.get(kind, rates.get("*"))
        reset_epoch = epoch_seconds(w.get("resetsAt"))
        if rate is None or (reset_epoch is not None and reset_epoch <= now) or wid not in series:
            continue
        points, minutes = rate
        # A companion before 2.5.30 sends only the downsampled `points`.
        recent = series[wid].get("recent")
        rise = watch_rise(recent if isinstance(recent, list) else series[wid].get("points"), minutes, now)
        if rise is None:
            continue
        over = rise >= points
        verdicts[wid] = over
        if over:
            label, pct, resets = w.get("label") or wid, to_float(w.get("percent")) or 0.0, w.get("resetsAt")
            rise = round(rise, 1)
            trips.append(dict(base, event="RATE", kind=kind, windowId=wid, label=label, rise=rise,
                              minutes=minutes, thresholdPoints=points, thresholdMinutes=minutes,
                              percent=pct, resetsAt=resets,
                              message="RATE %s %s (%s) +%g points in %g min >= %g/%gm, at %.0f%% (resets %s)"
                                      % (provider_id, kind, label, rise, minutes, points, minutes, pct,
                                         local_time(resets))))
    return verdicts, trips


def watch_pace_check(snapshot, provider_id, tolerance, state=None, now=None, max_age=WATCH_MAX_READING_AGE):
    """One poll -> (state, events); pass the last poll's state back in. `over` in it holds the windows
    more than `tolerance` points above even pace ({window id: reset epoch}) and `unknown` those that may
    be, with no reset time or length to tell. events: PACE for a window that went over, is over again in
    a new cycle, or came back within; WARN for one that became unknown. Only a new, usable reading of a
    window changes its state, so an episode outlives a gap in the readings and always ends with a line."""
    now = now if now is not None else time.time()
    state = state or {"fetched": None, "over": {}, "unknown": set()}
    p = next((x for x in snapshot.get("providers") or [] if x.get("id") == provider_id), None)
    if p is None or watch_no_reading(snapshot, provider_id, max_age, now):
        return state, []
    fetched = epoch_seconds(p.get("fetchedAt"))
    if fetched is not None and fetched == state["fetched"]:
        return state, []
    over, unknown, events = dict(state["over"]), set(state["unknown"]), []
    for w in p.get("windows") or []:
        kind, wid, label, resets = w.get("kind"), w.get("id"), w.get("label") or w.get("id"), w.get("resetsAt")
        pct, reset_epoch = _plain_number(w.get("percent")), epoch_seconds(resets)
        if kind not in WATCH_PACE_KINDS or pct is None or (reset_epoch is not None and reset_epoch <= now):
            continue
        event = {"provider": provider_id, "generatedAt": snapshot.get("generatedAt"), "kind": kind,
                 "windowId": wid, "label": label, "percent": pct, "resetsAt": resets}
        name = "%s %s (%s)" % (provider_id, kind, label)
        pace = window_pace(p, w, now)
        if pace is None and pct > tolerance:
            if wid not in unknown:
                unknown.add(wid)
                events.append(dict(event, event="WARN", message="WARN %s pace unknown: %g%% used, no reset time "
                                                                "or window length" % (name, round(pct, 1))))
            continue
        unknown.discard(wid)
        is_over, was_over = pace is not None and pace["delta"] > tolerance, wid in over
        new_cycle = is_over and was_over and abs(reset_epoch - over[wid]) > WATCH_SAME_CYCLE
        if is_over:
            over[wid] = reset_epoch
        else:
            over.pop(wid, None)
        if is_over == was_over and not new_cycle:
            continue
        gone, delta = (pace["percent"], pace["delta"]) if pace else (None, None)
        message = "PACE %s %g%% used, " % (name, round(pct, 1))
        if pace:
            message += "%g%% of the window gone, %s " % (gone, "%+g" % delta if delta else "0")
        message += ("over by more than %g" if is_over else "back within %g") % tolerance
        message += " (no reset time)" if reset_epoch is None else " (resets %s)" % local_time(resets)
        events.append(dict(event, event="PACE", over=is_over, elapsedPercent=gone, delta=delta,
                           tolerancePoints=tolerance, message=message))
    return {"fetched": fetched, "over": over, "unknown": unknown}, events


def local_time(iso):
    try:
        t = datetime.strptime(iso, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).astimezone()
    except (TypeError, ValueError, OverflowError, OSError):
        return "no reset time"
    return t.strftime("%Y-%m-%d %H:%M %Z")


def watch_reading_age(provider, now):
    """Seconds since the provider's data was fetched, or None when fetchedAt is
    missing or unparseable (older companions). Last-good data keeps its
    original fetchedAt, so this is the real age of the numbers."""
    fetched = epoch_seconds(provider.get("fetchedAt"))
    return None if fetched is None else max(0.0, now - fetched)


def watch_max_age(poll_seconds):
    """Oldest reading the watch accepts, given /health's pollSeconds: 15 minutes or
    three poll intervals, whichever is longer. None (no age rule) when polling is
    off; the default when the service doesn't report it."""
    if isinstance(poll_seconds, bool) or not isinstance(poll_seconds, (int, float)):
        return WATCH_MAX_READING_AGE
    if poll_seconds <= 0:
        return None
    return max(WATCH_MAX_READING_AGE, 3 * poll_seconds)


def watch_check(snapshot, provider_id, thresholds, now=None, max_age=WATCH_MAX_READING_AGE):
    """One reading -> (state key, events). An event is a dict with `event`
    OK | WARN | LIMIT and a human `message`. The key changes only when a
    line is worth printing: a 10-point step, staleness, or a status change."""
    now = now if now is not None else time.time()
    p = next((x for x in snapshot.get("providers") or [] if x.get("id") == provider_id), None)
    base = {"provider": provider_id, "generatedAt": snapshot.get("generatedAt")}
    if p is None:
        msg = "WARN %s not tracked by Meterkat (disabled or unknown)" % provider_id
        return "absent", [dict(base, event="WARN", message=msg)]
    status = p.get("status")
    if status != "ok":
        msg = "WARN %s status %s: %s" % (provider_id, status, p.get("error") or "")
        return "status-%s" % status, [dict(base, event="WARN", status=status, error=p.get("error"), message=msg)]
    stale = bool(p.get("stale"))
    parts, key, hits = [], [], []
    for w in p.get("windows") or []:
        pct = to_float(w.get("percent")) or 0.0
        kind, label, resets = w.get("kind"), w.get("label") or w.get("id"), w.get("resetsAt")
        reset_epoch = epoch_seconds(resets)
        expired = reset_epoch is not None and reset_epoch <= now
        parts.append("%s %.0f%%%s" % (label, pct, " (expired)" if expired else ""))
        key.append("%s:%d" % (w.get("id"), int(pct // 10)))
        limit = threshold_for(thresholds, kind)
        if limit is not None and pct >= limit and not expired:
            hits.append(dict(base, event="LIMIT", kind=kind, windowId=w.get("id"), label=label,
                             percent=pct, threshold=limit, resetsAt=resets, stale=stale,
                             message="LIMIT %s %s (%s) %.0f%% >= %.0f%%, resets %s (resetsAt %s)"
                                     % (provider_id, kind, label, pct, limit, local_time(resets), resets)))
    if hits:
        return "limit", hits
    age = watch_reading_age(p, now)
    old = not stale and max_age is not None and age is not None and age > max_age
    if old:
        msg = "WARN %s reading is %d min old: %s" % (provider_id, age // 60, ", ".join(parts) or "no limits reported")
        readings = [{"kind": w.get("kind"), "windowId": w.get("id"), "label": w.get("label"),
                     "percent": to_float(w.get("percent")) or 0.0, "resetsAt": w.get("resetsAt")}
                    for w in p.get("windows") or []]
        return "|".join(key) + (" stale" if stale else "") + " old", [
            dict(base, event="WARN", stale=stale, error=p.get("error"), readingAgeSeconds=int(age),
                  windows=readings, message=msg)]
    suffix = " STALE" if stale else ""
    if stale and p.get("error"):
        suffix += " (%s)" % p["error"]
    msg = "OK %s%s: %s" % (provider_id, suffix, ", ".join(parts) or "no limits reported")
    readings = [{"kind": w.get("kind"), "windowId": w.get("id"), "label": w.get("label"),
                 "percent": to_float(w.get("percent")) or 0.0, "resetsAt": w.get("resetsAt")}
                for w in p.get("windows") or []]
    return "|".join(key) + (" stale" if stale else ""), [dict(base, event="OK", stale=stale, error=p.get("error"),
                                                              windows=readings, message=msg)]


def watch_no_reading(snapshot, provider_id, max_age=WATCH_MAX_READING_AGE, now=None):
    """True when the snapshot can't show this provider is below its limits:
    absent, status not ok, stale, no windows, or every window already reset."""
    p = next((x for x in snapshot.get("providers") or [] if x.get("id") == provider_id), None)
    if p is None or p.get("status") != "ok" or p.get("stale"):
        return True
    now = now if now is not None else time.time()
    age = watch_reading_age(p, now)
    if max_age is not None and age is not None and age > max_age:
        return True
    resets = [epoch_seconds(w.get("resetsAt")) for w in p.get("windows") or []]
    return all(r is not None and r <= now for r in resets)


def watch_provider_list(value):
    """argparse type for --provider: one id or a comma list. Returns a list of ids."""
    ids = [x.strip() for x in value.split(",")]
    for pid in ids:
        if pid not in PROVIDER_IDS:
            raise argparse.ArgumentTypeError("invalid provider %r (choose from %s)" % (pid, ", ".join(PROVIDER_IDS)))
    return ids


def watch_providers(args):
    """The providers to watch, in the order given, each once. Default claude."""
    out = []
    for group in args.provider or [["claude"]]:
        for pid in group:
            if pid not in out:
                out.append(pid)
    return out


def watch_accounts(snapshot, history, provider_id, account=None):
    """(snapshot, history, the account's name) with only one account of `provider_id` left in both: the
    primary one, or the one `account` means. The name is None when there is only one to pick from and
    none was asked for."""
    entries = [p for p in snapshot.get("providers") or [] if p.get("id") == provider_id]
    chosen = pick_accounts(entries, account)[:1] if account else entries[:1]
    name = (chosen[0].get("account") or "primary account") if chosen and (len(entries) > 1 or account) else None
    others = [p for p in snapshot.get("providers") or [] if p.get("id") != provider_id]
    if history is not None and chosen:
        mine = [s for s in history_series(history) if s.get("provider") == provider_id
                and (s.get("account") or None) == (chosen[0].get("account") or None)]
        # A companion before 2.5.47 has one account and doesn't name it.
        mine = mine or [s for s in history.get("series") or [] if isinstance(s, dict) and "account" not in s]
        history = dict(history, series=mine)
    return dict(snapshot, providers=others + chosen), history, name


class WatchStopped(BaseException):
    """Raised by cmd_watch's signal handlers; BaseException so no `except Exception` swallows it."""

    def __init__(self, signum):
        BaseException.__init__(self, signum)
        self.signum = signum


WATCH_STOP_SIGNALS = ("SIGINT", "SIGTERM", "SIGHUP")


def cmd_watch(args, cfg):
    """Run the watch; on SIGINT/SIGTERM/SIGHUP exit 128+signal with one stderr line, never a traceback.

    A reader that went away (BrokenPipeError on stdout) exits 141 quietly. With `--once`, exit 5
    means over a `--rate` threshold and 6 over `--pace`.
    """
    def on_signal(signum, frame):
        raise WatchStopped(signum)

    previous = {}
    for name in WATCH_STOP_SIGNALS:
        signum = getattr(signal, name, None)
        if signum is None:
            continue
        try:
            previous[signum] = signal.signal(signum, on_signal)
        except (ValueError, OSError):  # not the main thread
            pass
    try:
        return _watch_loop(args, cfg)
    except (WatchStopped, KeyboardInterrupt) as e:
        signum = e.signum if isinstance(e, WatchStopped) else signal.SIGINT
        try:
            print("meterkat watch: stopped", file=sys.stderr, flush=True)
        except Exception:
            pass
        return 128 + int(signum)
    except BrokenPipeError:
        try:  # keep the interpreter's exit flush from failing on the dead pipe
            os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
        except Exception:
            pass
        return 128 + int(signal.SIGPIPE) if hasattr(signal, "SIGPIPE") else 141
    finally:
        for signum, handler in previous.items():
            try:
                signal.signal(signum, handler if handler is not None else signal.SIG_DFL)
            except (ValueError, OSError):
                pass


def _watch_loop(args, cfg):
    try:
        thresholds = parse_thresholds(args.at)
    except ValueError as e:
        print("meterkat watch: %s" % e, file=sys.stderr)
        return 2
    try:
        rates = parse_rates(args.rate)
        pace_tolerance = parse_pace(args.pace)
    except ValueError as e:
        print("meterkat watch: %s" % e, file=sys.stderr)
        return 2
    rate_on = any(v is not None for v in rates.values())
    rate_over = set()     # (provider, window id) currently over a rate threshold: RATE printed once per episode
    rate_failed = False
    pace_states = {}      # provider -> watch_pace_check's state after the last poll
    providers = watch_providers(args)
    if args.account is not None and (len(providers) > 1 or not args.account.strip()):
        print("meterkat watch: --account needs a name and exactly one --provider", file=sys.stderr)
        return 2
    label = ",".join(providers)
    port = args.port or cfg["port"]
    since, warned_poll, errored = None, False, False
    states = {}        # provider -> last state key printed
    names = {}         # provider -> the account being watched, when there is a choice
    tripped = set()    # providers that reached a threshold (continuous mode)
    max_age = WATCH_MAX_READING_AGE
    history_query = "/v1/history?recent=%d" % math.ceil(max([v[1] for v in rates.values() if v is not None] or [0]))

    def emit(events):
        for ev in events:
            name = names.get(ev["provider"])
            if name:
                ev = dict(ev, account=name,
                          message=ev["message"].replace(ev["provider"], "%s (%s)" % (ev["provider"], name), 1))
            line = json.dumps({k: v for k, v in ev.items() if k != "message"}) if args.json else ev["message"]
            print(line, flush=True)

    while True:
        path = "/v1/usage"
        if since is not None:
            path += "?since=%s&wait=%d" % (urllib.parse.quote(since), WATCH_WAIT_SECONDS)
        started = time.monotonic()
        code, snapshot = local_get(port, path, cfg["token"], timeout=WATCH_WAIT_SECONDS + HTTP_TIMEOUT + 5)
        if code != 200 or not isinstance(snapshot, dict):
            why = ("the running companion rejected the token; run `meterkat restart`" if code == 401
                   else "usage unavailable on 127.0.0.1:%d; run `meterkat status`" % port)
            if not errored:
                emit([{"event": "ERROR", "provider": label, "message": "ERROR %s" % why}])
            errored, since = True, None
            states = {}
            if args.once:
                return 1
            time.sleep(WATCH_FALLBACK_SLEEP)
            continue
        errored = False
        if not warned_poll:
            warned_poll = True
            _, health = local_get(port, "/health")
            if isinstance(health, dict):
                max_age = watch_max_age(health.get("pollSeconds"))
            if isinstance(health, dict) and health.get("pollSeconds") == 0:
                emit([{"event": "WARN", "provider": label,
                       "message": "WARN the service runs with --poll-seconds 0; "
                                  "readings update only when a client asks"}])
        any_limit, any_no_reading = False, False
        for pid in providers:
            if pid in tripped:
                continue
            matches = pick_accounts([p for p in snapshot.get("providers") or [] if p.get("id") == pid],
                                    args.account) if args.account else []
            if len(matches) > 1:
                print("meterkat watch: %d accounts match %r; use a full email or accountId"
                      % (len(matches), args.account), file=sys.stderr)
                return 2
            picked, _, name = watch_accounts(snapshot, None, pid, args.account)
            if name != names.get(pid):
                states.pop(pid, None)
                pace_states.pop(pid, None)
                rate_over = {k for k in rate_over if k[0] != pid}
            names[pid] = name
            key, events = watch_check(picked, pid, thresholds, max_age=max_age)
            if key == "absent" and args.account:
                events = [dict(ev, message="WARN %s has no account matching %r" % (pid, args.account)) for ev in events]
            no_reading = args.once and key != "limit" and watch_no_reading(picked, pid, max_age)
            if no_reading:  # exit 4 must not come with an OK line
                events = [dict(ev, event="WARN", message="WARN no usable reading: %s" % ev["message"][len("OK "):])
                          if ev["event"] == "OK" else ev for ev in events]
            if key != states.get(pid):
                emit(events)
            states[pid] = key
            if key == "limit":
                any_limit = True
                tripped.add(pid)
            elif no_reading:
                any_no_reading = True
        any_rate = False
        if rate_on:
            history = None
            code, body = local_get(port, history_query, cfg["token"], timeout=HTTP_TIMEOUT + 5)
            if code == 200 and isinstance(body, dict):
                history, rate_failed = body, False
            elif not rate_failed or args.once:
                rate_failed = True
                if args.once:  # a rate guard that couldn't run is unknown, not safe
                    any_no_reading = True
                emit([{"event": "WARN", "provider": label,
                       "message": "WARN rate unavailable: could not read /v1/history on 127.0.0.1:%d" % port}])
            if history is not None:
                for pid in providers:
                    if pid in tripped:
                        continue
                    picked, own_history, _ = watch_accounts(snapshot, history, pid, args.account)
                    verdicts, trips = watch_rate_check(picked, own_history, pid, rates)
                    fresh = []
                    for ev in trips:
                        if (pid, ev["windowId"]) not in rate_over:
                            fresh.append(ev)
                    # a window with no verdict this poll (reset, too few points) ends its episode
                    rate_over = {k for k in rate_over if k[0] != pid} | {
                        (pid, wid) for wid, over in verdicts.items() if over}
                    any_rate = any_rate or any(verdicts.values())
                    emit(fresh)
        any_pace = False
        if pace_tolerance is not None:
            for pid in providers:
                if pid in tripped:
                    continue
                picked = watch_accounts(snapshot, None, pid, args.account)[0]
                pace_states[pid], events = watch_pace_check(picked, pid, pace_tolerance, pace_states.get(pid),
                                                            max_age=max_age)
                any_pace = any_pace or bool(pace_states[pid]["over"])
                any_no_reading = any_no_reading or bool(pace_states[pid]["unknown"])
                emit(events)
        if args.once:
            if any_limit:
                return WATCH_LIMIT_EXIT
            if any_rate:
                return WATCH_RATE_EXIT
            if any_pace:
                return WATCH_PACE_EXIT
            return WATCH_NO_READING_EXIT if any_no_reading else 0
        if len(tripped) == len(providers) or (any_limit and args.exit_on_any):
            return WATCH_LIMIT_EXIT
        generated = snapshot.get("generatedAt")
        if since is not None and generated == since and time.monotonic() - started < 1:
            time.sleep(WATCH_FALLBACK_SLEEP)  # a companion without long-poll support
        since = generated


def service_state():
    """Return (installed, running, detail) for the background service."""
    if IS_MAC:
        out = run_cmd(["launchctl", "print", "gui/%d/%s" % (os.getuid(), LAUNCHD_LABEL)])
        if out is None:
            return os.path.exists(LAUNCHD_PLIST), False, "launchd %s: not loaded" % LAUNCHD_LABEL
        state = re.search(r"^\s*state = (.+)$", out, re.M)
        pid = re.search(r"^\s*pid = (\d+)", out, re.M)
        state = state.group(1).strip() if state else "loaded"
        detail = "launchd %s: %s" % (LAUNCHD_LABEL, state) + (", pid %s" % pid.group(1) if pid else "")
        return True, state == "running", detail
    if sys.platform.startswith("linux"):
        try:
            res = subprocess.run(["systemctl", "--user", "is-active", SYSTEMD_UNIT_NAME],
                                 stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=5)
            state = res.stdout.decode("utf-8", "replace").strip() or "unknown"
        except Exception:
            state = "systemctl unavailable"
        return os.path.exists(SYSTEMD_UNIT), state == "active", "systemd --user %s: %s" % (SYSTEMD_UNIT_NAME, state)
    if os.name == "nt":
        return False, False, "Windows foreground mode"
    return False, False, "unsupported platform"


def local_get(port, path, token=None, timeout=3, host="127.0.0.1"):
    """GET from the local service, bypassing proxies. Returns (status or None, json or None)."""
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    authority = "[%s]" % host if ":" in host else host
    req = urllib.request.Request("http://%s:%d%s" % (authority, port, path))
    if token:
        req.add_header("Authorization", "Bearer " + token)
        local_key = devices.read_config(CONFIG_PATH).get("localKey")
        if local_key:
            req.add_header(LOCAL_HEADER, local_key)
    try:
        with opener.open(req, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        return e.code, None
    except Exception:
        return None, None


def _time_left(iso):
    try:
        reset = datetime.strptime(iso, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        return None
    mins = int((reset - datetime.now(timezone.utc)).total_seconds() // 60)
    if mins <= 0:
        return None
    if mins >= 1440:
        return "%dd %dh" % (mins // 1440, mins % 1440 // 60)
    return "%dh %dm" % (mins // 60, mins % 60) if mins >= 60 else "%dm" % mins


def usage_summary(provider, with_account=False):
    head = str(provider.get("name") or provider.get("id"))
    if with_account and provider.get("account"):
        head += " %s" % provider["account"]
    if provider.get("planName") or provider.get("plan"):
        head += " (%s)" % (provider.get("planName") or provider["plan"])
    if provider.get("status") != "ok":
        return "%s: %s" % (head, provider.get("error") or provider.get("status"))
    if provider.get("stale"):
        fetched = epoch_seconds(provider.get("fetchedAt"))
        if fetched is not None:
            head += " [stale, from %s]" % relative_age(time.time() - fetched)
    parts = []
    for w in provider.get("windows") or []:
        part = "%s %.0f%%" % (w.get("label"), to_float(w.get("percent")) or 0)
        left = _time_left(w.get("resetsAt"))
        if left:
            part += " (resets in %s)" % left
        parts.append(part)
    return "%s: %s" % (head, ", ".join(parts) or "no limits reported")


def cmd_status(args, cfg):
    port = args.port or cfg["port"]
    installed, running, detail = service_state()
    print("meterkat %s (%s)" % (VERSION, os.path.realpath(__file__)))
    state = "running" if running else ("installed, not running" if installed else "not installed")
    print("Service:  %s (%s)" % (state, detail))
    if IS_MAC:
        app = find_mac_app()
        login = "opens at login" if os.path.exists(MENUBAR_PLIST) else "not a login item"
        print("Mac app:  %s" % ("%s, %s" % (app, login) if app else "not installed"))
    code, health = local_get(port, "/health")
    if code != 200:
        print("Health:   nothing answering on 127.0.0.1:%d" % port)
        return 1
    print("Health:   ok on 127.0.0.1:%d (companion %s)" % (port, (health or {}).get("version", "1.0")))
    code, snap = local_get(port, "/v1/usage", cfg["token"], timeout=HTTP_TIMEOUT + 5)
    if code == 401:
        print("Usage:    401, the running companion has a different token; run `meterkat restart`.")
        return 1
    if code != 200 or not isinstance(snap, dict):
        print("Usage:    request failed (%s)" % (code or "no response"))
        return 1
    ids = [p.get("id") for p in snap.get("providers") or []]
    for p in snap.get("providers") or []:
        print("  " + usage_summary(p, with_account=ids.count(p.get("id")) > 1))
    disabled = disabled_providers(cfg)
    for pid, name, _ in PROVIDERS:
        if pid in disabled:
            print("  %s: disabled (meterkat config enable %s)" % (name, pid))
    return 0


def migrate_launchd_priority():
    """Switch an installed LaunchAgent from ProcessType Background to Standard and reload it.

    Returns None when nothing was changed (the caller restarts as usual), True when the service
    is running afterwards (switched, or restored to the old plist after a failed reload), and
    False when the reload failed and the old plist could not be brought back either.
    Only a plist whose ProcessType is exactly "Background" is touched; every other key stays.
    """
    if not IS_MAC:
        return None
    try:
        with open(LAUNCHD_PLIST, "rb") as f:
            plist = plistlib.load(f)
    except Exception:  # missing, unreadable or truncated (expat errors aren't ValueErrors)
        return None
    if not isinstance(plist, dict) or plist.get("ProcessType") != "Background":
        return None
    original = dict(plist)
    switched = dict(plist, ProcessType="Standard")
    try:
        ok = _launchd_load(LAUNCHD_LABEL, LAUNCHD_PLIST, switched) == 0 and _kickstart(force=False)
    except Exception:
        ok = False
    if ok:
        print("Switched the service to standard priority (background priority delayed its start by a minute).")
        return True
    # The job may be unloaded now. Put the old plist back if we can; either way finish by
    # bootstrapping whatever valid plist is on disk (writes are atomic) and starting it.
    try:
        restored = _launchd_load(LAUNCHD_LABEL, LAUNCHD_PLIST, original) == 0 and _kickstart()
    except Exception:
        restored = False
    if not restored:
        try:
            restored = _launchd_bootstrap(LAUNCHD_LABEL, LAUNCHD_PLIST) == 0 and _kickstart()
        except Exception:
            restored = False
    if restored:
        print("The priority switch failed; the service was restored as it was.")
    else:
        print("The priority switch failed and the service isn't running; run `meterkat install`.")
    return restored


def _kickstart(force=True):
    """`launchctl kickstart` the service (-k restarts a running one). True on success."""
    cmd = ["launchctl", "kickstart"] + (["-k"] if force else []) + ["gui/%d/%s" % (os.getuid(), LAUNCHD_LABEL)]
    return subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def restart_service():
    """Restart the installed service so it picks up a new token. False if not installed."""
    try:
        if IS_MAC and os.path.exists(LAUNCHD_PLIST):
            migrated = migrate_launchd_priority()
            if migrated is not None:  # the reload already restarted it
                return migrated
            cmd = ["launchctl", "kickstart", "-k", "gui/%d/%s" % (os.getuid(), LAUNCHD_LABEL)]
        elif sys.platform.startswith("linux") and os.path.exists(SYSTEMD_UNIT):
            cmd = ["systemctl", "--user", "restart", SYSTEMD_UNIT_NAME]
        else:
            return False
        return subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
    except OSError:
        return False


def cmd_restart(args, cfg):
    if restart_service():
        print("Restarted the background service.")
        return 0
    print("The background service isn't installed or failed to restart; see `meterkat status`.")
    return 1


def installed_files_match(src):
    """True when the companion modules in the checkout `src` are the ones installed here."""
    here = os.path.dirname(os.path.realpath(__file__))
    names = [n for n in os.listdir(src) if n.endswith(".py") and not n.startswith("test_")]
    for name in names:
        try:
            with open(os.path.join(src, name), "rb") as a, open(os.path.join(here, name), "rb") as b:
                if a.read() != b.read():
                    return False
        except OSError:
            return False
    return bool(names)


def source_version(path):
    try:
        with open(path) as f:
            match = re.search(r'^VERSION = "([^"]+)"', f.read(), re.M)
    except OSError:
        return None
    return match.group(1) if match else None


def cmd_update(args, cfg):
    """Pull the checkout install.sh was run from, copy it in again, and restart the service."""
    src = args.source
    if not src:
        try:
            with open(os.path.join(os.path.dirname(os.path.realpath(__file__)), "source")) as f:
                src = f.read().strip()
        except OSError:
            pass
    if not src:
        print("This install doesn't record where it came from (installed before 1.9.0).")
        print("Run ./companion/install.sh once from your checkout, or `meterkat update --from PATH`.")
        return 1
    if src == "app":
        print("Open Meterkat and check for updates in Settings.")
        return 0
    if src == "release":
        bootstrap = os.path.join(os.path.dirname(os.path.realpath(__file__)), "bootstrap.sh")
        if subprocess.run(["/bin/sh", bootstrap, "--files-only"]).returncode != 0:
            print("Release update failed; the installed files may need reinstalling.")
            return 1
        print("Updated from the latest published release.")
        if os.path.exists(LAUNCHD_PLIST if IS_MAC else SYSTEMD_UNIT):
            if not restart_service():
                print("The service failed to restart; see `meterkat status`.")
                return 1
            print("Restarted the background service.")
        return 0
    src = os.path.abspath(os.path.expanduser(src))
    if os.path.isfile(os.path.join(src, "companion", "install.sh")):
        src = os.path.join(src, "companion")  # --from the repo root
    installer = os.path.join(src, "install.sh")
    if not os.path.isfile(installer):
        print("No install.sh in %s. Point `meterkat update --from` at the repo's companion folder." % src)
        return 1
    git = shutil.which("git")
    inside = run_cmd([git, "-C", src, "rev-parse", "--is-inside-work-tree"]) if git else None
    in_checkout = (inside or "").strip() == "true"
    if in_checkout and not args.no_pull:
        print("Pulling %s" % src, flush=True)
        if subprocess.run([git, "-C", src, "pull", "--ff-only"]).returncode != 0:
            print("git pull failed. Fix the checkout, or run `meterkat update --no-pull` to install it as is.")
            return 1
    new_version = source_version(os.path.join(src, "meterkat.py")) or "?"
    if installed_files_match(src) and not args.force:
        print("Already up to date (meterkat %s)." % VERSION)
        return 0
    # The new install.sh knows which files the new version needs.
    if subprocess.run(["/bin/sh", installer, "--files-only"]).returncode != 0:
        print("install.sh failed; the previous version may be partly replaced. Run it again by hand:")
        print("  %s" % installer)
        return 1
    if new_version == VERSION:
        print("Reinstalled meterkat %s from %s" % (VERSION, src))
    else:
        print("Updated meterkat %s -> %s" % (VERSION, new_version))
    if not os.path.exists(LAUNCHD_PLIST if IS_MAC else SYSTEMD_UNIT):
        print("The background service isn't installed; run `meterkat install` to start it.")
        return 0
    if not restart_service():
        print("The service failed to restart; see `meterkat status`.")
        return 1
    print("Restarted the background service.")
    return 0


def token_still_works(port, token, tries=6):
    """True when the companion on this machine goes on accepting `token` for a few seconds."""
    for i in range(tries):
        if local_get(port, "/v1/me", token)[0] != 200:
            return False
        if i < tries - 1:
            time.sleep(0.5)
    return True


def set_named_key(cfg, pid, name, key):
    """Save `key` under `name` in `cfg`, replacing one with the same name in any case; None deletes it.
    Returns whether there was one."""
    old = named_keys(pid, cfg)
    keys = {n: k for n, k in old.items() if n.lower() != name.lower()}
    existed = len(keys) != len(old)
    if key is not None:
        keys[name] = key
    saved = cfg.get("accountKeys") if isinstance(cfg.get("accountKeys"), dict) else {}
    saved = {p: k for p, k in dict(saved, **{pid: keys}).items() if k}
    cfg.pop("accountKeys", None)
    if saved:
        cfg["accountKeys"] = saved
    return existed


def cmd_config(args, cfg):
    action = getattr(args, "config_action", None) or "show"
    if action in ("enable", "disable"):
        disabled = disabled_providers(cfg)
        if action == "disable":
            disabled.add(args.provider)
        else:
            disabled.discard(args.provider)
        if disabled:
            cfg["disabledProviders"] = [pid for pid in PROVIDER_IDS if pid in disabled]
        else:
            cfg.pop("disabledProviders", None)
        save_config(cfg)
        name = next(n for pid, n, _ in PROVIDERS if pid == args.provider)
        print("%s %sd." % (name, action))
        print("The running service picks this up within a couple of minutes (or run `meterkat restart`).")
        return 0
    if action == "set":
        url = normalize_base_url(args.url)
        try:
            parts = urllib.parse.urlsplit(url or "")
            parts.port  # raises ValueError on a bad port
        except ValueError:
            parts = None
        if not parts or not parts.hostname or parts.scheme not in ("http", "https"):
            print("Not a valid http(s) URL: %s" % args.url)
            return 1
        if parts.scheme == "http" and parts.port is None:
            # A bare host means this companion, not port 80 (write :80 explicitly for a proxy).
            url = urllib.parse.urlunsplit(parts._replace(netloc="%s:%d" % (parts.netloc, cfg["port"])))
        cfg[URL_KEYS[args.key]] = url
        save_config(cfg)
        print("%s set to %s" % (args.key, url))
        print("Re-pair the phone to use it: meterkat pair")
        return 0
    if action == "unset":
        cfg.pop(URL_KEYS[args.key], None)
        save_config(cfg)
        print("%s is auto-detected again. Re-pair the phone to use it: meterkat pair" % args.key)
        return 0
    if action in ("set-key", "unset-key") and args.name is None and args.provider not in API_KEY_KEYS:
        print("%s's first key comes from its CLI; give this one a --name." % args.provider)
        return 2
    if action == "set-key":
        name = next(n for pid, n, _ in PROVIDERS if pid == args.provider)
        label = " ".join((args.name or "").split())
        if args.name is not None:
            if not label or label.lower() == FIRST_ACCOUNT:
                print("Give the account another name; nothing saved.")
                return 2
            if not DETECTORS[args.provider]()[0]:
                print("Set up the first %s account before adding another; nothing saved." % name)
                return 1
        # A prompt keeps the key out of the shell history; piped input works too.
        if sys.stdin.isatty():
            key = getpass.getpass("%s %s: " % (name, "token" if args.provider == "copilot" else "API key"))
        else:
            key = sys.stdin.readline()
        key = key.strip()
        if not key:
            print("No key given; nothing saved.")
            return 1
        if not usable_key(key):
            print("That key has characters a key can't have, such as a space or a line break. Copy it again; nothing saved.")
            return 1
        if label:
            first = NAMED_KEYS[args.provider]
            if key in [k for n, k in named_keys(args.provider, cfg).items() if n.lower() != label.lower()] + \
                    ([first()] if first else []):
                print("Another account already uses this key; nothing saved.")
                return 1
            set_named_key(cfg, args.provider, label, key)
        else:
            cfg[API_KEY_KEYS[args.provider]] = key
        save_config(cfg)
        print("Saved the %s key %s%s to %s (mode 600)." % (name, mask_token(key), ' as "%s"' % label if label else "",
                                                         CONFIG_PATH))
        print("The running service picks it up within a couple of minutes (or run `meterkat restart`).")
        return 0
    if action == "unset-key":
        name = next(n for pid, n, _ in PROVIDERS if pid == args.provider)
        if args.name is not None:
            label = " ".join(args.name.split())
            if not set_named_key(cfg, args.provider, label, None):
                print('No %s key is saved as "%s".' % (name, label))
                return 1
        else:
            cfg.pop(API_KEY_KEYS[args.provider], None)
        save_config(cfg)
        print("Deleted the saved %s key%s." % (name, ' "%s"' % label if args.name is not None else ""))
        return 0
    if action in ("add-folder", "remove-folder"):
        folder = os.path.abspath(os.path.expanduser(args.folder))
        folders = cfg.get("accountFolders") if isinstance(cfg.get("accountFolders"), dict) else {}
        listed = [p for p in folders.get(args.provider) or [] if os.path.expanduser(str(p)) != folder]
        if action == "add-folder":
            if args.provider in ACCOUNT_FOLDERS:
                found = ACCOUNT_FOLDERS[args.provider][2](folder) not in (None, UNREADABLE)
            else:
                found = bool(ADDED_FOLDERS[args.provider](folder))
            if not found:
                print("No sign-in found in %s; nothing saved." % tilde(folder))
                return 1
            listed.append(folder)
        folders = {k: v for k, v in dict(folders, **{args.provider: listed}).items() if v}
        cfg.pop("accountFolders", None)
        if folders:
            cfg["accountFolders"] = folders
        save_config(cfg)
        print("%s %s." % ("Tracking the account in" if action == "add-folder" else "Forgot", tilde(folder)))
        print("The running service picks this up within a couple of minutes (or run `meterkat restart`).")
        return 0
    if action in ("hide-account", "show-account"):
        provider = next(p for p in detect_providers(cfg) if p["id"] == args.provider)
        account = next((a for a in provider["accounts"] if a["id"] == args.account), None)
        if account is None:
            print("%s has no account %s. `meterkat detect --json` lists them." % (provider["name"], args.account))
            return 1
        ids = hidden_accounts(args.provider, cfg) - {args.account}
        if action == "hide-account":
            if not [a for a in provider["accounts"] if a["id"] != args.account and not a["hidden"]]:
                print("This is the only account shown. To hide it, turn off %s." % provider["name"])
                return 1
            ids.add(args.account)
        hidden = cfg.get("hiddenAccounts") if isinstance(cfg.get("hiddenAccounts"), dict) else {}
        hidden = {k: v for k, v in dict(hidden, **{args.provider: sorted(ids)}).items() if v}
        cfg.pop("hiddenAccounts", None)
        if hidden:
            cfg["hiddenAccounts"] = hidden
        save_config(cfg)
        print("%s %s." % (account["name"], "is hidden" if action == "hide-account" else "is shown again"))
        print("The running service picks this up within a couple of minutes (or run `meterkat restart`).")
        return 0
    if action == "announce":
        if args.state == "off":
            cfg["announce"] = False
        else:
            cfg.pop("announce", None)
        save_config(cfg)
        print("Local-network announcement %s." % ("turned off" if args.state == "off" else "turned on"))
        print("It applies after `meterkat restart`.")
        return 0
    if action == "behind-proxy":
        if args.state == "auto":
            cfg.pop("behindProxy", None)
        else:
            cfg["behindProxy"] = args.state == "on"
        save_config(cfg, changing=("behindProxy",))
        print("behind-proxy is %s%s." % (args.state, "" if args.state != "auto" else
                                         ": %s for now" % ("on" if behind_proxy(cfg) else "off")))
        return 0
    if action == "rotate-token":
        old_token = cfg["token"]
        cfg["token"] = secrets.token_urlsafe(24)
        save_config(cfg, changing=("token",))
        print("New token %s saved to %s" % (mask_token(cfg["token"]), CONFIG_PATH))
        restarted = restart_service()
        if restarted:
            print("Restarted the background service with the new token.")
        if token_still_works(cfg["port"], old_token):
            print("The OLD token still works: a companion on port %d is still using it." % cfg["port"])
            print("Stop it (a `meterkat serve` in a terminal, for example), then run `meterkat restart`.")
            return 1
        if not restarted and os.path.exists(LAUNCHD_PLIST if IS_MAC else SYSTEMD_UNIT):
            print("The background service did not restart; run `meterkat restart`, then `meterkat status`.")
            return 1
        if not restarted:
            print("A running `meterkat serve` from 2.5.36 or later uses the new token by itself; restart an older one.")
        print("Re-pair the phone: meterkat pair (or open the Meterkat Mac app).")
        return 0
    info = pairing_info(cfg, args.port or cfg["port"], args.host)
    print("Config:     %s" % CONFIG_PATH)
    print("token:      %s" % mask_token(cfg["token"]))
    print("port:       %s" % cfg["port"])
    for name, key, kind in (("local-url", "localURL", "local"), ("remote-url", "remoteURL", "remote")):
        source = "set" if normalize_base_url(cfg.get(key)) else "auto-detected"
        print("%-11s %s (%s)" % (name + ":", info[kind] or "none", source))
    for pid, key in sorted(API_KEY_KEYS.items()):
        saved = cfg.get(key)
        print("%-11s %s" % (pid + ":", "key %s saved" % mask_token(saved) if saved else "no saved key"))
    for pid in sorted(NAMED_KEYS):
        for label, key in named_keys(pid, cfg).items():
            print('%-11s key %s saved as "%s"' % (pid + ":", mask_token(key), label))
    disabled = disabled_providers(cfg)
    print("providers:  %s" % ", ".join("%s (%s)" % (pid, "disabled" if pid in disabled else "enabled")
                                       for pid in PROVIDER_IDS))
    return 0


# --------------------------------------------------------------------------
# setup: the terminal version of the Mac app's first-run setup
# --------------------------------------------------------------------------

def ensure_user_bus_env():
    """`systemctl --user` finds the user's systemd through $XDG_RUNTIME_DIR, which shells outside a
    login session (su, some IDE terminals) don't set. The directory is /run/user/<uid> whenever the
    user's systemd runs, so point at it. Returns False when it isn't running."""
    if os.environ.get("XDG_RUNTIME_DIR"):
        return True
    runtime = "/run/user/%d" % os.getuid()
    if not os.path.isdir(runtime):
        return False
    os.environ["XDG_RUNTIME_DIR"] = runtime
    bus = os.path.join(runtime, "bus")
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS") and os.path.exists(bus):
        os.environ["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=" + bus
    return True


def linger_enabled():
    """True when systemd keeps this user's services running without a login session."""
    user = os.environ.get("USER") or getpass.getuser()
    out = run_cmd(["loginctl", "show-user", user, "--property=Linger"], timeout=5)
    return bool(out) and out.strip() == "Linger=yes"


def ask_yes_no(question, default):
    """Enter (or the end of piped input) takes the default."""
    hint = "[Y/n]" if default else "[y/N]"
    while True:
        try:
            answer = input("%s %s " % (question, paint(hint, DIM))).strip().lower()
        except EOFError:
            print()
            return default
        if not answer:
            return default
        if answer in ("y", "yes"):
            return True
        if answer in ("n", "no"):
            return False
        print("Answer y or n.")


def ask_secret(prompt):
    """Hidden on a terminal; read from stdin when piped. Empty means skip."""
    try:
        if sys.stdin.isatty():
            return getpass.getpass(prompt).strip()
        print(prompt, end="", flush=True)
        line = sys.stdin.readline()
        print()
        return line.strip()
    except EOFError:
        return ""


def wait_for_enter(prompt):
    try:
        input(paint(prompt, DIM))
    except EOFError:
        print()


SETUP_STEPS = ("Providers", "Service", "Pair")


def setup_screen(step, clear):
    """Starts a setup step: a fresh screen on a terminal, a header and where we are in the steps."""
    if clear:
        sys.stdout.write("\033[H\033[2J\033[3J")
    width = min(shutil.get_terminal_size().columns, 100)
    print(paint(" Meterkat ", BOLD, 30, 46) + "  companion setup " + paint("%s on %s" % (VERSION, short_hostname()), DIM))
    trail = []
    for i, name in enumerate(SETUP_STEPS, 1):
        if i < step:
            trail.append(paint("✓ " + name, GREEN))
        elif i == step:
            trail.append(paint("%d %s" % (i, name), BOLD, CYAN))
        else:
            trail.append(paint("%d %s" % (i, name), DIM))
    print(paint(" ─ ", DIM).join(trail))
    print(paint("─" * width, DIM))
    print()


def print_detected(providers):
    width = shutil.get_terminal_size().columns
    print(paint("Found on this machine", BOLD))
    for p in providers:
        if p["found"]:
            print("  %s %-15s %s" % (paint("✓", GREEN), p["name"], paint(fit(p["source"], width - 20), DIM)))
        else:
            print("  %s %s %s" % (paint("·", DIM), paint("%-15s" % p["name"], DIM), paint(fit(p["hint"], width - 20), DIM)))
    print()


def pick_providers(providers, chosen):
    """A checklist: arrow keys or j/k move, Space toggles, a toggles all, Enter confirms. Returns the
    chosen ids, or None when the terminal can't do it."""
    try:
        import termios
        import tty
        fd = sys.stdin.fileno()
        saved = termios.tcgetattr(fd)
    except Exception:  # no termios, or stdin isn't a terminal
        return None
    chosen = set(chosen)
    cursor = 0
    width = shutil.get_terminal_size().columns

    def draw(first):
        if not first:
            sys.stdout.write("\033[%dA" % len(providers))
        for i, p in enumerate(providers):
            here = i == cursor
            box = paint("[✓]", GREEN) if p["id"] in chosen else "[ ]"
            pointer = paint("›", BOLD, CYAN) if here else " "
            name = "%-15s" % p["name"]
            detail = fit(p["source"] if p["found"] else ("not found: " + p["hint"]), width - 26)
            sys.stdout.write("\r\033[K %s %s %s %s\n" % (pointer, box, paint(name, BOLD) if here else name,
                                                        paint(detail, DIM)))
        sys.stdout.flush()

    print(paint("↑/↓ move   Space turn on/off   a all   Enter done", DIM))
    sys.stdout.write("\033[?25l")  # hide the cursor
    try:
        tty.setcbreak(fd)
        draw(True)
        while True:
            key = os.read(fd, 8)
            if key in (b"\r", b"\n"):
                return chosen
            if key in (b"\x1b[A", b"\x1bOA", b"k"):
                cursor = (cursor - 1) % len(providers)
            elif key in (b"\x1b[B", b"\x1bOB", b"j"):
                cursor = (cursor + 1) % len(providers)
            elif key == b" ":
                chosen ^= {providers[cursor]["id"]}
            elif key == b"a":
                every = {p["id"] for p in providers}
                chosen = set() if chosen == every else every
            elif key in (b"\x03", b"\x04"):
                raise KeyboardInterrupt
            draw(False)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)
        sys.stdout.write("\033[?25h")
        sys.stdout.flush()


def ask_providers(providers, suggested, interactive):
    """The providers to track, from the checklist on a terminal and one question each otherwise."""
    print("Choose the providers to track. The ones you turn off aren't checked and don't show up")
    print("in the apps.")
    if interactive:
        chosen = pick_providers(providers, suggested)
        if chosen is not None:
            return chosen
    print("Press Enter for the suggested answer.")
    return {p["id"] for p in providers if ask_yes_no("Track %s?" % p["name"], p["id"] in suggested)}


def cmd_setup(args, cfg):
    """Choose providers (and keys), then install the service and show the pairing code."""
    interactive = not args.yes and sys.stdin.isatty() and sys.stdout.isatty()
    try:
        return _setup(args, cfg, interactive)
    except KeyboardInterrupt:
        sys.stdout.write("\033[?25h\n")
        print("Setup stopped. Run `meterkat setup` to start again.")
        return 130


def _setup(args, cfg, interactive):
    setup_screen(1, interactive)
    print("The companion reads the AI tools you're signed in to on this machine and serves your usage")
    print("to the Meterkat apps. Each provider sign-in is sent only to its own provider.")
    print()
    providers = detect_providers(cfg)
    print_detected(providers)

    found = [p for p in providers if p["found"]]
    # Until something is turned off, suggest what was found; afterwards keep the current choice.
    first_run = all(p["enabled"] for p in providers)
    suggested = {p["id"] for p in providers if (p["found"] if first_run else p["enabled"])}
    took_detected = False
    if args.yes:
        chosen = suggested
    elif found and ask_yes_no("Turn on all %d detected provider%s (%s)?" % (
            len(found), "" if len(found) == 1 else "s", ", ".join(p["name"] for p in found)), True):
        chosen = {p["id"] for p in found}
        took_detected = True
    else:
        print()
        chosen = ask_providers(providers, suggested, interactive)

    if not args.yes:
        keyless = [p for p in providers if p["takesKey"] and not p["found"]]
        if took_detected:
            wanted = []
            if keyless and ask_yes_no("Add a key for %s too?" % " or ".join(p["name"] for p in keyless), False):
                wanted = keyless
        else:
            wanted = [p for p in keyless if p["id"] in chosen]
        for p in wanted:
            kind = "token" if p["id"] == "copilot" else "API key"
            key = ask_secret("  %s %s (Enter to skip): " % (p["name"], kind))
            if key and not usable_key(key):
                print("  That key has characters a key can't have, so it wasn't saved. Try again with: "
                      "meterkat config set-key %s" % p["id"])
            elif key:
                cfg[API_KEY_KEYS[p["id"]]] = key
                chosen.add(p["id"])
                print("  Saved %s." % mask_token(key))

    disabled = [pid for pid in PROVIDER_IDS if pid not in chosen]
    if disabled:
        cfg["disabledProviders"] = disabled
    else:
        cfg.pop("disabledProviders", None)
    save_config(cfg)
    tracked = [p["name"] for p in providers if p["id"] in chosen]

    if interactive:
        setup_screen(2, True)
    else:
        print()
    print("%s %s" % (paint("Tracking:", BOLD), ", ".join(tracked) or "nothing yet"))
    print()
    print("The background service serves your usage to the apps. It starts at login and restarts if")
    print("it stops.")
    if not (args.yes or ask_yes_no("Install the background service now?", True)):
        print("Not installed. Run `meterkat install` when you're ready, then `meterkat pair`.")
        return 0
    print()
    code = install(args, cfg, show_pairing=False)
    if code != 0:
        return code
    print()
    print(paint("✓ The service is running.", GREEN))
    if interactive:
        print()
        wait_for_enter("Press Enter to pair your phone...")
        setup_screen(3, True)
    # The QR code has to fit on the screen; `meterkat pair` lists every address.
    print_current_pairing(cfg, cfg["port"], args.host, every_address=False)
    print(paint("You're set.", BOLD) + " `meterkat status` checks the service, `meterkat pair` shows this code")
    print("again, and `meterkat setup` changes the providers.")
    return 0


# --------------------------------------------------------------------------
# install / uninstall
# --------------------------------------------------------------------------

def _service_args(args):
    # No --port: the service reads it from config.json like the Mac app, pair and status.
    # install.sh passes the python3 it found on PATH (/usr/bin/python3, /opt/homebrew/bin/python3).
    # sys.executable is where that resolves to, inside Xcode or a versioned Homebrew keg, which an
    # update can remove.
    python = os.environ.get("METERKAT_PYTHON") or sys.executable
    cmd = [python, os.path.realpath(__file__), "serve"]
    if args.host != "0.0.0.0":
        cmd += ["--host", args.host]
    if args.cache_seconds != DEFAULT_CACHE_SECONDS:
        cmd += ["--cache-seconds", str(args.cache_seconds)]
    if args.poll_seconds != DEFAULT_POLL_SECONDS:
        cmd += ["--poll-seconds", str(args.poll_seconds)]
    return cmd


def installed_service_flags():
    """The --host, --cache-seconds and --poll-seconds the installed service runs with: {name: value}."""
    try:
        if IS_MAC:
            with open(LAUNCHD_PLIST, "rb") as f:
                command = plistlib.load(f)["ProgramArguments"]
        else:
            with open(SYSTEMD_UNIT) as f:
                command = shlex.split(next(line[len("ExecStart="):] for line in f if line.startswith("ExecStart=")))
        words = [str(word) for word in command[command.index("serve") + 1:]]
    except (OSError, ValueError, KeyError, TypeError, AttributeError, StopIteration, plistlib.InvalidFileException):
        return {}
    words = [part for word in words for part in (word.split("=", 1) if word.startswith("--") else [word])]
    flags = dict(zip(words[::2], words[1::2]))
    found = {"host": flags["--host"]} if flags.get("--host") else {}
    for name, flag in (("cache_seconds", "--cache-seconds"), ("poll_seconds", "--poll-seconds")):
        if flags.get(flag, "").isdigit():
            found[name] = int(flags[flag])
    return found


def _service_env(previous=None):
    env = {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
           "PYTHONUNBUFFERED": "1"}
    # No API keys or tokens (OPENCODE_API_KEY, OPENROUTER_API_KEY, ZAI_API_KEY, GH_TOKEN...): the
    # plist/unit would hold the secret. The service reads the tools' own credential files, `gh auth
    # token`, and the keys saved by `meterkat config set-key` (config.json, mode 600).
    for key in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CONFIG_HOME",
                "GH_CONFIG_DIR"):
        value = os.environ.get(key) or (previous or {}).get(key)
        if isinstance(value, str) and value:
            env[key] = value
    return env


def _launchd_load(label, plist_path, plist):
    """Write a LaunchAgent plist and (re)load it. Returns launchctl's exit code."""
    directory = os.path.dirname(plist_path)
    os.makedirs(directory, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=directory, prefix=".meterkat-", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            plistlib.dump(plist, f)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, plist_path)
    except BaseException:
        try:
            os.remove(tmp_path)
        except OSError:
            pass
        raise
    return _launchd_bootstrap(label, plist_path)


SYSTEM_LAUNCH_DIRECTORIES = ("/Library/LaunchAgents", "/Library/LaunchDaemons")


def _app_runtime_root():
    return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "Meterkat", "Python")


def _launch_paths(value, directory=None):
    if isinstance(value, dict):
        directory = value.get("WorkingDirectory", directory)
        value = value.values()
    elif isinstance(value, str):
        yield value
        if os.path.isabs(value):
            yield os.path.realpath(value)
        elif isinstance(directory, str) and os.path.isabs(directory):
            yield os.path.realpath(os.path.join(directory, value))
        return
    elif not isinstance(value, list):
        return
    for child in value:
        yield from _launch_paths(child, directory)


def _app_runtime_references(current):
    with open(LAUNCHD_PLIST, "rb") as file:
        if plistlib.load(file) != current:
            return None
    cli = os.path.expanduser("~/.local/bin/meterkat")
    if os.path.lexists(cli) and not os.path.islink(cli):
        return None
    paths = [os.path.realpath(cli)]
    for directory in (os.path.dirname(LAUNCHD_PLIST), *SYSTEM_LAUNCH_DIRECTORIES):
        if not os.path.isdir(directory):
            continue
        with os.scandir(directory) as entries:
            for entry in entries:
                if entry.name.endswith(".plist"):
                    with open(entry.path, "rb") as file:
                        paths.extend(_launch_paths(plistlib.load(file)))
    return paths


def _prune_app_runtimes(current, previous):
    root = _app_runtime_root()
    active = os.path.dirname(os.path.dirname(current["ProgramArguments"][0]))
    active_build = re.fullmatch(r"(\d+)-(arm64|x86_64)", os.path.basename(active))
    if not active_build or os.path.dirname(active) != root or os.path.realpath(root) != root:
        return
    try:
        older = []
        with os.scandir(root) as entries:
            for entry in entries:
                build = re.fullmatch(r"(\d+)-(arm64|x86_64)", entry.name)
                if build and entry.is_dir(follow_symlinks=False) and int(build[1]) < int(active_build[1]):
                    older.append((int(build[1]), entry.path))
        previous_paths = list(_launch_paths(previous))
        if older and not any(path in ref for _, path in older for ref in previous_paths):
            _, rollback = max(older)
            previous_paths.append(rollback)
        for _, path in older:
            paths = _app_runtime_references(current)
            if paths is None:
                return
            if not any(path in ref for ref in previous_paths + paths):
                shutil.rmtree(path)
    except (OSError, ValueError, plistlib.InvalidFileException):
        print("Meterkat couldn't clean up older runtime copies.")


def _install_app_service(plist, previous, port, host):
    code = _launchd_load(LAUNCHD_LABEL, LAUNCHD_PLIST, plist)
    if code == 0:
        host = {"0.0.0.0": "127.0.0.1", "::": "::1"}.get(host, host)
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            status, health = local_get(port, "/health", timeout=1, host=host)
            if status == 200 and isinstance(health, dict) and health.get("version") == VERSION:
                _prune_app_runtimes(plist, previous)
                return 0
            time.sleep(0.25)
    if previous:
        restored = _launchd_load(LAUNCHD_LABEL, LAUNCHD_PLIST, previous) == 0
        print("Meterkat couldn't start. " + ("Restored the previous service." if restored else
                                             "Couldn't restart the previous service."))
    else:
        uninstall_agent = "gui/%d/%s" % (os.getuid(), LAUNCHD_LABEL)
        subprocess.run(["launchctl", "bootout", uninstall_agent],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.remove(LAUNCHD_PLIST)
        print("Meterkat couldn't start.")
    return 1


def _launchd_bootstrap(label, plist_path):
    """Boot out `label` and bootstrap the plist already on disk. Returns launchctl's exit code."""
    domain = "gui/%d" % os.getuid()
    target = domain + "/" + label
    subprocess.run(["launchctl", "bootout", target],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # bootout returns before the old job is gone; bootstrapping too early
    # fails with "5: Input/output error".
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline and subprocess.run(
            ["launchctl", "print", target],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        time.sleep(0.2)
    code = subprocess.run(["launchctl", "bootstrap", domain, plist_path],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
    if code != 0:  # still finishing; retry once and let the error show
        time.sleep(1)
        code = subprocess.run(["launchctl", "bootstrap", domain, plist_path]).returncode
    return code


def find_mac_app():
    return next((path for path in MAC_APP_PATHS if os.path.isdir(path)), None)


def quit_app(app):
    pattern = app + "/Contents/MacOS/"
    subprocess.run(["pkill", "-f", pattern], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(20):
        if run_cmd(["pgrep", "-f", pattern]) is None:
            return
        time.sleep(0.1)


def install_menubar():
    """Open the Meterkat Mac app at login, replacing the old swiftc-built menu bar app. Failures only warn."""
    app = find_mac_app()
    if not app:
        print("")
        print("The Meterkat Mac app isn't installed, so the menu bar part is skipped.")
        print("Download it, or build it from the repo with Mac/build.sh --install (needs Xcode),")
        print("then run `meterkat install` again.")
        return False
    if os.path.isdir(LEGACY_MENUBAR_APP):
        quit_app(LEGACY_MENUBAR_APP)
        shutil.rmtree(LEGACY_MENUBAR_APP, ignore_errors=True)
        print("Removed the old menu bar app %s" % LEGACY_MENUBAR_APP)
    plist = {
        "Label": MENUBAR_LABEL,
        # --background: start in the menu bar and Dock without opening the window.
        "ProgramArguments": ["/usr/bin/open", "-b", "com.sahil.meterkat.mac", "--args", "--background"],
        "RunAtLoad": True,
    }
    if _launchd_load(MENUBAR_LABEL, MENUBAR_PLIST, plist) != 0:
        print("Warning: could not register %s; open %s yourself instead." % (MENUBAR_LABEL, app))
    subprocess.run(["/usr/bin/open", "-a", app])
    print("%s opens at login" % app)
    return True


def remove_old_install():
    """Stop and delete the pre-2.0 `aiusage` service, CLI, and Mac app. Config is left in place."""
    home = os.path.expanduser("~")
    if IS_MAC:
        domain = "gui/%d" % os.getuid()
        for label in OLD_LAUNCHD_LABELS:
            path = os.path.join(home, "Library", "LaunchAgents", label + ".plist")
            if os.path.exists(path):
                subprocess.run(["launchctl", "bootout", domain + "/" + label],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                os.remove(path)
                print("Removed the old LaunchAgent %s" % label)
        for app in OLD_MAC_APPS:
            if os.path.isdir(app):
                quit_app(app)
                shutil.rmtree(app, ignore_errors=True)
                print("Deleted the old app %s" % app)
    elif sys.platform.startswith("linux"):
        unit = os.path.join(os.path.dirname(SYSTEMD_UNIT), OLD_SYSTEMD_UNIT_NAME)
        if os.path.exists(unit):
            subprocess.run(["systemctl", "--user", "disable", "--now", OLD_SYSTEMD_UNIT_NAME],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            os.remove(unit)
            subprocess.run(["systemctl", "--user", "daemon-reload"])
            print("Removed the old systemd service %s" % OLD_SYSTEMD_UNIT_NAME)
    data = os.environ.get("XDG_DATA_HOME") or os.path.join(home, ".local", "share")
    old_cli = os.path.join(home, ".local", "bin", "aiusage")
    if os.path.islink(old_cli):
        os.remove(old_cli)
    shutil.rmtree(os.path.join(os.path.expanduser(data), "aiusage"), ignore_errors=True)


def wsl_systemd_running():
    try:
        with open("/proc/1/comm") as proc:
            return proc.read().strip() == "systemd"
    except OSError:
        return False


def install(args, cfg, show_pairing=True):
    if not IS_MAC or not os.path.isdir(_app_runtime_root()):
        return _install(args, cfg, show_pairing)
    with devices.file_lock(os.path.join(_app_runtime_root(), "install")):
        result = _install(args, cfg, show_pairing)
        app_cli = os.environ.get("METERKAT_APP_CLI")
        if result == 0 and app_cli:
            cli = os.path.expanduser("~/.local/bin/meterkat")
            staging = cli + "." + uuid.uuid4().hex
            try:
                os.symlink(app_cli, staging)
                os.replace(staging, cli)
            finally:
                if os.path.lexists(staging):
                    os.unlink(staging)
        return result


def _install(args, cfg, show_pairing):
    if wsl_network_mode() and not wsl_systemd_running():
        print("WSL is running without systemd. Run `meterkat serve` in the foreground or enable systemd in /etc/wsl.conf.")
        return 1
    if sys.platform.startswith("linux") and not shutil.which("systemctl"):
        print("systemd not found. Run `meterkat serve` under your init system (or in tmux) instead.")
        return 1
    # A reinstall or a Mac app update passes no flags: keep the ones the service was installed with.
    for name, value in installed_service_flags().items():
        if name in args.defaulted and getattr(args, name) != value:
            setattr(args, name, value)
            print("Keeping --%s %s from the installed service." % (name.replace("_", "-"), value))
    remove_old_install()
    if args.port and args.port != cfg["port"]:
        cfg["port"] = args.port
        save_config(cfg)
        print("Saved port %d to %s" % (args.port, CONFIG_PATH))
    if args.host not in ("0.0.0.0", "::", "127.0.0.1", "::1"):
        print("Warning: with --host %s the Mac app and `meterkat status` (127.0.0.1) can't reach it."
              % args.host)
    if IS_MAC:
        os.makedirs(os.path.dirname(LAUNCHD_LOG), exist_ok=True)
        app_install = bool(os.environ.get("METERKAT_APP_PYTHON"))
        previous = None
        if app_install and os.path.exists(LAUNCHD_PLIST):
            try:
                with open(LAUNCHD_PLIST, "rb") as file:
                    previous = plistlib.load(file)
                if not isinstance(previous, dict):
                    raise ValueError("invalid LaunchAgent")
            except (OSError, ValueError, plistlib.InvalidFileException):
                print("Meterkat couldn't read its current startup settings.")
                return 1
        previous_env = previous.get("EnvironmentVariables") if previous else None
        plist = {
            "Label": LAUNCHD_LABEL,
            "ProgramArguments": _service_args(args),
            "RunAtLoad": True,
            "KeepAlive": True,
            "StandardOutPath": LAUNCHD_LOG,
            "StandardErrorPath": LAUNCHD_LOG,
            "EnvironmentVariables": _service_env(previous_env) if isinstance(previous_env, dict) else _service_env(),
            # Not Background: its QoS throttles Python's startup so the port opens a minute late.
            "ProcessType": "Standard",
        }
        if app_install:
            if _install_app_service(plist, previous, cfg["port"], args.host) != 0:
                return 1
        else:
            code = _launchd_load(LAUNCHD_LABEL, LAUNCHD_PLIST, plist)
            if code != 0:
                print("launchctl bootstrap failed (exit %d). Plist: %s" % (code, LAUNCHD_PLIST))
                return 1
        print("Installed LaunchAgent %s" % LAUNCHD_PLIST)
        print("Logs: %s" % LAUNCHD_LOG)
        if not args.no_menubar:
            install_menubar()
    elif sys.platform.startswith("linux"):
        if not os.environ.get("XDG_RUNTIME_DIR"):
            print("Your user's systemd isn't running (no login session, and linger is off), so the")
            print("service can't be installed. Turn on linger, then run `meterkat install` again:")
            print("  sudo loginctl enable-linger $USER")
            return 1
        os.makedirs(os.path.dirname(SYSTEMD_UNIT), exist_ok=True)
        env_lines = "".join('Environment="%s=%s"\n' % (k, v) for k, v in _service_env().items())
        exec_start = " ".join('"%s"' % a if " " in a else a for a in _service_args(args))
        unit = (
            "[Unit]\n"
            "Description=Meterkat companion\n"
            "After=network-online.target\n\n"
            "[Service]\n"
            "ExecStart=%s\n"
            "%s"
            "Restart=always\n"
            "RestartSec=10\n\n"
            "[Install]\n"
            "WantedBy=default.target\n" % (exec_start, env_lines)
        )
        with open(SYSTEMD_UNIT, "w") as f:
            f.write(unit)
        subprocess.run(["systemctl", "--user", "daemon-reload"])
        subprocess.run(["systemctl", "--user", "enable", SYSTEMD_UNIT_NAME])
        # restart (not just start) so a reinstall picks up the new script
        res = subprocess.run(["systemctl", "--user", "restart", SYSTEMD_UNIT_NAME])
        if res.returncode != 0:
            print("systemctl restart failed (exit %d). Unit: %s" % (res.returncode, SYSTEMD_UNIT))
            return 1
        print("Installed systemd user service %s" % SYSTEMD_UNIT)
        print("Logs: journalctl --user -u %s -f" % SYSTEMD_UNIT_NAME)
        if not linger_enabled():
            print("To keep it running while logged out: sudo loginctl enable-linger $USER")
    else:
        print("install is supported on macOS and Linux only.")
        return 1
    for var, pid in (("OPENROUTER_API_KEY", "openrouter"), ("ZAI_API_KEY", "zai"),
                    ("DEEPSEEK_API_KEY", "deepseek"), ("TOKEN_HARBOR_API_KEY", "tokenharbor")):
        if (os.environ.get(var) or "").strip() and not cfg.get(API_KEY_KEYS[pid]):
            print("")
            print("$%s is set in this shell, but the background service can't see it. Save it:" % var)
            print("  printenv %s | meterkat config set-key %s" % (var, pid))
    if show_pairing and not os.environ.get("METERKAT_APP_PYTHON"):
        print_current_pairing(cfg, cfg["port"], args.host)
    return 0


def uninstall(args, cfg):
    if IS_MAC:
        domain = "gui/%d" % os.getuid()
        for label, path in ((LAUNCHD_LABEL, LAUNCHD_PLIST), (MENUBAR_LABEL, MENUBAR_PLIST)):
            subprocess.run(["launchctl", "bootout", domain + "/" + label],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists(path):
                os.remove(path)
            print("Removed LaunchAgent %s" % label)
        for app in [LEGACY_MENUBAR_APP] + MAC_APP_PATHS:
            if not os.path.isdir(app):
                continue
            quit_app(app)
            if args.purge:
                shutil.rmtree(app)
                print("Deleted %s" % app)
    elif sys.platform.startswith("linux"):
        has_systemctl = bool(shutil.which("systemctl"))
        if has_systemctl:
            subprocess.run(["systemctl", "--user", "disable", "--now", SYSTEMD_UNIT_NAME],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if os.path.exists(SYSTEMD_UNIT):
            os.remove(SYSTEMD_UNIT)
        if has_systemctl:
            subprocess.run(["systemctl", "--user", "daemon-reload"])
        print("Removed systemd user service %s" % SYSTEMD_UNIT_NAME)
    else:
        print("uninstall is supported on macOS and Linux only.")
        return 1
    print("Config (token) kept at %s." % CONFIG_PATH)
    return 0


# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------

def build_parser():
    # Shared flags, accepted before or after the command. SUPPRESS keeps a
    # subcommand from overwriting a value given before it; main() fills defaults.
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--host", default=argparse.SUPPRESS, help="bind address (default 0.0.0.0)")
    common.add_argument("--port", type=int, default=argparse.SUPPRESS,
                        help="port (default: value in config.json, initially %d)" % DEFAULT_PORT)
    common.add_argument("--cache-seconds", type=int, default=argparse.SUPPRESS,
                        help="snapshot cache lifetime in seconds (default %d)" % DEFAULT_CACHE_SECONDS)
    common.add_argument("--poll-seconds", type=int, default=argparse.SUPPRESS,
                        help="background poll interval for the usage history, 0 disables (default %d)"
                        % DEFAULT_POLL_SECONDS)

    parser = argparse.ArgumentParser(
        prog="meterkat", parents=[common],
        description="Serve Claude, ChatGPT, OpenCode Go, OpenRouter, GitHub Copilot, Gemini CLI, "
                    "Cursor, Z.ai and DeepSeek usage to the Meterkat apps.")
    parser.add_argument("--version", action="version", version="meterkat " + VERSION)
    parser.add_argument("--print-pairing", action="store_true", help=argparse.SUPPRESS)  # 1.0 flag
    sub = parser.add_subparsers(dest="command", metavar="command")
    sub.add_parser("serve", parents=[common], help="serve usage to the app (default)")
    p = sub.add_parser("pair", parents=[common], help="print the pairing link and QR code")
    p.add_argument("--png", metavar="PATH", help="also write the QR code to a PNG")
    p.add_argument("--owner", action="store_true",
                   help="make an owner link: the device it pairs can also list and revoke this machine's devices")
    p = sub.add_parser("devices", parents=[common],
                       help="list the devices paired with this companion, or revoke one")
    p.add_argument("--json", action="store_true", help="print JSON (never includes a token)")
    dsub = p.add_subparsers(dest="devices_action", metavar="action")
    d = dsub.add_parser("list", help="list paired devices, newest first (default)")
    d.add_argument("--json", action="store_true", help="print JSON")
    d = dsub.add_parser("revoke", help="revoke one device by id or name; it stops working at once")
    d.add_argument("device", help="the ID or name shown by `meterkat devices`")
    d.add_argument("--yes", "-y", action="store_true", help="don't ask for confirmation")
    sub.add_parser("once", help="fetch usage once and print the JSON snapshot")
    p = sub.add_parser("usage", parents=[common], help="print the running companion's usage JSON",
                       description="Print the running companion's usage JSON. Windows also get `pace` (percent: "
                                   "share of the window's time gone; delta: percent used minus that, in points) "
                                   "and `prediction`, each left out when it can't be worked out.")
    p.add_argument("--provider", choices=PROVIDER_IDS, help="include only this provider in the output")
    p.add_argument("--account", metavar="NAME", help="only the account with this email or accountId (or a part of "
                                                     "the email), when a provider has several")
    p.add_argument("--refresh", action="store_true", help="request a fresh snapshot (rate-limited by the service)")
    p = sub.add_parser("history", parents=[common],
                       help="print usage history and per-window rate projections")
    p.add_argument("--provider", choices=PROVIDER_IDS, help="include only this provider")
    p.add_argument("--window", help="include only this window id, such as five_hour or weekly")
    if internal_build():
        p = sub.add_parser("reset", help="use one saved Codex limit reset, after you confirm it")
        p.add_argument("--account", metavar="NAME", help="which Codex account (default: the primary one)")
    p = sub.add_parser("watch", parents=[common],
                       help="wait until a provider's usage crosses a threshold (exit 3), for agent runs")
    p.add_argument("--provider", action="append", type=watch_provider_list, metavar="ID",
                   help="provider to watch (default claude); repeat or comma-separate to watch several in one "
                        "process: --provider claude --provider openai")
    p.add_argument("--account", metavar="NAME",
                   help="which account to watch when the provider has several: its email, a part of it, or its "
                        "accountId (default: the primary one, from the CLI's own folder). Needs one --provider")
    p.add_argument("--at", action="append", metavar="[KIND=]PCT",
                   help="threshold in percent used: 85 for every kind, or session=85, weekly=95, "
                        "model=off; repeatable (default session=85, others 95)")
    p.add_argument("--rate", action="append", metavar="[KIND=]POINTS/MINUTES",
                   help="burn-rate threshold: 10/10m trips on a rise of 10 points in 10 minutes for every "
                        "kind, or session=10/10m, model=off; repeatable (default: no rate check). Prints "
                        "RATE once per episode and never ends a continuous watch")
    p.add_argument("--pace", nargs="?", const=WATCH_PACE_DEFAULT, metavar="POINTS",
                   help="compare 5-hour (session) and weekly windows, and no others, with an even pace "
                        "(percent used equal to the share of the window's time gone) and print PACE when one "
                        "goes more than POINTS above it, 0 to 100 (default %(const)s), and again when it is "
                        "back within. Never ends a continuous watch (default: no pace check). For agent runs: "
                        "--pace --at 90 --rate 10/10m")
    p.add_argument("--once", action="store_true", help="check once, one line per provider: exit 3 if any is at a "
                                                         "threshold, else 5 if any is over a --rate threshold, "
                                                         "else 6 if any is over --pace, else 4 if any has no usable "
                                                         "reading or a pace that can't be worked out, else 0")
    p.add_argument("--exit-on-any", action="store_true",
                   help="with several providers, exit 3 on the first LIMIT (default: keep watching the others "
                        "and exit 3 when every provider has tripped)")
    p.add_argument("--json", action="store_true", help="print one JSON event per line")
    sub.add_parser("status", parents=[common], help="show whether the service is installed and running")
    p = sub.add_parser("setup", parents=[common],
                       help="choose providers and keys, install the service, and pair (interactive)")
    p.add_argument("--yes", action="store_true", help="take every suggested answer without asking")
    p.add_argument("--no-menubar", action="store_true", help="macOS: don't open the Meterkat app at login")
    p = sub.add_parser("detect", help="show which providers this machine has credentials for (no network)")
    p.add_argument("--json", action="store_true", help="print JSON")
    sub.add_parser("restart", help="restart the background service")
    p = sub.add_parser("update", help="pull the checkout it was installed from, reinstall, and restart the service")
    p.add_argument("--from", dest="source", metavar="PATH",
                   help="install from this checkout (default: the one install.sh last ran from)")
    p.add_argument("--no-pull", action="store_true", help="don't run git pull first")
    p.add_argument("--force", action="store_true", help="reinstall even when nothing changed")
    p = sub.add_parser("config", parents=[common],
                       help="show the config, override URLs, turn providers on/off, save API keys, "
                            "rotate the token")
    csub = p.add_subparsers(dest="config_action", metavar="action")
    csub.add_parser("show", help="show the config with the token masked (default)")
    s = csub.add_parser("set", help="override the local or remote URL used in pairing links")
    s.add_argument("key", choices=sorted(URL_KEYS))
    s.add_argument("url")
    s = csub.add_parser("unset", help="go back to the auto-detected URL")
    s.add_argument("key", choices=sorted(URL_KEYS))
    s = csub.add_parser("disable", help="stop fetching and serving a provider")
    s.add_argument("provider", choices=PROVIDER_IDS)
    s = csub.add_parser("enable", help="fetch and serve a disabled provider again")
    s.add_argument("provider", choices=PROVIDER_IDS)
    for action, text in (("add-folder", "also track the account signed in to this CLI folder. Folders next to the "
                                        "usual Codex or Claude one, such as ~/.codex_2 or ~/.claude-work, are found "
                                        "without it"),
                         ("remove-folder", "forget a folder added with add-folder")):
        s = csub.add_parser(action, help=text)
        s.add_argument("provider", choices=sorted([*ACCOUNT_FOLDERS, *ADDED_FOLDERS]))
        s.add_argument("folder")
    for action, text in (("hide-account", "stop checking and serving one account of a provider"),
                         ("show-account", "check and serve a hidden account again")):
        s = csub.add_parser(action, help=text)
        s.add_argument("provider", choices=PROVIDER_IDS)
        s.add_argument("account", help="its id from `meterkat detect --json`")
    s = csub.add_parser("set-key", help="save a provider API key for the service (prompts, or reads stdin)")
    s.add_argument("provider", choices=sorted(NAMED_KEYS))
    s.add_argument("--name", help="a further account's key, under this name")
    s = csub.add_parser("unset-key", help="delete a saved provider API key")
    s.add_argument("provider", choices=sorted(NAMED_KEYS))
    s.add_argument("--name", help="a further account's key, under this name")
    csub.add_parser("rotate-token", help="generate a new bearer token (re-pair the phone afterwards)")
    s = csub.add_parser("behind-proxy", help="a reverse proxy on this machine sends requests here without "
                                             "forwarding headers (auto: on for an https URL override on Linux)")
    s.add_argument("state", choices=["on", "off", "auto"])
    s = csub.add_parser("announce", help="turn the local-network announcement (_meterkat._tcp) on or off")
    s.add_argument("state", choices=["on", "off"])
    p = sub.add_parser("install", parents=[common],
                       help="run at login (launchd on macOS, systemd --user on Linux)")
    p.add_argument("--no-menubar", action="store_true", help="macOS: don't open the Meterkat app at login")
    p = sub.add_parser("uninstall", help="remove the service (and the Mac app's login item on macOS)")
    p.add_argument("--purge", action="store_true", help="macOS: also delete the Meterkat app")
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    args.defaulted = set()
    for name, default in (("host", "0.0.0.0"), ("port", None), ("cache_seconds", DEFAULT_CACHE_SECONDS),
                          ("poll_seconds", DEFAULT_POLL_SECONDS)):
        if not hasattr(args, name):
            setattr(args, name, default)
            args.defaulted.add(name)
    if os.name == "nt":
        try:
            use_current_user_as_owner()
            ensure_private_directory(CONFIG_DIR)
        except OSError as exc:
            print("meterkat: %s. Companion stopped before opening its config." % exc, file=sys.stderr)
            return 1
    cfg = load_config()
    if sys.platform.startswith("linux"):
        ensure_user_bus_env()
    command = "pair" if args.print_pairing else (args.command or "serve")
    handlers = {
        "serve": serve,
        "pair": cmd_pair,
        "devices": cmd_devices,
        "once": cmd_once,
        "usage": cmd_usage,
        "history": cmd_history,
        "reset": cmd_reset,
        "watch": cmd_watch,
        "status": cmd_status,
        "detect": cmd_detect,
        "setup": cmd_setup,
        "restart": cmd_restart,
        "update": cmd_update,
        "config": cmd_config,
        "install": install,
        "uninstall": uninstall,
    }
    return handlers[command](args, cfg) or 0


if __name__ == "__main__":
    sys.exit(main())
