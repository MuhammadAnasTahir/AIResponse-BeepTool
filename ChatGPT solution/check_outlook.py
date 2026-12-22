"""Observe a live desktop test for ten minutes without moving focus or recording chat text."""
import ctypes
from ctypes import wintypes
from datetime import datetime
from pathlib import Path
import time

HERE = Path(__file__).resolve().parent
user = ctypes.windll.user32
kernel = ctypes.windll.kernel32
user.GetForegroundWindow.restype = wintypes.HWND
user.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
user.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
kernel.OpenProcess.restype = wintypes.HANDLE
kernel.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
kernel.CloseHandle.argtypes = [wintypes.HANDLE]


def foreground():
    window = user.GetForegroundWindow()
    pid = wintypes.DWORD()
    user.GetWindowThreadProcessId(window, ctypes.byref(pid))
    proc = kernel.OpenProcess(4096, False, pid.value)
    if not proc:
        return "other"
    try:
        buf = ctypes.create_unicode_buffer(4096)
        size = wintypes.DWORD(len(buf))
        kernel.QueryFullProcessImageNameW(proc, 0, buf, ctypes.byref(size))
        exe = Path(buf.value).stem.lower()
        if exe.startswith("chatgpt"):
            return "ChatGPT"
        if exe in ("olk", "outlook"):
            return "Outlook"
        if exe in ("chrome", "msedge", "firefox", "msedgewebview2"):
            user.GetWindowTextW(window, buf, len(buf))
            if "outlook" in buf.value.lower():
                return "Outlook"
        return "other"
    finally:
        kernel.CloseHandle(proc)


def main():
    with (HERE / "desktop.log").open(encoding="utf8") as listener, (HERE / "outlook-test.log").open("a", encoding="utf8", buffering=1) as report:
        def note(message):
            print(datetime.now().isoformat(timespec="milliseconds"), message, file=report)

        listener.seek(0, 2)
        note("Live test started")
        previous = None
        since = time.monotonic()
        deadline = since + 600
        while time.monotonic() < deadline:
            app = foreground()
            if app != previous:
                previous = app
                since = time.monotonic()
                note("Foreground: " + app)
            for line in listener:
                if "ChatGPT completion detected" in line:
                    note(line.strip())
                if "ChatGPT reply sound played" in line:
                    note(line.strip())
                    if app == "Outlook" and time.monotonic() - since >= 4.5:
                        note("Playback reported complete while Outlook remained foreground; audible confirmation required.")
                        return
            time.sleep(0.2)
        note("Timed out without verified playback in Outlook")


if __name__ == "__main__":
    main()
