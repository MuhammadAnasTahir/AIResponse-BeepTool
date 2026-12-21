# Beep Watcher: design

## Why
Replies from AI apps often finish in about 20 seconds, but I come back 2 to 3 minutes later. A sound
the moment a reply finishes gets that time back. It has to work while I'm looking at something else:
another chat, another tab, or another app.

## What it does
Plays two beeps of `Wifi Beep Beep Ringtone.mp3` (the first 1.6 s) when Claude finishes in:

| Where | Signal | Visible to Windows when you're elsewhere? |
|---|---|---|
| Claude desktop: chats and Code sessions | sidebar row `<title> Running` loses `Running` | yes, while that sidebar (Chat or Code) is showing |
| claude.ai in Chrome | extension sets tab title `⏳ …` then `✅ …` | yes, from the tab strip, for any tab |
| Claude in Chrome side panel | its tab group is named `⌛<name>` while working | yes, from the tab strip, for any tab |

Everything is read through Windows UI Automation by one PowerShell script, polled about once a second.

## Claude desktop
- Row titles come from the `More options for <title>` buttons. A row is Running if its link reads
  `<title> Running…`.
- Beep when a Running title is still listed but no longer Running.
- **Waiting for you:** when Claude asks a question or needs an approval, the row changes from
  `Running` to `Awaiting input`. That is a Running → not-Running change, so it beeps (verified live
  2026-12-21). While a row stays waiting (`Awaiting input|approval`, `Needs …`, `Waiting for …`), the
  watcher beeps again every `ReminderMinutes` (2), up to `MaxReminders` (5). A reminder never resets
  the 3 s merge window, so a real finish right after a reminder still beeps. New sidebar labels are
  logged once (`Sidebar label seen`), to learn any other wording, such as for approval prompts.
- **Chat renamed as it finishes:** a Running title disappears, a new idle title appears, and most others
  are unchanged. This counts as finished.
- The app only exposes its contents when Windows says a screen reader is running. The watcher sets that
  flag without saving it, and clears it on exit if it set it.

### Chats in the background or behind the Code tab: the app's cached chat list (added 2026-12-21)
The app saves its chat list (the sidebar data) to
`%APPDATA%\Claude\IndexedDB\https_claude.ai_0.indexeddb.blob\…` as short-lived compressed files:
a Blink envelope, then raw Snappy, then V8-serialized values. Each chat entry has `last_settled_at`, the
moment its latest reply finished. The page JavaScript keeps writing these files while the window is in
the background or showing the Code tab. `ChatList` (C# in the watcher) decodes each new file in about
50 ms and beeps when a chat's `last_settled_at` moves forward by 5 s or more to a time within the last
`ChatFreshSeconds` (120). The 5 s rule absorbs server refreshes that rewrite the same finish a moment
later; the 120 s rule ignores refreshes of chats that finished long ago. A chat that already beeped
from the sidebar or a ✅ Chrome tab in the last 2 minutes doesn't beep again.
Verified 2026-12-21: a chat behind Chrome beeped about 1 s after finishing. A chat finishing while the
Code tab showed was seen 9 s after finishing; it was merged, because the same chat open on claude.ai in
Chrome had beeped first. An earlier run saw up to about 40 s delay for the Code tab, which matches the
app's periodic list refresh.

### Previously known gap: a chat finishing while the Code tab is showing (and the reverse)
The app removes the Chat sidebar from its window while Code is showing. Measured: none of the 4 render
surfaces expose it. The app's own "Claude finished the response" Windows notification only fires when
the app is not the foreground window. So nothing on this PC reports that finish. The watcher logs
`Out of view (no beep)`.

## Chrome
- **Tab strip reading:** for each Chrome window, a C# helper walks Chrome's own UI, skipping web page
  `Document` subtrees, finds the tab strip once and caches it. A read takes about 50 ms after the first.
- **claude.ai** (`chrome-extension/`, MV3, runs only on `https://claude.ai/*`, main world, no permissions):
  - busy when a `…/completion` or `…/retry_completion` fetch starts. The fetch is observed, never
    altered.
  - done when Resource Timing reports that request finished, which still fires in background tabs. If no
    request was seen, done is when the `Stop response` button disappears.
  - the title becomes `⏳ …` while busy and `✅ …` when done. `✅` stays until the tab is visible,
    then clears after 4 s. The prefix is re-applied if the page renames the tab.
  - the watcher beeps when the number of `✅` tabs goes up, so renames can't double-beep.
- **Side panel:** the watcher beeps when a `⌛<name>` group becomes `<name>`. If the group disappears
  instead, it stays silent.

## Approaches considered
1. Stop-button watching: only sees what's on screen. Rejected.
2. Desktop sidebar `Running` label. **Chosen for the desktop.**
3. claude.ai tab: extension plays the sound itself, using an offscreen document. Rejected: it would
   need a second copy of the sound and a second volume setting. Marking the title keeps one sound source.
4. Desktop chat while in Code: CPU heuristics fail because one renderer serves both views. Reading
   Windows notifications fails because the app posts none while it's in front.

## Not covered
ChatGPT desktop: its app, built on OpenAI's "Owl" Chromium, exposes nothing to UI Automation, even with
`--force-renderer-accessibility`.
