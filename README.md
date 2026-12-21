# AI Response Beep Tool

Plays a short sound the moment Claude finishes a reply, so you can switch away
while it works and still know when to come back.

**Works with:** the Claude desktop app, both chats and Claude Code sessions,
including ones running in the background while you look at another chat.

**In progress:** claude.ai and the Claude in Chrome side panel in Chrome, and
chats that finish while you're in the desktop app's Code tab.

## Setup (Windows)

1. Put a sound file named `Wifi Beep Beep Ringtone.mp3` in this folder. To use
   any other file, edit `$Mp3` near the top of `BeepWatcher.ps1`. If the file is
   missing, the watcher plays the Windows exclamation sound instead.
2. Double-click `Start Beep Watcher.cmd`. A tray icon appears; right-click it for
   **Play test beep**, **Open log** and **Quit**.
3. To start it at login, put a shortcut to `Start Beep Watcher.cmd` in your Startup
   folder. Press Win+R, type `shell:startup`, and press Enter to open it.

`BeepSeconds` at the top of the script sets how much of the sound plays. The
default is 1.6 seconds, which is two beeps of the Wi-Fi tone.

## How it works

The Claude desktop sidebar labels a chat or session that's working **Running**.
The watcher reads that sidebar through Windows UI Automation about once a
second, and beeps when an item stops being Running. Claude only exposes its
window contents when Windows reports a screen reader. The watcher sets that flag
temporarily, without saving it, and clears it when it quits. Details are in
[docs/design.md](docs/design.md).
