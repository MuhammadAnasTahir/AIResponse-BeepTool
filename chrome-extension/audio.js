let queue = Promise.resolve();
function play() {
  return new Promise((resolve, reject) => {
    const audio = new Audio('beep.wav');
    audio.onended = resolve;
    audio.onerror = () => reject(new Error('Unable to load beep.wav'));
    audio.play().catch(reject);
  });
}
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (message.type !== 'play-clip' || sender.tab) return;
  queue = queue.then(play).then(() => respond({played: true}), () => respond({played: false}));
  return true;
});
