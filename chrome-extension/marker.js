// Claude Reply Tab Marker
// Puts "⏳ " in front of a claude.ai tab's title while Claude is replying and "✅ " when it's done.
// The ✅ stays until you look at the tab. Beep Watcher reads Chrome's tab titles, which Windows can see
// even for background tabs, and beeps when a ✅ appears.
//
// How it knows:
//  - start: the page sends a request to a ".../completion" or ".../retry_completion" endpoint
//           (the fetch is only observed, never changed), or the "Stop response" button appears.
//  - end:   the browser records that request as finished (Resource Timing), or, if no request was
//           seen, the "Stop response" button goes away.
(() => {
  'use strict';
  const TAG = '[ClaudeTabMarker]';
  const BUSY = '\u23F3 ', DONE = '\u2705 ';   // ⏳ and ✅
  const COMPLETION = /\/(retry_)?completion(?:[/?#]|$)/;
  const STOP_SELECTOR = 'button[aria-label="Stop response"]';

  let state = 'idle';           // idle | busy | done
  let pending = 0;              // completion requests in flight
  let sawRequest = false;       // this busy period was started by a request (trust requests, not the DOM)
  let stopVisible = false;
  let clearTimer = null;

  // ---------- title ----------
  const strip = (t) => t.replace(/^(\u23F3 |\u2705 )+/, '');
  let applying = false;
  function applyTitle() {
    if (applying) return;
    const base = strip(document.title);
    const want = (state === 'busy' ? BUSY : state === 'done' ? DONE : '') + base;
    if (document.title !== want) { applying = true; document.title = want; applying = false; }
  }
  function setState(s) {
    if (s === state) return;
    state = s;
    console.debug(TAG, 'state ->', s);
    clearTimeout(clearTimer);
    if (s === 'done') scheduleClear();
    applyTitle();
  }
  function scheduleClear() {
    clearTimeout(clearTimer);
    if (document.visibilityState === 'visible') {
      clearTimer = setTimeout(() => { if (state === 'done') setState('idle'); }, 4000);
    }
  }
  document.addEventListener('visibilitychange', () => { if (state === 'done') scheduleClear(); });

  // Keep our prefix when the page renames the tab (e.g. a new chat gets its title).
  const titleObserver = new MutationObserver(() => { if (state !== 'idle') applyTitle(); });
  function watchTitle() {
    const el = document.querySelector('head > title');
    if (el) titleObserver.observe(el, { childList: true, characterData: true, subtree: true });
    return !!el;
  }

  // ---------- busy / done transitions ----------
  function begin(fromRequest) {
    if (fromRequest) { pending++; sawRequest = true; }
    setState('busy');
  }
  function maybeFinish() {
    if (state !== 'busy') return;
    if (sawRequest ? pending > 0 : stopVisible) return;
    sawRequest = false;
    setState('done');
  }

  // Observe completion requests starting. The original promise is returned untouched.
  const origFetch = window.fetch;
  window.fetch = function (input, init) {
    const p = origFetch.apply(this, arguments);
    try {
      const url = typeof input === 'string' ? input : (input && input.url) || String(input);
      if (COMPLETION.test(url)) {
        begin(true);
        // A request that fails before any response never shows up in Resource Timing.
        p.then(null, () => { pending = Math.max(0, pending - 1); maybeFinish(); });
      }
    } catch (_) { /* never break the page */ }
    return p;
  };

  // Observe completion requests finishing (fires when the streamed body has fully arrived).
  try {
    new PerformanceObserver((list) => {
      for (const e of list.getEntries()) {
        if (COMPLETION.test(e.name)) { pending = Math.max(0, pending - 1); }
      }
      maybeFinish();
    }).observe({ type: 'resource', buffered: false });
  } catch (_) { /* Resource Timing unavailable: the DOM fallback below still works */ }

  // DOM fallback: the Stop button.
  const domObserver = new MutationObserver(() => {
    const now = !!document.querySelector(STOP_SELECTOR);
    if (now === stopVisible) return;
    stopVisible = now;
    if (now) { if (state !== 'busy') begin(false); }
    else maybeFinish();
  });

  function start() {
    if (!watchTitle()) {
      const headWait = new MutationObserver(() => { if (watchTitle()) headWait.disconnect(); });
      headWait.observe(document.documentElement, { childList: true, subtree: true });
    }
    domObserver.observe(document.documentElement, { childList: true, subtree: true });
  }
  if (document.documentElement) start();
  else document.addEventListener('readystatechange', start, { once: true });
})();
