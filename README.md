# AI Response Beep Tool

Plays a short "beep-beep" the moment Claude finishes a reply, so you can switch
away while it works and still know when to come back.

**Works with:**
- **Claude desktop app:** chats and Claude Code sessions, including ones in the
  background while you look at another chat.
- **claude.ai in Chrome:** even when that tab is in the background. Needs the
  small extension in `chrome-extension/`.
- **Claude in Chrome side panel:** even after you switch tabs.

**Not yet:** a desktop-app chat that finishes while you're in the app's Code tab,
without a Claude hook or notification. See [docs/design.md](docs/design.md) for details.

For ChatGPT in Chrome, Codex desktop, and native ChatGPT completion notifications,
see the [OpenAI setup and coverage guide](ChatGPT%20solution/README.md).

## Setup (Windows)

1. Put a sound file named `Wifi Beep Beep Ringtone.mp3` in this folder, then make
   the short "beep-beep" from it. This needs Python with `pip install av numpy`:

   ```
   python tools/make_beep.py
   ```

   This writes `beep.wav`: the first beep of the MP3 played twice, with an 80 ms
   gap. Use `--gap` and `--count` to change that. Without `beep.wav` the watcher
   plays the start of the MP3. Without either file it plays the Windows
   exclamation sound.
2. Double-click `Start Beep Watcher.cmd`. A tray icon appears; right-click it for
   **Play test beep**, **Open log** and **Quit**.
3. To start it at login, put a shortcut to `Start Beep Watcher.cmd` in your Startup
   folder. Press Win+R, type `shell:startup`, and press Enter to open it.
4. For claude.ai in Chrome, install the extension:
   1. Open `chrome://extensions`.
   2. Turn on **Developer mode** (top right).
   3. Click **Load unpacked**, choose the `chrome-extension` folder, then reload
      any open claude.ai tabs.

**When Claude is waiting for you** (a question, or a Claude Code approval), the
sidebar label changes from **Running** to **Awaiting input** and the watcher beeps.
It then beeps again every 2 minutes while Claude is still waiting, up to 5 times.
`-ReminderMinutes` and `-MaxReminders` change that.

The watcher beeps once per finished reply. If it sees another finish within 3
seconds of a beep (`QuietSeconds`), it doesn't beep again. That way a claude.ai
reply, which also shows up in the desktop app, beeps once.

5. **Claude Code hooks (needed for beeps while Claude is in the background):** add the
   `hooks` block from [docs/claude-code-hooks.json](docs/claude-code-hooks.json) to
   `~/.claude/settings.json`. Each hook runs `hooks/beep-signal.sh`, which writes one line to
   `signals.log` when a session finishes, asks you something or needs approval. The watcher beeps
   on each new line.

## How it works

The watcher reads what Windows can see about once a second:

- **Desktop sidebar:** a chat or session labelled **Running** that stops being Running.
- **Chrome tab titles:** the extension marks a claude.ai tab ⏳ while Claude
  writes and ✅ when it's done. Claude in Chrome marks its tab group ⌛ while it
  works.

Claude's desktop app only exposes its window contents when Windows reports a
screen reader. The watcher sets that flag temporarily, without saving it, and
clears it when it quits.
