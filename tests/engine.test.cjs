const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(require.resolve('../Chrome/engine.js'), 'utf8');

function harness() {
  const streams = [], contexts = [], events = [];
  let listener;
  const runtime = {
    id: 'sekmesesleri',
    onMessage: {addListener(fn) { listener = fn; }},
    async sendMessage(data) { events.push({...data}); }
  };
  const devices = {
    async getUserMedia(options) {
      const track = Object.assign(new EventTarget(), {
        readyState: 'live', stop() { this.readyState = 'ended'; }
      });
      const stream = Object.assign(new EventTarget(), {
        options, track, getAudioTracks: () => [track], getTracks: () => [track]
      });
      streams.push(stream);
      return stream;
    }
  };
  class AudioContext {
    state = 'suspended';
    currentTime = 3;
    destination = {};
    constructor() { contexts.push(this); }
    createMediaStreamSource() {
      return {connect: node => { this.gainAtConnection = node.gain.value; }, disconnect() {}};
    }
    createGain() {
      this.parameter = {
        cancelAndHoldAtTime() {},
        linearRampToValueAtTime(value, time) { Object.assign(this, {value, time}); }
      };
      return {gain: this.parameter, connect() {}, disconnect() {}};
    }
    async resume() { this.state = 'running'; }
    async close() { this.state = 'closed'; }
  }
  vm.runInNewContext(source, {
    AudioContext, chrome: {runtime}, navigator: {mediaDevices: devices}, setTimeout, clearTimeout
  });
  function send(op, id, options = {}) {
    return new Promise(resolve => {
      const input = {to: 'engine', op, id, streamId: 'authorized', ...options};
      assert.equal(listener(input, {id: runtime.id}, data => resolve(structuredClone(data))), true);
    });
  }
  return {send, streams, contexts, events, devices};
}

test('direct audio starts at the chosen low level before the first sample can play', async () => {
  const {send, contexts} = harness();
  assert.equal((await send('start', 1, {volume: 3, muted: false})).ok, true);
  const [context] = contexts;
  assert.equal(context.gainAtConnection, 0.03);
  await send('set', 1, {volume: 12});
  assert.equal(context.parameter.value, 0.12);
  await send('stop', 1);
});

test('independent tab audio, duplicate start, smooth gain, native track end', async () => {
  const {send, streams, contexts, events} = harness();
  await Promise.all([send('start', 1), send('start', 1, {volume: 60}), send('start', 2)]);
  assert.equal(streams.length, 2);
  assert.deepEqual(structuredClone(streams[0].options), {
    audio: {mandatory: {chromeMediaSource: 'tab', chromeMediaSourceId: 'authorized'}},
    video: false
  });
  const [first, second] = contexts;
  assert.equal(first.parameter.value, 0.6);
  assert.equal(first.state, 'running');
  await send('set', 1, {muted: true});
  assert.equal(first.parameter.value, 0);
  assert.equal(first.parameter.time, 3.015);
  assert.equal(second.parameter.value, 1);
  await send('set', 1, {muted: false});
  assert.equal(first.parameter.value, 0.6);
  await send('set', 1, {volume: 130});
  assert.equal(first.parameter.value, 1);
  streams[0].track.dispatchEvent(new Event('ended'));
  streams[0].dispatchEvent(new Event('inactive'));
  assert.deepEqual(events, [{to: 'worker', op: 'ended', id: 1}]);
  assert.equal(first.state, 'closed');
  assert.deepEqual(await send('list'), {ok: true, ids: [2]});
  assert.deepEqual(await send('stop', 2), {ok: true, ids: []});
  assert.equal(streams[1].track.readyState, 'ended');
  assert.equal(second.state, 'closed');
  assert.equal(events.length, 1);
});

test('immediate stop and restart discard the old stream only', async () => {
  const {send, streams, contexts, events} = harness();
  const start = send('start', 9);
  const stop = send('stop', 9);
  const fresh = send('start', 9);
  assert.equal((await start).ok, false);
  assert.equal((await stop).ok, true);
  assert.deepEqual(await fresh, {ok: true, ids: [9]});
  assert.equal(streams[0].track.readyState, 'ended');
  assert.equal(streams[1].track.readyState, 'live');
  assert.equal(contexts.length, 1);
  assert.equal(events.length, 0);
});

test('invalid input and authorization failures return errors without stale entries', async () => {
  const {send, devices} = harness();
  assert.equal((await send('start', 2, {streamId: ''})).ok, false);
  assert.equal((await send('set', 2, {volume: 10})).ok, false);
  devices.getUserMedia = async () => { throw Error('Denied'); };
  assert.deepEqual(await send('start', 2), {ok: false, error: 'Denied'});
  assert.deepEqual(await send('list'), {ok: true, ids: []});
});
