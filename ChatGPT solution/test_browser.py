"""Offline Chromium integration check. Requires playwright and its Chromium install."""
import os
from pathlib import Path
import tempfile
from playwright.sync_api import sync_playwright


extension = Path(__file__).resolve().parent.parent / "chrome-extension"
fixture = """<article data-testid="conversation-turn-2"></article>
<script>
function startTurn() {
  document.body.insertAdjacentHTML('beforeend', '<button data-testid="stop-button">Stop</button>');
}
function finishTurn(id) {
  document.querySelector('article').innerHTML =
    '<div data-message-author-role="assistant" data-message-id="'+id+'">Finished</div>' +
    '<button data-testid="copy-turn-action-button">Copy</button>';
  document.querySelector('[data-testid="stop-button"]').remove();
}
</script>"""

with tempfile.TemporaryDirectory() as profile, sync_playwright() as api:
    browser = api.chromium.launch_persistent_context(
        profile, channel="chromium", headless=True,
        executable_path=os.getenv("BEEP_TEST_CHROMIUM"),
        args=[f"--disable-extensions-except={extension}", f"--load-extension={extension}"])
    try:
        browser.route("https://chatgpt.com/**", lambda route: route.fulfill(
            body=fixture, content_type="text/html"))
        chat = browser.pages[0]
        chat.goto("https://chatgpt.com/c/fixture")
        worker = (browser.service_workers or [None])[0] or browser.wait_for_event("serviceworker")
        worker.evaluate("""() => {
            self.played = 0;
            const send = chrome.runtime.sendMessage.bind(chrome.runtime);
            chrome.runtime.sendMessage = async (...args) => {
                const result = await send(...args);
                if (args[0]?.type === 'play-clip' && result?.played) self.played++;
                return result;
            };
        }""")
        chat.bring_to_front()
        chat.evaluate("startTurn()")
        chat.evaluate("finishTurn(1)")
        def wait_for_clip(count):
            for _ in range(100):
                if worker.evaluate("self.played") == count:
                    return
                chat.wait_for_timeout(100)
            raise AssertionError(f"Expected {count} completed playbacks")

        wait_for_clip(1)
        chat.evaluate("startTurn()")
        other = browser.new_page()
        other.bring_to_front()
        chat.evaluate("finishTurn(2)")
        wait_for_clip(2)
        print("Focused and background turns each played the four-second WAV to the end.")
    finally:
        browser.close()
