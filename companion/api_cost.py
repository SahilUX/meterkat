"""Estimate standard API cost from local Claude Code and Codex token logs.

Prices are USD per million tokens, checked 2026-12-28 against
https://platform.claude.com/docs/en/about-claude/pricing (OpenAI: 2026-12-21,
https://developers.openai.com/api/docs/pricing ).
"""

import hashlib
import tempfile
import json
import os
import re
import sqlite3
import threading
import time
import weakref
from datetime import datetime, timezone
from functools import lru_cache

DAY = 86400
# Claude: input, cache read, 5m write, 1h write, output.
CLAUDE_RATES = {
    "claude-fable-5-2": (8, .2, 10, 16, 40),
    "claude-fable-5-1": (10, .25, 12.5, 20, 50),
    "claude-fable-5": (10, 1, 12.5, 20, 50),
    "claude-opus-5-6": (4, .2, 5, 8, 20),
    "claude-opus-5-5": (4, .2, 5, 8, 20),
    "claude-opus-5": (5, .5, 6.25, 10, 25),
    "claude-opus-4-8": (5, .5, 6.25, 10, 25),
    "claude-sonnet-5-6": (2, .1, 2.5, 4, 10),
    "claude-sonnet-5-5": (2, .1, 2.5, 4, 10),
    "claude-sonnet-5": (2, .2, 2.5, 4, 10),
    "claude-haiku-5-5": (.1, .01, .125, .2, .5),
    "claude-haiku-4-5": (1, .1, 1.25, 2, 5),
}
# Haiku 5.5 prices each request by its prompt length (input + cache reads + cache writes).
# A prompt over the threshold uses these rates for all of its tokens.
CLAUDE_LONG_PROMPT = 100_000
CLAUDE_LONG_RATES = {
    "claude-haiku-5-5": (.5, .05, .625, 1, 2.5),
}
# OpenAI: input, cached input, cache write, output.
OPENAI_RATES = {
    "gpt-6.3-astra": (8, .4, 10, 40),
    "gpt-6.2-astra": (8, .4, 10, 40),
    "gpt-6.2-sol": (2, .1, 2.5, 10),
    "gpt-6.1-terra": (1, .05, 1.25, 5),
    "gpt-6.1-sol": (2, .1, 2.5, 10),
    "gpt-6-astra": (10, 1, 12.5, 50),
    "gpt-6-sol": (2, .2, 2.5, 10),
    "gpt-6-luna": (.1, .01, .125, .5),
    "gpt-5.6-sol": (5, .5, 6.25, 30),
    "gpt-5.6-terra": (2, .2, 2.5, 12),
    "gpt-5.6-luna": (.2, .02, .25, 1.2),
    # No cache-write price is listed for these two; writes are billed as input.
    "gpt-5.5": (5, .5, 5, 30),
    "gpt-5.3-codex": (1.75, .175, 1.75, 14),
}

# Every listed model except gpt-5.3-codex prices each request by its input length
# (input, cached input and cache writes). A request over the threshold uses these
# rates for all of its tokens. Standard tier only; the logs record no service tier.
OPENAI_LONG_PROMPT = 272_000
OPENAI_LONG_RATES = {
    "gpt-6.3-astra": (16, .8, 20, 60),
    "gpt-6.2-astra": (16, .8, 20, 60),
    "gpt-6.2-sol": (4, .2, 5, 15),
    "gpt-6.1-terra": (2, .1, 2.5, 7.5),
    "gpt-6.1-sol": (4, .2, 5, 15),
    "gpt-6-astra": (20, 2, 25, 75),
    "gpt-6-sol": (4, .4, 5, 15),
    "gpt-6-luna": (.2, .02, .25, .75),
    "gpt-5.6-sol": (10, 1, 12.5, 45),
    "gpt-5.6-terra": (4, .4, 5, 18),
    "gpt-5.6-luna": (.4, .04, .5, 1.8),
    "gpt-5.5": (10, 1, 10, 45),
}

# No single log entry can hold more tokens than this; a larger count is a damaged line.
MAX_TOKENS = 1e12

DATE_SUFFIX = re.compile(r"-(\d{8}|\d{4}-\d{2}-\d{2})")


def price_key(model, prices):
    """The listed model a logged name belongs to: itself, or itself plus a date suffix
    (-YYYYMMDD or -YYYY-MM-DD). A version suffix such as -2 is a different model."""
    if not isinstance(model, str):
        return None
    for name in sorted(prices, key=len, reverse=True):
        if model == name or (model.startswith(name) and DATE_SUFFIX.fullmatch(model[len(name):])):
            return name
    return None


def rate_for(model, prices):
    key = price_key(model, prices)
    return prices[key] if key else None


def model_name(model, prices):
    return price_key(model, prices) or (model if isinstance(model, str) and model else "unknown")


def usable_count(value):
    """`value` as a token count, or None when it can't be one."""
    if isinstance(value, bool):
        return None
    try:
        number = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    return number if 0 <= number <= MAX_TOKENS else None


def count(value):
    return usable_count(value) or 0


def timestamp(value):
    if not isinstance(value, str):
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def claude_tokens(usage):
    cache = usage.get("cache_creation")
    if not isinstance(cache, dict):
        cache = {}
    write5 = count(cache.get("ephemeral_5m_input_tokens"))
    write1 = count(cache.get("ephemeral_1h_input_tokens"))
    # Older logs only carry the combined cache-write count. The 5m rate is
    # the default; this case is an approximation.
    write5 += max(0, count(usage.get("cache_creation_input_tokens")) - write5 - write1)
    return (count(usage.get("input_tokens")), count(usage.get("cache_read_input_tokens")),
            write5, write1, count(usage.get("output_tokens")))


def claude_cost(model, tokens):
    """`tokens` is claude_tokens(usage): input, cache read, 5m write, 1h write, output."""
    rates = rate_for(model, CLAUDE_RATES)
    if not rates:
        return None
    long_rates = CLAUDE_LONG_RATES.get(price_key(model, CLAUDE_RATES))
    if long_rates and sum(tokens[:4]) > CLAUDE_LONG_PROMPT:
        rates = long_rates
    return sum(n * rate for n, rate in zip(tokens, rates)) / 1_000_000


def codex_tokens(usage):
    total = count(usage.get("input_tokens"))
    cached = count(usage.get("cached_input_tokens"))
    written = count(usage.get("cache_write_input_tokens"))
    return (max(0, total - cached - written), cached, written,
            count(usage.get("output_tokens")))


def codex_cost(model, usage):
    """`usage` is one request's token counts. The log parser passes the increase between
    two token_count events, which is one request; a caller with only aggregate totals gets
    the short-context rates here, like the Claude side."""
    rates = rate_for(model, OPENAI_RATES)
    if not rates:
        return None
    tokens = codex_tokens(usage)
    long_rates = OPENAI_LONG_RATES.get(price_key(model, OPENAI_RATES))
    if long_rates and sum(tokens[:3]) > OPENAI_LONG_PROMPT:
        rates = long_rates
    return sum(n * rate for n, rate in zip(tokens, rates)) / 1_000_000


OPEN_SECONDS = 5
_openable = set()
_opening = {}  # folder -> (the thread opening it, when it started)


def can_open(folder):
    """Whether the folder can be read now. macOS holds the first read of a protected folder (Documents, a
    disk) until the person answers its question, so the wait is on a thread of its own, and is short."""
    if folder in _openable:
        return True
    thread, since = _opening.get(folder, (None, 0))
    if thread is not None and thread.is_alive():
        thread.join(max(0, since + OPEN_SECONDS - time.monotonic()))
        return folder in _openable

    refused = []

    def attempt():
        try:
            with os.scandir(folder) as entries:
                next(entries, None)
        except (FileNotFoundError, NotADirectoryError):
            return  # nothing there to wait for, but there may be later
        except OSError as e:
            refused.append(e)
            return
        _openable.add(folder)

    thread = threading.Thread(target=attempt, name="open-folder", daemon=True)
    thread.start()
    _opening[folder] = (thread, time.monotonic())
    thread.join(OPEN_SECONDS)
    return not thread.is_alive() and not refused


def is_link(path):
    """Whether `path` is a link, a Windows junction included."""
    try:
        stat = os.lstat(path)
    except OSError:
        return False
    # Other reparse points, such as OneDrive's, are ordinary files. 0xA0000003 is IO_REPARSE_TAG_MOUNT_POINT.
    return os.path.islink(path) or getattr(stat, "st_reparse_tag", 0) == 0xA0000003


def is_inside(path, folders):
    """Whether `path`, with its links followed, is one of `folders` or in one."""
    path = os.path.normcase(os.path.realpath(path))
    for folder in folders:
        folder = os.path.normcase(os.path.realpath(folder))
        if path == folder or path.startswith(folder.rstrip(os.sep) + os.sep):
            return True
    return False


# Folders of notes that Claude Code keeps among its logs.
NOT_LOGS = {"memory", "notes"}


def log_files(root, cutoff):
    """Every log file under `root` modified since `cutoff`. Never follows a link out of `root`: people link
    notes and projects from here, and those can be anywhere."""
    folders = [root] if root and can_open(root) else []
    while folders:
        try:
            with os.scandir(folders.pop()) as listing:
                entries = list(listing)
        except OSError:
            continue
        for entry in entries:
            try:
                if entry.name.startswith(".") or entry.is_symlink():
                    continue
                if entry.is_dir(follow_symlinks=False):
                    if entry.name not in NOT_LOGS and not is_link(entry.path):
                        folders.append(entry.path)
                elif entry.name.endswith(".jsonl") and os.path.getmtime(entry.path) >= cutoff:
                    yield entry.path
            except OSError:
                continue


def file_rows(path):
    """Rows of one log file. An OSError mid-read propagates, so a half-read file is never cached."""
    with open(path, "r", encoding="utf-8", errors="replace") as stream:
        for line in stream:
            try:
                row = json.loads(line)
                if isinstance(row, dict):
                    yield row
            except (ValueError, TypeError):
                continue


class FileCache:
    """What each log file parsed to, so a file that hasn't changed is never read again.
    The logs grow to gigabytes, and a full read every few minutes starves the machine."""

    def __init__(self):
        self.files = {}  # path -> ((mtime_ns, size), parsed)

    def parse(self, path, parser):
        try:
            stat = os.stat(path)
        except OSError:
            return None
        key = (stat.st_mtime_ns, stat.st_size)
        hit = self.files.get(path)
        if hit and hit[0] == key:
            return hit[1]
        try:
            parsed = parser(path)
        except OSError:
            return None  # unreadable now; try again next scan
        self.files[path] = (key, parsed)
        return parsed

    def forget_except(self, paths):
        for path in set(self.files) - set(paths):
            del self.files[path]


def distinct_files(roots, cutoff, names_unique):
    """(index of its root, path) of every log file under `roots` modified since `cutoff`. A file that two
    roots reach through a link belongs to the first. With `names_unique`, files of one name are copies of
    one log, and only the longest counts."""
    if len(roots) == 1:
        return [(0, path) for path in log_files(roots[0], cutoff)]
    found = {}  # identity -> (size, index, path)
    for index, root in enumerate(roots):
        for path in log_files(root, cutoff):
            name = os.path.basename(path) if names_unique else os.path.realpath(path)
            try:
                size = os.path.getsize(path) if names_unique else 0
            except OSError:
                continue
            if name not in found or size > found[name][0]:
                found[name] = (size, index, path)
    return [(index, path) for _, index, path in found.values()]


def parsed_files(roots, cutoff, parser, cache, names_unique=False):
    """Yield (index of its root, parsed) for the distinct_files."""
    cache = FileCache() if cache is None else cache
    files = distinct_files(roots, cutoff, names_unique)
    for index, path in files:
        parsed = cache.parse(path, parser)
        if parsed is not None:
            yield index, parsed
    cache.forget_except([path for _, path in files])


def claude_file_messages(path):
    for row in file_rows(path):
        if row.get("type") != "assistant":
            continue
        message = row.get("message") or {}
        if not isinstance(message, dict) or not isinstance(message.get("usage"), dict):
            continue
        when = timestamp(row.get("timestamp"))
        if when is None:
            continue
        key = message.get("id") or row.get("uuid")
        if not key:
            continue
        if isinstance(key, str):
            key = b"s" + key.encode("utf-8", "surrogatepass")
        elif isinstance(key, (int, float)):
            if isinstance(key, int) or key.is_integer():
                key = int(key)
            key = b"n" + repr(key).encode("ascii")
        else:
            continue
        model = message.get("model")
        model = model.encode("utf-8", "surrogatepass") if isinstance(model, str) else None
        yield key, when, model, *claude_tokens(message["usage"])


class ClaudeFileCache(FileCache):
    """Keep the Claude message index in a SQLite temporary file with a bounded page cache."""

    def __init__(self):
        super().__init__()
        # Each scan runs on a new worker thread. The caller serializes scans.
        self.db = sqlite3.connect("", check_same_thread=False)
        weakref.finalize(self, self.db.close)
        self.db.execute("PRAGMA temp_store = FILE")
        self.db.execute("PRAGMA cache_size = -2048")
        columns = "id BLOB, stamp REAL, model BLOB, fresh REAL, cached REAL, w5 REAL, w1 REAL, output REAL"
        self.db.execute(f"CREATE TABLE messages (file INTEGER, {columns}, UNIQUE(file, id))")
        # `root` stays that of the first file with the message.
        self.db.execute(f"CREATE TABLE winners (root INTEGER, {columns}, UNIQUE(id))")
        self.file_conflict = self.keep_largest("messages", ("file", "id"))
        self.winner_conflict = self.keep_largest("winners", ("id",))
        self.next_file = 0
        self.selection = None

    def keep_largest(self, table, keys):
        # Keep the original rowid when a later streaming event replaces a winner.
        fields = ("stamp", "model", "fresh", "cached", "w5", "w1", "output")
        if sqlite3.sqlite_version_info >= (3, 24, 0):
            assignments = ", ".join(f"{field}=excluded.{field}" for field in fields)
            return (f"ON CONFLICT({', '.join(keys)}) DO UPDATE SET {assignments} "
                    f"WHERE excluded.output >= {table}.output")
        match = " AND ".join(f"{key}=NEW.{key}" for key in keys)
        assignments = ", ".join(f"{field}=NEW.{field}" for field in fields)
        self.db.execute(f"""
            CREATE TRIGGER update_{table} BEFORE INSERT ON {table}
            WHEN EXISTS (SELECT 1 FROM {table} WHERE {match})
            BEGIN
                UPDATE {table} SET {assignments} WHERE {match} AND NEW.output >= output;
                SELECT RAISE(IGNORE);
            END
        """)
        return ""

    def parse_messages(self, path):
        self.next_file += 1
        file_id = self.next_file
        previous = self.files.get(path)
        with self.db:
            if previous:
                self.db.execute("DELETE FROM messages WHERE file = ?", (previous[1],))
            self.db.executemany(f"""
                INSERT INTO messages VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                {self.file_conflict}
            """, ((file_id, *row) for row in claude_file_messages(path)))
        return file_id

    def forget_except(self, paths):
        with self.db:
            for path in self.files.keys() - set(paths):
                self.db.execute("DELETE FROM messages WHERE file = ?", (self.files[path][1],))
        super().forget_except(paths)

    def entries(self, roots, cutoff):
        files = tuple(parsed_files(roots, cutoff, self.parse_messages, self))
        selection = (cutoff, files)
        if selection != self.selection:
            with self.db:
                self.db.execute("DELETE FROM winners")
                for root, file_id in files:
                    self.db.execute(f"""
                        INSERT INTO winners
                        SELECT ?, id, stamp, model, fresh, cached, w5, w1, output
                        FROM messages WHERE file = ? AND stamp >= ? ORDER BY rowid
                        {self.winner_conflict}
                    """, (root, file_id, cutoff))
            self.selection = selection
        return self.db.execute("SELECT root, stamp, model, fresh, cached, w5, w1, output FROM winners ORDER BY rowid")


def claude_entries(roots, cutoff, cache=None):
    """(root index, time, model, cost, parts, evidence) of each message. Claude Code's logs name no account."""
    cache = ClaudeFileCache() if cache is None else cache
    @lru_cache(maxsize=4096)
    def price(model, tokens):
        model = model.decode("utf-8", "surrogatepass") if model is not None else None
        return model_name(model, CLAUDE_RATES), claude_cost(model, tokens)

    for root, when, model, fresh, read, write5, write1, output in cache.entries(roots, cutoff):
        name, cost = price(model, (fresh, read, write5, write1, output))
        yield root, when, name, cost, (fresh, output, read, write5 + write1), None


def account_key(*parts):
    """A short id for an account that doesn't give away its email or provider id."""
    return hashlib.sha256(" ".join(str(p) for p in parts).encode("utf-8", "surrogatepass")).hexdigest()[:12]


WEEK_MINUTES = 7 * 24 * 60


def weekly_reset(limits):
    """When the weekly window in a token_count event's `rate_limits` resets (epoch seconds), or None."""
    for window in limits.values() if isinstance(limits, dict) else ():
        if isinstance(window, dict) and window.get("window_minutes") == WEEK_MINUTES:
            return usable_count(window.get("resets_at"))
    return None


def codex_file_entries(path):
    """(time, model, cost, parts, evidence) of each request, where the evidence of who paid is (key of the
    account that started the session, weekly reset the request reported), each None when not logged."""
    previous = {}
    model = creator = None
    evidence = {}  # one tuple per distinct value: a session has thousands of events and few of these
    entries = []
    fields = ("input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens")
    for row in file_rows(path):
        payload = row.get("payload") or {}
        if not isinstance(payload, dict):
            continue
        # A fork's file also has its parent's session_meta, after its own.
        if row.get("type") == "session_meta" and creator is None:
            workspace, user = payload.get("creator_account_id"), payload.get("creator_user_id")
            if workspace and user:
                creator = account_key("openai", workspace, user)
        if row.get("type") == "turn_context":
            model = payload.get("model") or model
        if row.get("type") != "event_msg" or payload.get("type") != "token_count":
            continue
        info = payload.get("info")
        total = info.get("total_token_usage") if isinstance(info, dict) else None
        if not isinstance(total, dict):
            continue
        # Running totals: 0 for an unusable one would count the whole session again at the next row.
        current = {field: previous.get(field, 0) if number is None else number
                   for field, number in ((field, usable_count(total.get(field))) for field in fields)}
        delta = {field: max(0, current[field] - previous.get(field, 0)) for field in fields}
        previous = current
        when = timestamp(row.get("timestamp"))
        if when is not None and any(delta.values()):
            fresh, cached, written, output = codex_tokens(delta)
            why = (creator, weekly_reset(payload.get("rate_limits")))
            entries.append((when, model_name(model, OPENAI_RATES), codex_cost(model, delta),
                            (fresh, output, cached, written), evidence.setdefault(why, why)))
    return entries


def codex_entries(roots, cutoff, cache=None):
    """As claude_entries, with the evidence of codex_file_entries."""
    for root, entries in parsed_files(roots, cutoff, codex_file_entries, cache, names_unique=True):
        for entry in entries:
            if entry[0] >= cutoff:
                yield (root, *entry)


RESET_TOLERANCE = 10  # seconds: the same reset is reported a few seconds apart
MAX_RESETS = 200


def add_reset(saved, key, reset):
    """Remember that the account's weekly window resets at `reset`."""
    known = saved.setdefault("resets", {}).setdefault(key, [])
    if not any(abs(reset - other) <= RESET_TOLERANCE / 2 for other in known):
        known.append(int(reset))
        del known[:-MAX_RESETS]


def payer(evidence, resets):
    """The key of the account that paid for a request, or None when the log doesn't say. The reset it
    reported decides when only one account has it: a session can be resumed on another account than the
    one that started it."""
    if evidence is None:
        return None
    creator, reset = evidence
    if reset is not None:
        owners = [key for key, known in resets.items()
                  if any(abs(reset - other) <= RESET_TOLERANCE for other in known)]
        if len(owners) == 1:
            return owners[0]
    return creator


# Period name -> length in seconds; None is everything in the ledger.
PERIODS = {"day": DAY, "week": 7 * DAY, "month": 30 * DAY, "all": None}
MAX_MODELS = 8


class Totals:
    def __init__(self):
        self.usd = 0.0
        self.parts = [0, 0, 0, 0]  # input, output, cache read, cache write
        self.priced = self.unpriced = 0
        self.models = {}

    def add(self, model, parts, usd, priced, unpriced):
        """`usd` is None when none of these requests had a listed price."""
        tokens = sum(parts)
        for i, n in enumerate(parts):
            self.parts[i] += n
        self.usd += usd or 0
        self.priced += priced
        self.unpriced += unpriced
        if tokens:
            entry = self.models.setdefault(model, [0, None])
            entry[0] += tokens
            if usd is not None:
                entry[1] = (entry[1] or 0) + usd

    def add_entry(self, model, cost, parts):
        self.add(model, parts, cost, int(cost is not None), int(cost is None))

    def payload(self):
        models = sorted(self.models.items(), key=lambda item: item[1][0], reverse=True)[:MAX_MODELS]
        return {"usd": round(self.usd, 4), "tokens": int(sum(self.parts)),
                "input": int(self.parts[0]), "output": int(self.parts[1]),
                "cacheRead": int(self.parts[2]), "cacheWrite": int(self.parts[3]),
                "priced": self.priced, "unpriced": self.unpriced,
                "models": [{"model": name, "tokens": int(tokens),
                            "usd": None if usd is None else round(usd, 4)}
                           for name, (tokens, usd) in models]}


def day_of(when):
    return time.strftime("%Y-%m-%d", time.gmtime(when))


def day_total(models):
    return sum(sum(row[:4]) for row in models.values())


def add_to_day(days, when, model, cost, parts):
    """Ledger rows: {day: {model: [input, output, read, write, usd or None, priced, unpriced]}}."""
    row = days.setdefault(day_of(when), {}).setdefault(model, [0, 0, 0, 0, None, 0, 0])
    for i, n in enumerate(parts):
        row[i] += int(n)
    if cost is None:
        row[6] += 1
    else:
        row[4] = (row[4] or 0) + cost
        row[5] += 1


def claude_stats_days(path):
    """Days from Claude Code's /stats cache, which outlives the logs Claude Code deletes.
    It keeps one token total per model per day, so each day is split into
    input, output and cache tokens by that model's overall mix. Requests aren't kept,
    so long-prompt rates (CLAUDE_LONG_RATES) never apply here."""
    data = None
    try:
        with open(path, "r", encoding="utf-8") as stream:
            data = json.load(stream)
    except (OSError, ValueError):
        return {}
    if not isinstance(data, dict):
        return {}
    mixes = {}
    for model, usage in (data.get("modelUsage") or {}).items():
        if isinstance(usage, dict):
            mixes[model] = [count(usage.get(key)) for key in
                            ("inputTokens", "outputTokens", "cacheReadInputTokens", "cacheCreationInputTokens")]
    days = {}
    for entry in data.get("dailyModelTokens") or []:
        if not isinstance(entry, dict) or not isinstance(entry.get("date"), str):
            continue
        for model, tokens in (entry.get("tokensByModel") or {}).items():
            tokens = count(tokens)
            mix = mixes.get(model) or [0, 0, 0, 0]
            total = sum(mix)
            parts = [tokens * n / total for n in mix] if total else [0, tokens, 0, 0]
            rates = rate_for(model, CLAUDE_RATES)
            usd = None
            if rates:
                # Cache writes at the 5-minute rate, as in older logs.
                usd = sum(n * r for n, r in zip((parts[0], parts[2], parts[3], 0, parts[1]), rates)) / 1_000_000
            row = days.setdefault(entry["date"], {}).setdefault(model_name(model, CLAUDE_RATES), [0, 0, 0, 0, None, 0, 0])
            for i, n in enumerate(parts):
                row[i] += int(round(n))
            if usd is not None:
                row[4] = (row[4] or 0) + usd
    return days


def load_ledger(path):
    if not path:
        return {}
    try:
        with open(path, "r", encoding="utf-8") as stream:
            data = json.load(stream)
        return data.get("providers") or {} if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def drop_damaged(saved):
    """Remove a field of the per-account split that isn't what save_ledger wrote; the next scan rebuilds it."""
    folders = saved.get("folders")
    nested = [f for f in folders.values() if isinstance(f, dict)] if isinstance(folders, dict) else []
    for part in [saved] + nested:
        for field, kind in (("accounts", dict), ("folders", dict), ("resets", list)):
            value = part.get(field)
            if field in part and not (isinstance(value, dict) and all(isinstance(v, kind) for v in value.values())):
                del part[field]


def save_ledger(path, providers):
    if not path:
        return
    directory = os.path.dirname(path)
    try:
        os.makedirs(directory, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=directory, prefix=".costs-")
        with os.fdopen(fd, "w") as stream:
            json.dump({"version": 1, "providers": providers}, stream, separators=(",", ":"))
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except OSError:
        pass


FOLDER_FIELDS = ("days", "accounts", "estimatedDays")
NOBODY = ""  # stands in for an account key; that of a first account whose id isn't known is None


class Folder:
    """One log folder. `key` is the account its requests belong to when the logs don't say."""

    def __init__(self, root, home, key, saved):
        self.root, self.home, self.key, self.saved = root, home, key, saved
        self.scanned = {}
        self.shares = {}  # account key -> days, as `scanned`, of the requests the logs say it paid for


def own_folders(base, accounts):
    """The folders whose logs may be read: those of the accounts, and the CLI's own ones in the home folder.
    A log folder that links anywhere else isn't followed."""
    usual = os.path.dirname(base)
    home = os.path.expanduser("~")
    prefix = ".codex" if os.path.basename(base) == "sessions" else ".claude"
    try:
        named = [os.path.join(home, entry) for entry in os.listdir(home) if entry.startswith(prefix)]
    except OSError:
        named = []
    # One of these that is itself a link leads to wherever it likes.
    return [usual] + [h for a in accounts for h in a["homes"]] + [path for path in named if not is_link(path)]


def log_folders(base, name, accounts, saved, own):
    """The folders to scan: `base`, the CLI's usual one, then any others the accounts have. Accounts can
    share a folder through a link: what its logs don't say stays with the first account, or with nobody
    in a folder that the first account doesn't use."""
    users, homes = {}, {}
    for account in accounts:
        for home in account["homes"]:
            if not is_inside(os.path.join(home, name), own):
                continue
            real = os.path.realpath(os.path.join(home, name))
            homes.setdefault(real, home)
            users.setdefault(real, set()).add(account["key"])
    first = accounts[0]["key"] if accounts else None
    base_real = os.path.realpath(base)
    kept = saved.setdefault("folders", {})
    base_id, before = account_key("folder", base_real), saved.get("folder")
    if before != base_id and before in [account_key("folder", real) for real in users]:
        # The usual folder changed and the former one is still in use: each keeps its own days.
        kept[before] = {field: saved.pop(field) for field in FOLDER_FIELDS if field in saved}
        saved.update(kept.pop(base_id, {}))
    saved["folder"] = base_id
    owners = users.pop(base_real, set())
    folders = [Folder(base, os.path.dirname(base), owners.pop() if len(owners) == 1 else first, saved)]
    for real, owners in users.items():
        key = first if first in owners else owners.pop() if len(owners) == 1 else NOBODY
        # Kept apart from the usual folder's days, which companions before 2.5.51 read and write too.
        folders.append(Folder(os.path.join(homes[real], name), homes[real], key,
                              kept.setdefault(account_key("folder", real), {})))
    return folders


def update_days(folder, stats):
    """Bring the folder's saved days up to date with what was scanned, and with the days of its stats cache."""
    days = folder.saved.setdefault("days", {})
    shares = folder.saved.setdefault("accounts", {})
    estimated = set(folder.saved.get("estimatedDays") or [])
    # A day's logs only shrink when the CLI deletes them, so keep the larger count.
    for day, models in folder.scanned.items():
        whole = day not in days or day in estimated or day_total(models) >= day_total(days[day])
        if whole:
            days[day] = models
            estimated.discard(day)
        fresh = {key: share[day] for key, share in folder.shares.items() if day in share}
        kept = {} if whole else {key: share[day] for key, share in shares.items() if day in share}
        merged = {key: max((rows[key] for rows in (fresh, kept) if key in rows), key=day_total)
                  for key in set(fresh) | set(kept)}
        # Shares seen at different times can overlap once a log is gone or its payer is known better.
        if without_shares(days[day], list(merged.values())) is None:
            merged = fresh
        for key in set(shares) | set(merged):
            share = shares.setdefault(key, {})
            share.pop(day, None)
            if merged.get(key):
                share[day] = merged[key]
    first_logged = min(folder.scanned) if folder.scanned else None
    for day, models in stats.items():
        if day not in days and (first_logged is None or day < first_logged):
            days[day] = models
            estimated.add(day)
    folder.saved["estimatedDays"] = sorted(estimated)


def without_shares(models, shares):
    """One day's rows less those of `shares` ([rows]), or None when their tokens don't fit in the day. Their
    prices may not match: the day can be from before its model had one."""
    if any(model not in models for share in shares for model in share):
        return None
    left = {}
    for model, row in models.items():
        taken = [share[model] for share in shares if model in share]
        if not taken:
            left[model] = row
            continue
        counts = [row[i] - sum(t[i] for t in taken) for i in (0, 1, 2, 3, 5, 6)]
        usd = (row[4] or 0) - sum(t[4] or 0 for t in taken)
        if min(counts[:4]) < 0:
            return None
        counts[4:] = [max(0, n) for n in counts[4:]]
        if any(counts):
            left[model] = counts[:4] + [max(0.0, usd) if counts[4] else None] + counts[4:]
    return left


def split_days(folder, keys):
    """[(account key, day, rows)] of the folder's saved days, for the accounts in `keys`. The rows of any
    other account the logs name stay with the folder's own."""
    shares = {key: days for key, days in folder.saved["accounts"].items() if key in keys and key != folder.key}
    result = []
    for day, models in folder.saved["days"].items():
        named = {key: days[day] for key, days in shares.items() if day in days}
        rest = without_shares(models, list(named.values())) if named else models
        if rest is None:
            named, rest = {}, models
        result += [(key, day, rows) for key, rows in named.items()] + [(folder.key, day, rest)]
    return result


def estimates(now=None, claude_root=None, codex_root=None, ledger_path=None, claude_stats=None, caches=None,
              accounts=None):
    """Return only totals, coverage and model names; never return log content.

    All time comes from a ledger of daily totals kept at `ledger_path`, so it
    still counts days whose logs the CLI has since deleted. `caches` is a dict the
    caller keeps between calls, so later scans only read the files that changed.

    `accounts` is {provider id: [{"key", "homes", "reset" (its weekly one, epoch seconds)}]}, the first
    account first. Its totals are under the provider id, and every account's, or None, under "id#key"."""
    now = time.time() if now is None else now
    claude_dir = os.path.expanduser(os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude")
    if claude_stats is None and claude_root is None:
        claude_stats = os.path.join(claude_dir, "stats-cache.json")
    sources = {
        "claude": (claude_root or os.path.join(claude_dir, "projects"), "projects", claude_entries),
        "openai": (codex_root or os.path.expanduser("~/.codex/sessions"), "sessions", codex_entries),
    }
    ledger = load_ledger(ledger_path)
    caches = {} if caches is None else caches
    result = {}
    for provider, (base, name, reader) in sources.items():
        known = (accounts or {}).get(provider) or []
        first = known[0]["key"] if known else None
        keys = [first] + [a["key"] for a in known[1:]]
        saved = ledger.setdefault(provider, {})
        drop_damaged(saved)
        for account in known:
            if account["key"] and account.get("reset"):
                add_reset(saved, account["key"], account["reset"])
        resets = saved.get("resets") or {}
        own = own_folders(base, known)
        folders = log_folders(base, name, known, saved, own)
        totals = {key: {period: Totals() for period in PERIODS} for key in keys}
        if provider not in caches:
            caches[provider] = ClaudeFileCache() if provider == "claude" else FileCache()
        payers = {}
        for index, when, model, cost, parts, evidence in reader([f.root if is_inside(f.root, own) else None for f in folders], 0, caches[provider]):
            # Zero-token entries, such as Claude Code's <synthetic> messages, aren't requests.
            if when > now or not sum(parts):
                continue
            folder = folders[index]
            add_to_day(folder.scanned, when, model, cost, parts)
            if evidence not in payers:
                payers[evidence] = payer(evidence, resets)
            key = payers[evidence]
            if key is not None:
                add_to_day(folder.shares.setdefault(key, {}), when, model, cost, parts)
            if key is None or key not in totals:
                key = folder.key
            if key == NOBODY:
                continue
            for period, length in PERIODS.items():
                if length and when >= now - length:
                    # Tokens count for every model, priced or not.
                    totals[key][period].add_entry(model, cost, parts)

        since, estimated, stats_seen = {}, {}, {}
        for folder in folders:
            stats = {}
            if provider == "claude":
                cache_file = claude_stats if folder is folders[0] else os.path.join(folder.home, "stats-cache.json")
                readable = cache_file and is_inside(cache_file, own) and can_open(os.path.dirname(cache_file))
                stats = claude_stats_days(cache_file) if readable else {}
                # A day that an earlier folder's cache has too was copied or linked from there.
                stats = {day: models for day, models in stats.items() if models not in stats_seen.get(day, [])}
                for day, models in stats.items():
                    stats_seen.setdefault(day, []).append(models)
            update_days(folder, stats)
            guessed = set(folder.saved["estimatedDays"])
            for key, day, models in split_days(folder, keys):
                if key == NOBODY or not models:
                    continue
                since[key] = min(day, since.get(key, day))
                if day in guessed:
                    estimated[key] = max(day, estimated.get(key, day))
                for model, row in models.items():
                    totals[key]["all"].add(model, row[:4], row[4], row[5], row[6])

        for key in keys:
            payload = None
            if key in since:
                week, month = totals[key]["week"], totals[key]["month"]
                payload = {
                    # Read by apps before 2.2.
                    "weekUSD": round(week.usd, 4), "monthUSD": round(month.usd, 4),
                    "weekTokens": int(sum(week.parts)), "monthTokens": int(sum(month.parts)),
                    "priced": month.priced, "unpriced": month.unpriced,
                    "since": since[key] + "T00:00:00Z",
                    "periods": {period: totals[key][period].payload() for period in PERIODS},
                }
                if key in estimated:
                    payload["estimatedThrough"] = estimated[key] + "T23:59:59Z"
            if key == first and payload:
                result[provider] = payload
            if key is not None:
                result["%s#%s" % (provider, key)] = payload
    save_ledger(ledger_path, ledger)
    return result
