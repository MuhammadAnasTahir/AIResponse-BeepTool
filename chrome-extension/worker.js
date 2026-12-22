let creating;
async function notify() {
  const contexts = await chrome.runtime.getContexts({contextTypes: ['OFFSCREEN_DOCUMENT']});
  if (!contexts.length) {
    creating ??= chrome.offscreen.createDocument({
      url: 'audio.html', reasons: ['AUDIO_PLAYBACK'],
      justification: 'Play the four-second clip when a reply finishes.'
    }).finally(() => { creating = undefined; });
    await creating;
  }
  const result = await chrome.runtime.sendMessage({type: 'play-clip'});
  if (!result?.played) throw new Error('Could not play beep.wav');
}
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (message.type !== 'reply-finished' || !sender.tab) return;
  notify().then(() => respond(true), error => {
    console.warn(error.message);
    respond(false);
  });
  return true;
});
