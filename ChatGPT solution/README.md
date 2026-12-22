# ChatGPT and Codex reply sounds on Windows

ChatGPT and Codex play **seconds 5 through 9 of `Beep.mp3`, once**. Claude uses the existing Wi-Fi double beep. Both OpenAI listeners use the same [four-second audio file](../chrome-extension/beep.wav).

## Turn it on

1. Double-click **Start desktop listener.cmd** for Codex and native ChatGPT. Starting it twice is safe. The existing Beep Watcher startup shortcut also starts it the next time you sign in. The updated tray watcher's **Quit** stops the desktop companion. To stop it independently, run `python desktop.py --stop` from this directory.
2. If you already installed **Claude Reply Tab Marker**, open `chrome://extensions` in that profile and click the circular **Reload** arrow on its card. It will be named **Claude and ChatGPT Reply Beep** after the update. Refresh your open ChatGPT and Claude tabs. For a first installation, use **Load unpacked** and select the project's [chrome-extension folder](../chrome-extension).
3. To use the Chrome listener in a separate desktop-style window, double-click **Open ChatGPT window.cmd** using the same Chrome profile. This opens the website in a Chrome app window.

## What triggers the sound

| Surface | Completion signal and focus behavior |
| --- | --- |
| ChatGPT in Chrome | Watches the originating conversation for a submitted or generating turn followed by a new assistant message with completed-reply actions. Every detected reply plays the clip, including in the focused tab. Keep the conversation tab open. Changing conversations inside the same tab can detach the detector from the original reply. A discarded or suspended tab can delay or miss its DOM update. |
| Codex desktop, local threads | Reads new top-level `task_complete` records under `~/.codex/sessions` (or `CODEX_HOME`). Filters helper agents and skips history at startup. Playback works with Codex focused or in the background. Two separate completions can queue two clips. |
| Native ChatGPT desktop | Reads the app's conversation-update log and reply controls with its window visible or hidden. An explicit update that adds conversation nodes, applies the current node, and settles to idle can trigger playback. It also watches reply controls, unread state for a generating thread, and English reply-ready Windows notifications. Detection depends on which signals the installed build emits. |
| Claude desktop, Claude Code and Claude in Chrome | Continue to use the [existing Claude watcher and hooks](../README.md). Its approval reminders, foreground behavior and background limitations still apply. |

For a quick check, request a reply that takes several seconds, switch to another app immediately, and leave it in front. The alert should arrive before you return. Repeat while watching the original conversation to hear the same alert. Desktop detections and playback appear in `desktop.log` next to this guide. The Chrome listener runs independently.

The bundled working folder already has the local audio. To rebuild it from the original MP3 after a fresh checkout, install Python with PyAV and NumPy and run `python make_sound.py` here. Desktop monitoring itself uses standard Python for Windows and Windows PowerShell. Audio files are excluded from Git by the parent project.

## Verification

Run `python test_desktop.py` for the completion, route, duplicate, partial-write and audio checks. Run `python test_browser.py` with Playwright and its Chromium installed for an offline extension test using a simulated ChatGPT page. The integration test checks a focused reply, a background tab, and playback through the end of the clip.
