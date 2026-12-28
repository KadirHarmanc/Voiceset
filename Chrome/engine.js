'use strict';

// This offscreen document handles only streams authorized by the service worker.
// Pending entries reserve a tab until getUserMedia resolves or the worker stops it.
const channels = new Map();

function adjust(channel, message) {
  if (Number.isFinite(message.volume)) {
    channel.volume = Math.min(100, Math.max(0, message.volume));
  }
  if (typeof message.muted === 'boolean') channel.muted = message.muted;
  if (!channel.gain) return;
  if (Number.isFinite(message.balance) && channel.panner) {
    channel.panner.pan.setTargetAtTime(Math.max(-1,Math.min(1,message.balance/100)),channel.context.currentTime,0.009);
  }
  const parameter = channel.gain.gain;
  const now = channel.context.currentTime;
  parameter.cancelAndHoldAtTime(now);
  parameter.linearRampToValueAtTime(channel.muted ? 0 : channel.volume / 100, now + 0.015);
}

function release(channel) {
  if (channels.get(channel.id) === channel) channels.delete(channel.id);
  channel.stream?.getTracks().forEach(track => track.stop());
  channel.source?.disconnect();
  channel.gain?.disconnect();
  channel.panner?.disconnect();
  if (channel.context && channel.context.state !== 'closed') {
    channel.context.close().catch(() => {});
  }
}

function ended(channel) {
  if (channels.get(channel.id) !== channel) return;
  release(channel);
  chrome.runtime.sendMessage({to: 'worker', op: 'ended', id: channel.id}).catch(() => {});
}

async function connect(channel, streamId) {
  const {id} = channel;
  const stream = await navigator.mediaDevices.getUserMedia({
    video: false,
    audio: {mandatory: {chromeMediaSource: 'tab', chromeMediaSourceId: streamId}}
  });
  channel.stream = stream;
  if (channels.get(id) !== channel) throw new Error('Bağlantı iptal edildi.');
  const track = stream.getAudioTracks()[0];
  if (!track || track.readyState === 'ended') throw new Error('Sekmenin ses akışı kapandı.');
  track.addEventListener('ended', () => ended(channel), {once: true});
  stream.addEventListener('inactive', () => ended(channel), {once: true});

  const context = channel.context = new AudioContext({latencyHint: 'interactive'});
  channel.source = context.createMediaStreamSource(stream);
  channel.gain = context.createGain();
  // Set gain *before* connecting to avoid a burst at full volume.
  channel.gain.gain.value = channel.muted ? 0 : channel.volume / 100;
  channel.source.connect(channel.gain);
  if (context.createStereoPanner) {
    channel.panner = context.createStereoPanner();
    channel.gain.connect(channel.panner);
    channel.panner.connect(context.destination);
  } else channel.gain.connect(context.destination);
  if (context.state !== 'running') {
    let timeout;
    try {
      await Promise.race([
        context.resume(),
        new Promise((_, reject) => {
          timeout = setTimeout(() => reject(new Error('Ses çıkışı başlatılamadı.')), 4000);
        })
      ]);
    } finally {
      clearTimeout(timeout);
    }
  }
  if (channels.get(id) !== channel) throw new Error('Bağlantı iptal edildi.');
}

async function handle(message) {
  const {op, id, streamId} = message;
  if (op === 'list') return;
  if (!Number.isSafeInteger(id) || id < 0) throw new Error('Geçersiz sekme.');
  let channel = channels.get(id);
  if (op === 'stop') {
    if (channel) release(channel);
    return;
  }
  if (op !== 'start' && op !== 'set') throw new Error('Geçersiz komut.');
  if (channel) {
    adjust(channel, message);
    return channel.ready;
  }
  if (op === 'set') throw new Error('Sekme sesi bağlı değil.');
  if (typeof streamId !== 'string' || !streamId) throw new Error('Ses akışı seçilmedi.');
  channel = {id, volume: 100, muted: false};
  adjust(channel, message);
  channels.set(id, channel);
  channel.ready = connect(channel, streamId).catch(error => {
    release(channel);
    throw error;
  });
  return channel.ready;
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message?.to !== 'engine' || sender.id !== chrome.runtime.id || sender.tab) return;
  handle(message).then(
    () => reply({ok: true, ids: [...channels.keys()]}),
    error => reply({ok: false, error: error?.message || 'Sekme sesi ayarlanamadı.'})
  );
  return true;
});
