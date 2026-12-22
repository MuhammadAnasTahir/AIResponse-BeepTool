"""Windows background completion listener. Uses only the Python standard library."""
import ctypes
from collections import deque
from datetime import datetime, timezone
from ctypes import wintypes
import json
import logging
from logging.handlers import RotatingFileHandler
import os
import queue
from pathlib import Path
import re
import shutil
import sqlite3
import tempfile
import subprocess
import sys
import threading
import time
import winsound
import winreg
import xml.etree.ElementTree as ET
from contextlib import closing


HERE = Path(__file__).resolve().parent
WAV = HERE.parent / "chrome-extension/beep.wav"
PROFILE = Path.home()
SESSIONS = Path(os.environ.get("CODEX_HOME", PROFILE / ".codex")) / "sessions"
TOAST_DB = PROFILE / "AppData/Local/Microsoft/Windows/Notifications/wpndatabase.db"
APP_LOGS = PROFILE / "AppData/Local/Packages/OpenAI.Codex_2p2nqsd0c76g0/LocalCache/Local/Codex/Logs"
HANDLERS = (
    "OpenAI.ChatGPT-Desktop_2p2nqsd0c76g0!ChatGPT",
    "OpenAI.Codex_2p2nqsd0c76g0!App",
    "OpenAI.Codex_2p2nqsd0c76g0!CodexChromeNativeHost",
)


class CodexTurns:
    def __init__(self, root):
        self.root = root
        self.positions = {}
        self.allowed = {}
        self.seen = set()
        for path in root.rglob("rollout-*.jsonl"):
            try:
                self.positions[path] = path.stat().st_size
            except FileNotFoundError:
                pass

    def poll(self):
        for path in self.root.rglob("rollout-*.jsonl"):
            try:
                size = path.stat().st_size
                pos = self.positions.get(path, 0)
                if size == pos:
                    continue
                if size < pos:
                    pos = 0
                    self.allowed.pop(path, None)
                with path.open("rb") as stream:
                    if path not in self.allowed:
                        header = stream.readline()
                        if not header.endswith(b"\n"):
                            continue
                        meta = json.loads(header).get("payload", {})
                        self.allowed[path] = (meta.get("originator") == "Codex Desktop"
                                              and isinstance(meta.get("source"), str))
                    if not self.allowed[path]:
                        self.positions[path] = size
                        continue
                    stream.seek(pos)
                    for line in iter(stream.readline, b""):
                        if not line.endswith(b"\n"):
                            break
                        self.positions[path] = stream.tell()
                        if b'"task_complete"' not in line:
                            continue
                        row = json.loads(line)
                        event = row.get("payload", {})
                        if row.get("type") != "event_msg" or event.get("type") != "task_complete":
                            continue
                        key = (path, event.get("turn_id") or self.positions[path])
                        if key not in self.seen:
                            self.seen.add(key)
                            yield event.get("turn_id"), path.stem[-36:]
            except (OSError, ValueError):
                continue


def reply_toast(payload):
    try:
        root = ET.fromstring(payload)
    except (ET.ParseError, ValueError):
        return False
    words = " ".join(" ".join(root.itertext()).lower().split())
    return bool(re.search(
        r"\b(?:response|reply|answer) (?:is (?:now )?|has been )?(?:ready|complete[d]?|finished)\b"
        r"|\b(?:chatgpt|assistant) (?:has )?finished (?:its |the |your )?(?:response|reply|answer)\b",
        words))


class ConversationUpdates:
    """Tail renderer updates even after the originating window is hidden."""
    marker = b" [electron-message-handler] chatgpt_conversation_refetch_completed "

    def __init__(self, root):
        self.root = root
        self.started = datetime.now(timezone.utc)
        self.offsets = {}
        self.seen = deque(maxlen=512)
        self.next_discovery = 0

    def poll(self):
        if time.monotonic() >= self.next_discovery:
            self.next_discovery = time.monotonic() + 2
            today = datetime.now().date()
            for path in self.root.glob("*/*/*/codex-desktop-*.log"):
                try:
                    day = datetime.strptime("/".join(path.parts[-4:-1]), "%Y/%m/%d").date()
                    if (today - day).days <= 1 or path.stat().st_mtime >= self.started.timestamp():
                        self.offsets.setdefault(path, 0)
                except (ValueError, OSError):
                    continue
        for path, offset in list(self.offsets.items()):
            try:
                with path.open("rb") as stream:
                    # Windows directory entries can retain an old size while the renderer writes.
                    end = stream.seek(0, os.SEEK_END)
                    if end == offset:
                        continue
                    stream.seek(offset if end > offset else 0)
                    for line in stream:
                        if not line.endswith(b"\n"):
                            break
                        self.offsets[path] = stream.tell()
                        if self.marker not in line:
                            continue
                        try:
                            stamp = datetime.fromisoformat(line.split(None, 1)[0].decode().replace("Z", "+00:00"))
                            if stamp < self.started:
                                continue
                            fields = dict(item.split(b"=", 1) for item in line.split() if b"=" in item)
                            if (fields.get(b"reason") != b"explicit_update"
                                    or fields.get(b"statusAfter") != b"idle"
                                    or fields.get(b"asyncStatus") != b"null"
                                    or fields.get(b"currentNodeApplied") != b"true"
                                    or int(fields[b"mappingSize"]) <= int(fields[b"snapshotMappingSize"])):
                                continue
                            chat = fields[b"conversationId"].decode("ascii")
                            key = (chat, fields[b"mappingSize"])
                            if key not in self.seen:
                                self.seen.append(key)
                                yield chat
                        except (ValueError, TypeError, KeyError):
                            continue
            except FileNotFoundError:
                self.offsets.pop(path, None)
            except OSError:
                continue


class NativeChat:
    def __init__(self, path):
        self.path = path
        self.signature = None
        self.after = int((time.time() + 11644473600) * 10_000_000)
        self.seen = set()

    def poll(self):
        wal = Path(str(self.path) + "-wal")
        files = [self.path] + ([wal] if wal.exists() else [])
        signature = [(p.stat().st_mtime_ns, p.stat().st_size) for p in files]
        for handler in HANDLERS:
            key = r"Software\Microsoft\Windows\CurrentVersion\Notifications\Settings" + "\\" + handler
            try:
                with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key) as reg:
                    signature.append(winreg.QueryValueEx(reg, "LastNotificationAddedTime")[0])
            except OSError:
                signature.append(None)
        if signature == self.signature:
            return []
        # The Windows notification service can deny SQLite access to shared memory.
        # Query a private snapshot including committed WAL records in that case.
        try:
            rows = self.read(self.path)
        except sqlite3.Error:
            with tempfile.TemporaryDirectory() as tmp:
                for p in files:
                    shutil.copyfile(p, Path(tmp) / p.name)
                rows = self.read(Path(tmp) / self.path.name)
        found = []
        for handler, ident, arrival, payload in rows:
            key = (handler, ident, arrival)
            if key not in self.seen and reply_toast(payload):
                found.append("ChatGPT")
            self.seen.add(key)
        self.signature = signature
        return found

    def read(self, path):
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=0.1)) as db:
            return db.execute("""
                SELECT h.PrimaryId,n.Id,n.ArrivalTime,n.Payload
                FROM Notification n JOIN NotificationHandler h ON n.HandlerId=h.RecordId
                WHERE h.PrimaryId IN (?,?,?) AND n.ArrivalTime >= ? AND n.Type='toast'
            """, (*HANDLERS, self.after)).fetchall()


kernel = ctypes.WinDLL("kernel32", use_last_error=True)
kernel.CloseHandle.argtypes = [wintypes.HANDLE]


def route_path(value):
    if isinstance(value, dict):
        value = value.get("route")
    return value if isinstance(value, str) else ""


def desktop_state():
    path = SESSIONS.parent / ".codex-global-state.sqlite"
    if path.exists():
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=0.1)) as db:
            state = {key: json.loads(raw) for key, raw in db.execute(
                "SELECT key,value FROM settings WHERE key IN ('desktop-last-route-v1','electron-thread-read-state-v1')")}
            unread = set()
            for hosts in state.get("electron-thread-read-state-v1", {}).get("unreadByIdentity", {}).values():
                for host, ids in hosts.items():
                    if host.startswith("durable:"):
                        unread.update(ids)
            return route_path(state.get("desktop-last-route-v1")), unread
    return "", set()


class ChatActivity:
    def __init__(self):
        self.busy = set()
        self.previous = {}
        self.unread = None
        self.viewed = deque(maxlen=32)

    def update(self, rows, route, unread):
        current = {}
        completed = set()
        for row in rows:
            if not row["classic"] and (not route or route.startswith("/local/")):
                continue
            key = (row["window"], "" if row["classic"] else route)
            if key[1] and key not in self.viewed:
                self.viewed.append(key)
            count = row.get("replies", 0)
            current[key] = count
            if row["busy"]:
                self.busy.add(key)
            elif key in self.busy or (
                    not row["classic"] and self.previous.get(key, 0) > 0
                    and count == self.previous[key] + 1):
                completed.add(key)
        if self.unread is not None:
            newly_unread = unread - self.unread
            for key in self.viewed:
                if key[1].rstrip("/").split("/")[-1] in newly_unread:
                    completed.add(key)
        self.busy.difference_update(completed)
        self.previous = current
        self.unread = unread
        return completed


def sample_windows(samples):
    while True:
        try:
            with subprocess.Popen(
                ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(HERE / "native-state.ps1")],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                text=True, creationflags=subprocess.CREATE_NO_WINDOW,
            ) as reader:
                while True:
                    route, unread = desktop_state()
                    reader.stdin.write("sample\n")
                    reader.stdin.flush()
                    line = reader.stdout.readline()
                    if not line:
                        break
                    rows = json.loads(line)
                    after, _ = desktop_state()
                    if route != after:
                        rows = [r for r in rows if r["classic"]]
                    samples.put((rows, after, unread))
                    time.sleep(0.6)
        except (ValueError, OSError, sqlite3.Error) as error:
            logging.debug("Native reader unavailable: %s", error)
        time.sleep(2)


def play_clips(clips):
    while True:
        app = clips.get()
        try:
            winsound.PlaySound(str(WAV), winsound.SND_FILENAME | winsound.SND_NODEFAULT)
            logging.info("%s reply sound played", app)
        except RuntimeError as error:
            logging.warning("Audio: %s", error)


def main():
    stop_name = "Local\\BeepTool.OpenAI.Stop"
    if sys.argv[1:] == ["--stop"]:
        kernel.OpenEventW.restype = wintypes.HANDLE
        signal = kernel.OpenEventW(2, False, stop_name)
        if signal:
            kernel.SetEvent.argtypes = [wintypes.HANDLE]
            kernel.SetEvent(signal)
            kernel.CloseHandle(signal)
        return
    kernel.CreateMutexW.restype = wintypes.HANDLE
    mutex = kernel.CreateMutexW(None, False, "Local\\BeepTool.OpenAI")
    if not mutex or ctypes.get_last_error() == 183:
        return
    kernel.CreateEventW.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    stop = kernel.CreateEventW(None, True, False, stop_name)
    if not stop:
        raise ctypes.WinError(ctypes.get_last_error())
    handler = RotatingFileHandler(HERE / "desktop.log", maxBytes=250000, backupCount=1)
    logging.basicConfig(handlers=[handler], level=logging.INFO,
                        format="%(asctime)s %(message)s")
    if not WAV.exists():
        logging.error("Missing beep.wav")
        return
    sources = [CodexTurns(SESSIONS), ConversationUpdates(APP_LOGS), NativeChat(TOAST_DB)]
    samples, clips = queue.Queue(), queue.Queue()
    threading.Thread(target=sample_windows, args=(samples,), daemon=True).start()
    threading.Thread(target=play_clips, args=(clips,), daemon=True).start()
    activity = ChatActivity()
    recent_chat = []
    problems = {}
    logging.info("Listening for Codex turns, ChatGPT conversation updates, controls and notifications")
    while True:
        events = []
        while not samples.empty():
            rows, route, unread = samples.get()
            for _, chat_route in activity.update(rows, route, unread):
                events.append(("ChatGPT", "controls", chat_route))
        for source in sources:
            try:
                for event in source.poll():
                    if isinstance(source, CodexTurns):
                        events.append(("Codex", "turn", "/local/" + event[1]))
                    elif isinstance(source, ConversationUpdates):
                        events.append(("ChatGPT", "conversation update", "/c/" + event))
                    else:
                        events.append(("ChatGPT", "notification", ""))
                problems.pop(source, None)
            except (OSError, sqlite3.Error, RuntimeError) as error:
                if problems.get(source) != str(error):
                    logging.warning("%s: %s", type(source).__name__, error)
                    problems[source] = str(error)
        for app, origin, expected in events:
            now = time.monotonic()
            recent_chat = [entry for entry in recent_chat if now - entry[0] < 3]
            if app == "ChatGPT":
                chat = expected.rstrip("/").split("/")[-1]
                match = next((entry for entry in recent_chat if origin not in entry[2]
                              and (not chat or not entry[1] or entry[1] == chat)), None)
                if match:
                    match[2].add(origin)
                    continue
                recent_chat.append((now, chat, {origin}))
            logging.info("%s completion detected (%s)", app, origin)
            clips.put(app)
        if kernel.WaitForSingleObject(stop, 700) == 0:
            logging.info("Listener stopped")
            return


if __name__ == "__main__":
    try:
        main()
    except Exception:
        logging.exception("Listener exited unexpectedly")
        raise
