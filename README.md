# AI Response Beep Tool

Plays a short sound the moment Claude finishes a reply, so you can switch away
while it works and still know when to come back.

**Works with:**
- **Claude desktop app:** chats and Claude Code sessions, including ones in the
  background while you look at another chat.
- **claude.ai in Chrome:** even when that tab is in the background. Needs the
  small extension in `chrome-extension/`.
- **Claude in Chrome side panel:** even after you switch tabs.

**Not yet:** a desktop-app chat that finishes while you're in the app's Code tab,
or the reverse. See [docs/design.md](docs/design.md) for why. ChatGPT is not
covered yet either.

## Setup (Windows)

1. Put a sound file named `Wifi Beep Beep Ringtone.mp3` in this folder. To use
   any other file, edit `$Mp3` near the top of `BeepWatcher.ps1`. If the file is
   missing, the watcher plays the Windows exclamation sound instead.
2. Double-click `Start Beep Watcher.cmd`. A tray icon appears; right-click it for
   **Play test beep**, **Open log** and **Quit**.
3. To start it at login, put a shortcut to `Start Beep Watcher.cmd` in your Startup
   folder. Press Win+R, type `shell:startup`, and press Enter to open it.
4. For claude.ai in Chrome, install the extension:
   1. Open `chrome://extensions`.
   2. Turn on **Developer mode** (top right).
   3. Click **Load unpacked**, choose the `chrome-extension` folder, then reload
      any open claude.ai tabs.

`BeepSeconds` at the top of the script sets how much of the sound plays. The
default is 1.6 seconds, which is two beeps of the Wi-Fi tone.

## How it works

The watcher reads what Windows can see about once a second:

- **Desktop sidebar:** a chat or session labelled **Running** that stops being Running.
- **Chrome tab titles:** the extension marks a claude.ai tab `⏳` while Claude
  writes and `✅` when it's done. Claude in Chrome marks its tab group `⌛` while it
  works.

Claude's desktop app only exposes its window contents when Windows reports a
screen reader. The watcher sets that flag temporarily, without saving it, and
clears it when it quits.
