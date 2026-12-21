# Beep Watcher: design (v1, Claude desktop only)

## Why
Replies from AI apps often finish in about 20 seconds, but I come back 2 to 3 minutes later. A sound
the moment a reply finishes gets that time back.

## What v1 does
Plays the first 5 seconds of `Beep.mp3` whenever a Claude desktop chat or Claude Code session finishes,
including one running in the background while another chat is open.

## How it detects "finished"
The Claude desktop sidebar labels a working item `<title> Running`. When it finishes, the label
becomes `<title> Unread response`, or just `<title>` if the chat is open. The watcher reads the
sidebar through Windows UI Automation about once a second. It beeps when an item that was
Running is still listed but no longer Running.

- Sidebar row titles come from the `More options for <title>` buttons. Every row has one, in both the
  Chat and Code tabs.
- **Chat renamed as it finishes:** a Running title disappears and a new, not-running title appears in the
  same tick, while most other titles are unchanged. This counts as finished.
- **Sidebar hidden or switched** (Chat tab to Code tab, or collapsed): Running titles vanish and the
  list changes, so it stays silent. This is a known gap.

## Requirements
- Claude desktop only exposes its contents when Windows says a screen reader is running. The
  watcher sets that flag temporarily, without saving it, and clears it when it exits, but only if it
  was the one that set it.

## Approaches considered
1. **Stop-button watching:** only sees the open chat, so it misses background chats. Rejected.
2. **Sidebar "Running" label:** covers open and background chats, and Code sessions. **Chosen.**
3. **Claude Code hooks:** only cover the Code tab. Rejected.

## Not in v1
ChatGPT, whose desktop app exposes nothing to Windows, and Chrome.

## Files
- `BeepWatcher.ps1`: the watcher, with a tray icon offering Test beep, Open log and Quit.
- `Start Beep Watcher.cmd`: starts it hidden.
- A Startup-folder shortcut, so it runs at login.
- `watcher.log`: logs state changes, to diagnose a missed or extra beep.
