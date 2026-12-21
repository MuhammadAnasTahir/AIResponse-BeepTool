# Handoff: AI Response Beep Tool, built for Claude, next for ChatGPT

**From:** Claude (Claude Code, in the Claude desktop app), 2026-12-21
**To:** Codex
**Repo:** https://github.com/MuhammadAnasTahir/AIResponse-BeepTool (branch `main`; local copy `D:\Beep Tool`)
**Your job:** make the same beep work for **ChatGPT**: the ChatGPT desktop app, and chatgpt.com in
Chrome. The Claude side is done and working. Everything below is what was built, what was measured, and
what was learned the hard way, so you don't have to repeat it.

---

## 1. The problem and what "done" means

The user works with several AI apps at once (Claude desktop, Claude in Chrome, ChatGPT desktop). They
switch away while an agent works, and come back minutes after it already finished, or found it stuck
waiting on a question. They want a **sound on the laptop the moment an agent finishes or needs them**,
wherever they're looking at the time:

- in another app,
- in another tab of the same browser,
- in another chat or view of the same app.

If it only works while you're looking at the app, it's useless: then you can already see it finished.

The sound is a short, consistent **"beep-beep"**: two beeps, tight together. It plays once per finished
reply, and repeats as a reminder while the agent is blocked waiting for the user.

---

## 2. Current state

| Surface | Status | How it's detected |
|---|---|---|
| Claude desktop: chats | ✅ working, verified | sidebar row label `Running` → not Running |
| Claude desktop: Claude Code sessions | ✅ working, verified | same sidebar label |
| Claude desktop: background chat/session (another one open) | ✅ working, verified | sidebar is always on screen |
| Claude Code waiting for the user (question/approval) | ✅ beep + reminders, verified for questions | label becomes `Awaiting input` |
| claude.ai in Chrome, including background tabs | ✅ working; verified with a fake site and by the user | our extension marks the tab title `⏳`/`✅`; watcher reads the tab strip |
| Claude in Chrome side panel, including after a tab switch | ✅ working | its tab group is named `⌛<name>` while working |
| Claude desktop: chat finishing while the **Code** tab is showing | ❌ not possible today | the app removes the chat UI entirely (see §7) |
| **ChatGPT desktop app** | ❌ **your task** | its app exposes nothing to UI Automation (see §6) |
| **chatgpt.com in Chrome** | ❌ **your task** (likely easy, see §8-A) | none yet |

---

## 3. Repo layout and running it

```
BeepWatcher.ps1          the watcher: tray app, polls ~1/s, plays the sound
Start Beep Watcher.cmd   starts it hidden (single instance via a named mutex)
chrome-extension/        MV3 extension for claude.ai: manifest.json + marker.js
tools/make_beep.py       renders beep.wav ("beep-beep") from the source MP3 (needs: pip install av numpy)
tools/uia-recorder.ps1   diagnostic: logs what UI Automation can see in chosen apps over time
tools/fake_chat_server.py  fake chat site to test a tab-marker content script offline
docs/design.md           design notes (Claude side)
README.md                user-facing setup
.gitignore               *.mp3, *.wav, watcher.log  (the sounds came from YouTube: never commit them)
```

- **Run:** `Start Beep Watcher.cmd`, or
  `powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File BeepWatcher.ps1`.
  It needs **STA**, for WinForms and the WPF MediaPlayer.
- **Autostart:** a shortcut `Beep Watcher.lnk` in the user's Startup folder runs the line above.
- **Tray menu:** Play test beep / Open log / Quit.
- **Log:** `watcher.log` (one line per state change; deleted when it passes 512 KB). Read it first when
  the user reports a missed or extra beep.
- **Parameters:** `-PollMs 1000`, `-QuietSeconds 3`, `-ReminderMinutes 2`, `-MaxReminders 5`,
  `-BeepSeconds 1.6` (only for the MP3 fallback), `-TestBeep` (play once and exit).
- **Platform:** Windows 11, Windows PowerShell **5.1** (not pwsh 7), Python 3 at `D:\Python` with `av`
  (PyAV) and `numpy`. No ffmpeg on PATH: PyAV bundles its own.

---

## 4. Architecture of the watcher (BeepWatcher.ps1)

```
WinForms Timer (1 s, UI thread)
  └─ Invoke-Poll
       ├─ Get-DesktopFinished   Claude desktop sidebar  → list of "finished" strings
       ├─ Get-ChromeFinished    Chrome tab strip        → list of "finished" strings
       └─ Get-Reminders         rows still waiting      → list of reminder strings
     finished? → log "Finished -> BEEP" + Invoke-Beep      (merged if < QuietSeconds since last beep)
     else reminders? → log "Reminder -> BEEP" + beep        (doesn't reset the merge window)
```

**To add ChatGPT:** write a `Get-ChatGPTFinished` that returns an array of strings (empty if nothing
finished), and add it to the `$finished = @(...) + @(...)` line in `Invoke-Poll`. Keep each poll
cheap, because it runs on the UI thread every second. Budget well under 200 ms. One slow detector
makes the tray sluggish.

### Sound
- `beep.wav` is made by `tools/make_beep.py`. It finds the first beep in `Wifi Beep Beep Ringtone.mp3`
  (≈0.114 s), plays it twice with an 80 ms gap, and adds 5 ms fades: 0.31 s in total. It's played with
  `System.Media.SoundPlayer.Play()`, on its own thread, always whole.
- **Why not "play the MP3 and stop it with a timer":** that was v1. The stop timer is on the UI
  thread, and fires late whenever a poll is busy, so the user heard 2 *or* 3 beeps. Don't go back to
  timer-cut audio.
- Fallbacks: no `beep.wav` → MP3 via WPF `MediaPlayer` cut at `BeepSeconds`; no MP3 → `SystemSounds.Exclamation`.

### Merging and reminders
- **One reply can be seen twice.** A claude.ai chat sent from Chrome *also* shows `Running` in the
  desktop app's sidebar, because chats sync across devices. Both detectors fired a second apart, and
  the beeps overlapped into "3 beeps". `QuietSeconds = 3` merges them. **This will matter for you too:**
  a chatgpt.com chat may also show up in the ChatGPT desktop app.
- **Reminders:** while a row is waiting (`Awaiting input|approval`, `Needs …`, `Waiting for …`), it beeps
  again every 2 min, up to 5 times. A reminder never moves `LastBeep`, so a real finish right after a
  reminder still beeps.

### The "screen reader" flag (important)
Electron/Chromium apps only build their accessibility tree for web content when they think assistive
tech is present. Chrome turns it on by itself when queried through UI Automation. **The Claude desktop app
does not:** it needs `SystemParametersInfo(SPI_SETSCREENREADER = 0x47, TRUE, 0, SPIF_SENDCHANGE = 2)`.
Without `SPIF_UPDATEINIFILE` the change isn't saved and resets at reboot. The watcher sets it at start
and clears it at exit, but only if it set it itself (`$script:WeSetFlag`). Claude picked it up live,
with no restart needed.
- Gotcha: `Stop-Process` on the watcher skips its `finally`, so the flag stays on. Restarting the watcher
  then sees "already on", doesn't own it, and won't clear it on exit. When restarting by force, clear the
  flag first (call `SystemParametersInfo(0x47, 0, …, 2)`).

### Chrome tab strip reading
A C# helper (`TabStrip`, compiled via `Add-Type`) walks Chrome's own UI with `TreeWalker.ControlViewWalker`.
It **skips `Document` subtrees** (web page contents) and finds the first `TabItem`. The ancestor of type
`Tab` is cached per window handle, and later reads are `FindAll(Descendants, TabItem)` on that strip.
The first read takes about 330 ms; after that, about 50 ms. TabItem names are the tab titles; grouped
tabs end in ` – Part of group <name>`.

Get-ChromeFinished rules:
- beep when the **count** of tabs whose title starts with `✅` goes up. Counting rather than naming
  means a tab renaming itself can't double-beep.
- beep when a group named `⌛X` becomes `X`. If the group disappears instead, stay silent: the user
  closed it.

> **Free win for you:** the `✅` rule applies to *any* Chrome tab, not just claude.ai. If a
> chatgpt.com content script prefixes the title with `✅ ` when a reply ends, the watcher beeps with
> **no watcher changes**.

---

## 5. The claude.ai extension (chrome-extension/)

- MV3. `content_scripts` matches `https://claude.ai/*`, `run_at: document_start`, **`world: "MAIN"`**, no
  permissions. The user loads it unpacked (chrome://extensions → Developer mode → Load unpacked).
- **Busy** when the page calls `fetch` on a URL matching `/(retry_)?completion(?:[/?#]|$)`. `fetch` is
  wrapped only to *observe* the URL; the original promise is returned untouched, so responses aren't
  altered. Also busy when `button[aria-label="Stop response"]` appears (MutationObserver).
- **Done** when a `PerformanceObserver({type:'resource'})` entry for that URL arrives. This fires when the
  streamed body has fully arrived, and still fires in **background tabs**. Timers there are throttled
  (and after 5 min hidden, aligned to about 1 minute), so nothing important depends on `setTimeout`.
  If no request was seen, done is when the Stop button disappears.
- **Title:** `⏳ <title>` while busy, `✅ <title>` when done. `✅` stays until the tab is visible, then clears
  after 4 s. A `<title>` MutationObserver re-applies the prefix when the site renames the tab. Emoji are
  written as `\u23F3` / `\u2705` escapes so file encoding can never garble them.
- **Verified** with `tools/fake_chat_server.py` in a browser: `⏳` at the start, kept through a rename, `✅`
  the moment the stream ended. Also verified end to end in the user's real Chrome: the watcher logged
  `Finished -> BEEP: claude.ai tab (1)`. The user has since used it on real claude.ai.

---

## 6. What we learned about ChatGPT (measured on this machine, 2026-12-21)

- The installed app is the Microsoft Store package **`OpenAI.Codex_2p2nqsd0c76g0`**, version
  `26.1215.5372.0`. Its exe is `C:\Program Files\WindowsApps\OpenAI.Codex_…\app\ChatGPT.exe`; the process
  name is `ChatGPT`; the window class is `Chrome_WidgetWin_1`; the title is `ChatGPT`. Execution aliases
  in `%LOCALAPPDATA%\Microsoft\WindowsApps`: `chatgpt-desktop.exe` (→ `OpenAI.Codex…!App`, the same
  ChatGPT app), `chatgpt-classic.exe`, `codex-chrome-native-host.exe`, `codex-core-command-runner.exe`,
  `openai-skydive-taskbar.exe`. A separate `OpenAI.ChatGPT-Desktop` package is also installed.
- The user data dir seen on the crashpad process is `%APPDATA%\Codex\web\chatgpt-desktop`.
- It's Chromium-based, but on OpenAI's **"Owl"** layer. Renderer command lines carry
  `--owl-scoped-user-agent-prefix=CodexBrowser`, `--standard-schemes=app,codex-frame,codex-sandbox`, and
  `--disable-features=…OwlNativeCaret…`.
- **UI Automation sees almost nothing:** the main window has 3 buttons (the window caption buttons), and
  the content HWND (`Chrome_RenderWidgetHostHWND`, named "Chrome Legacy Window") has **0 descendants**.
  We tried all of these, and none exposed anything:
  1. Sending `WM_GETOBJECT` and calling `AccessibleObjectFromWindow(OBJID_CLIENT)` on the render HWND,
     and walking the MSAA tree.
  2. The `SPI_SETSCREENREADER` flag, both live and after a **full restart** of ChatGPT (killed in Task
     Manager, then reopened).
  3. Relaunching with **`chatgpt-desktop.exe --force-renderer-accessibility`**. The switch reached the
     browser process's command line, but **not the renderers**: the Owl layer doesn't pass it on.
- The Windows notification history (`%LOCALAPPDATA%\Microsoft\Windows\Notifications\wpndatabase.db`,
  SQLite; copy it before reading) has a handler `OpenAI.Codex_2p2nqsd0c76g0!CodexChromeNativeHost`.
  We saw **no ChatGPT reply-finished toasts** in it, though we didn't check whether ChatGPT has a
  setting to turn them on. For comparison, Claude's handler `com.squirrel.AnthropicClaude.claude` had
  toasts like `Claude | Claude finished the response`, which appear only when the app isn't the
  foreground window.
- A CPU-activity test (recording renderer CPU while a reply streams) was started, then **abandoned
  when the user paused ChatGPT work**. No data was collected.

---

## 7. Dead ends on the Claude side (so you recognise the patterns)

- **Watching the Stop button alone** only covers the chat on screen. A chat finishing in the
  background, or after a tab switch, is missed. Use a signal that stays visible: a sidebar list,
  tab titles, or tab-group names.
- **The desktop app's Chat view while the Code tab is showing:** the chat UI is removed from the window,
  and none of the app's 4 render HWNDs expose it. Its own Windows notification only fires when the
  app isn't the foreground window, so nothing reports that finish. This is logged as
  `Out of view (no beep)`.
- **A Chrome extension can't see another extension's side panel.** The Claude in Chrome side panel was
  solved from outside instead, through the `⌛` tab-group name.
- **Claude's settings pages** (claude.ai/settings) can't be opened by the browser-automation tool.
- **The user turned off Windows notifications for Claude** at their request, by setting
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\com.squirrel.AnthropicClaude.claude`
  `Enabled = 0`. The beep replaces them, including for "needs your input".

---

## 7b. The big lesson: an app in the background shows a frozen screen

**Bug found 2026-12-21:** the user reported "it only beeps when I return to the Claude app". Measured:
a Claude Code question was asked at about 18:42:52 while Chrome was in front. The watcher saw the
sidebar change only at **18:43:17**, the exact second Claude came back to the foreground (logged with
a foreground-window recorder). While a Chromium/Electron window isn't in front, what UI Automation
reads from it is **stale**: the page keeps running, but its accessibility tree isn't refreshed until
the window is visible and active again. Minimizing or covering it with Notepad and reading once looks
fine, because nothing changed in between. **Always test a detector with the app in the background
while its state changes.**

What we did about it (Claude):
1. **Sidebar results only count while Claude is the foreground window** for two polls in a row.
   When it comes back to the front, the watcher silently re-baselines (logs
   `(sidebar caught up, no beep: …)`) instead of beeping late.
2. **Claude Code hooks (the reliable fix).** Hooks in `~/.claude/settings.json` (Stop, StopFailure,
   PreToolUse/PostToolUse `AskUserQuestion`, PermissionRequest, Notification `permission_prompt`,
   UserPromptSubmit) run `hooks/beep-signal.sh` (async, Git Bash). It appends
   `<unix> <event> <session_id> <detail> <cwd>` to `signals.log`; the watcher tails it every second.
   This fires in the background **and** when the user is on the app's Chat tab. Reminders run per
   session until `UserPromptSubmit`/`PostToolUse`/`Stop`. Verified by simulation: the beep came about
   1 s after the line was written. The hook script itself takes about 1 s per call on this machine
   (Git Bash startup), which is why the hooks are `async`.
3. **Claude's own Windows notifications as a background signal** (Windows stamps
   `HKCU\…\Notifications\Settings\com.squirrel.AnthropicClaude.claude\LastNotificationAddedTime`).
   Set to silent (no banner, no sound, notification center only). **Not working yet:** after
   re-enabling, Claude posted nothing for a Code-tab question in the background, and Windows'
   database still showed `s:toast = 0` for the handler. Registry edits to `Enabled` don't reach the
   notification service; only the Settings UI does. It's kept as a secondary path for chats.
4. **Still open:** a *chat* (not Code) finishing while the app shows the Code tab, or while Claude is
   in the background with no notification. Idea not yet tried: the app's claude.ai IndexedDB
   (`%APPDATA%\Claude\IndexedDB\https_claude.ai_0.indexeddb.leveldb`) is written by page JavaScript,
   which keeps running in the background.

**For ChatGPT/Codex this means:**
- A UI-reading detector will have the same problem in the background. Prefer signals that come from
  the agent itself: Codex's own turn-complete notify hook, if it exists. Otherwise use OS-level signals
  that don't depend on rendering: Windows notification records, CPU, or files the app writes.
- The `signals.log` contract is generic. Any hook or notifier that appends
  `<unix> Stop <session> - <cwd>` makes the watcher beep, and
  `<unix> PreToolUse <session> AskUserQuestion <cwd>` marks the session "waiting", with reminders. A
  Codex notify program can write the same line format, and the watcher needs no changes.

---

## 8. Suggested plan for ChatGPT (ranked)

**A. chatgpt.com in Chrome: start here; probably the quickest win.**
Add a content script for `https://chatgpt.com/*` (a second `content_scripts` entry, or a sibling
extension) that writes the same `⏳`/`✅` title prefix. The watcher then needs **no changes**.
Before writing selectors, **verify live** with `tools/uia-recorder.ps1 -Processes chrome` (or the
page's DOM). Things to confirm, not assume:
- what marks "generating": a stop button, its `aria-label` or `data-testid`;
- the request that streams the reply, its URL, and whether a Resource Timing entry fires when it ends
  (it might be a WebSocket or another transport; then use DOM signals instead);
- background-tab behaviour: start a reply, switch tabs, and confirm `✅` appears without returning.

Watch for the double count: the same chat may also stream in the ChatGPT desktop app. The 3 s merge
covers it if both fire close together.

**B. ChatGPT desktop: try a native notification signal next.**
1. Look in ChatGPT's settings for a "notify when response is ready" (or similar) option, and in Windows
   Settings → Notifications for the app's entry.
2. Make the app produce one finished-reply toast while it's in the background, then look in
   `wpndatabase.db` (tables `NotificationHandler`, `Notification`; XML payload in `Payload`;
   `ArrivalTime` is a FILETIME) for which handler and text it used.
3. If toasts exist, add a detector that polls the database read-only, using a copy, or `winsqlite3.dll`
   via P/Invoke, or Python. Beep on new rows for that handler. Expect the same limit as Claude: probably
   **no toast while the app is in front**.

**C. If you, Codex, are the agent being watched:** check whether the Codex app or CLI has its own
"run a command when a turn completes" hook. The Codex CLI is believed to have a `notify` setting in
`config.toml` that runs a program on turn completion; **check the current Codex docs**. If so, point
it at `powershell -STA -File BeepWatcher.ps1 -TestBeep`. That's precise, with no screen reading needed.

**D. Fallback: CPU heuristic for the ChatGPT desktop app.**
Sum `TotalProcessorTime` of the `ChatGPT.exe` processes whose command line has `--type=renderer`,
sampled every 500 ms. A reply is a sustained burst; the finish is a return to idle for about 2 s.
Only beep when ChatGPT is **not** the foreground window, to avoid false beeps while the user scrolls or
types. Measure first: it's unproven, and one renderer may also be busy for other reasons.

**E. Re-check accessibility on future app updates.** The UI Automation route was a dead end on version
`26.1215.5372.0` only. Re-run `tools/uia-recorder.ps1 -Processes ChatGPT -Match '.'` after app updates;
if content ever appears, a sidebar or Stop-button detector like the Claude one is the cleanest
solution.

---

## 9. How we tested (reuse these)

- **Recorder first, code second.** Start `tools/uia-recorder.ps1` in the background, ask the user to do
  a short scripted test (send a long prompt, switch away, wait 30 s, come back), then read which names
  flipped and when. Every Claude detector was designed from such a recording. Give the user simple
  numbered steps and plenty of time; a 3-step list with a 5-minute deadline confused them.
- **Fake site for content scripts:** `python tools/fake_chat_server.py chrome-extension` serves a page
  whose Send button streams a reply for 5 s and renames the title halfway. Check the title timeline
  with a small JS interval logger.
- **Waiting-for-user test:** in Claude Code, an "ask the user a question" tool makes the session show
  `Awaiting input`. We ran the watcher with `-ReminderMinutes 0.5 -MaxReminders 2` and the user
  confirmed hearing 3 beep-beeps. The log showed the first beep, then reminders 30 s apart.
- **Duplicate-beep test:** call `Invoke-Beep` twice 0.4 s apart (merged, logged
  `(merged with previous beep)`), then once 4 s later (beeps).
- **Health check after any change:** the watcher's CPU was about 0.8% of the machine and RAM about
  128 MB; parse-check with `[System.Management.Automation.Language.Parser]::ParseFile`.

---

## 10. User preferences and decisions (keep these)

- The sound is the user's Wi-Fi beep tone, as **two tight beeps ("T T")**, consistent every time. Not
  the 4-beep, 1-beep-per-second original, and not a timer-cut clip.
- A beep must also fire for **"needs your input/approval"**, with reminders. Otherwise the user comes
  back 10 minutes later to a stalled agent.
- It must work across tab switches and other windows. Being in front of the app isn't the case to solve.
- Push to `main` on GitHub as changes land. The user asked for continuous pushes. **No AI attribution
  lines** in commit messages.
- Keep the sound files (from YouTube) out of git.
- The user isn't a heavy coder: explain things in plain words, give numbered steps for anything they
  must do, and keep the explanation short.

---

## 11. Gotchas that cost time

- **PowerShell 5.1 encoding:** `Get-Content`/`Set-Content` on a UTF-8 file *without* a BOM read it as
  ANSI and garble emoji (`⏳` became `â³`). Read and write with
  `[IO.File]::ReadAllText/WriteAllText(..., UTF8)`, or keep a BOM. In JS, prefer `\uXXXX` escapes.
- `$True`/`$true` is a constant: `$True = …` throws. Don't name variables after it.
- `powershell -File x.ps1 -Arr a,b` passes **one** string, `"a,b"`; split on commas yourself.
- `.Replace()` with a multi-line here-string silently doesn't match if the file's line endings differ.
  Check `Contains()` first and throw if it's missing.
- A Microsoft Store app's exe can be launched with arguments through its execution alias in
  `%LOCALAPPDATA%\Microsoft\WindowsApps`.
- The browser-automation tool refuses chrome:// pages and the AI vendor's own settings pages; the user
  does those steps.
- Chrome UI Automation exposes **only the active tab's** web content per window; the **tab strip**
  (all titles) is always exposed. That's why title markers are the cross-tab channel.

---

## 12. Open items

1. ChatGPT desktop detection (§8-B/D).
2. chatgpt.com in Chrome (§8-A).
3. Claude approval prompts: the first beep is guaranteed (any change away from Running beeps). The exact
   label wording for reminders is unverified, because the session ran in auto mode and couldn't trigger
   an approval. The watcher logs `Sidebar label seen: '…'` for new labels: check the log after a real
   approval prompt and extend `$WaitingLabel` if needed.
4. The `Sidebar label seen` logging also picks up row titles that are prefixes of other titles
   (`Forked from …`). This is harmless noise; it could be filtered.
