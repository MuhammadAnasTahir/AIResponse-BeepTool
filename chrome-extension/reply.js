(() => {
  const stop = 'button[data-testid="stop-button"], button[aria-label="Stop streaming"], button[aria-label="Stop generating"]';
  const assistant = '[data-message-author-role="assistant"]';
  const feedback = '[data-testid="copy-turn-action-button"], [data-testid="good-response-turn-action-button"]';
  const chatId = () => location.pathname.match(/\/c\/([^/]+)/)?.[1];
  let pending = null;
  let previousMessage = null;
  function submitted() {
    pending = {chat: chatId(), previous: previousMessage};
  }
  document.addEventListener('submit', event => {
    if (event.target.querySelector('#prompt-textarea')) submitted();
  }, true);
  document.addEventListener('keydown', event => {
    if (event.key === 'Enter' && !event.shiftKey && !event.isComposing &&
        event.target.closest?.('#prompt-textarea')) submitted();
  }, true);

  function observeReply() {
    const id = chatId();
    const messages = document.querySelectorAll(assistant);
    const last = messages[messages.length - 1];
    const message = last?.getAttribute('data-message-id') || last;
    if (pending?.chat && pending.chat !== id) pending = null;
    if (document.querySelector(stop)) {
      pending ??= { chat: id, previous: previousMessage };
      pending.chat ??= id; // A new conversation acquires its URL during the first turn.
    } else if (pending && last && message !== pending.previous) {
      const turn = last.closest('[data-testid^="conversation-turn-"], article, section[data-turn]');
      if (turn?.querySelector(feedback)) {
        pending = null;
        chrome.runtime.sendMessage({type: 'reply-finished'}).catch(console.warn);
      }
    }
    previousMessage = message;
  }

  let cancelled = false;
  document.addEventListener('click', event => {
    if (event.target.closest?.('button[data-testid="send-button"]')) submitted();
    if (event.target.closest?.(stop)) {
      pending = null;
      cancelled = true;
    }
  }, true);
  const update = () => {
    if (cancelled && document.querySelector(stop)) return;
    cancelled = false;
    observeReply();
  };
  new MutationObserver(update).observe(document.documentElement, {
    subtree: true, childList: true, attributes: true,
    attributeFilter: ['data-testid', 'aria-label', 'data-message-id']
  });
  update();
})();
