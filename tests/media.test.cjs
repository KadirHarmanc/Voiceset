const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const vm = require('node:vm');

const source = readFileSync(join(__dirname, '../Chrome/media.js'), 'utf8');
const serialized = vm.runInNewContext(source + '\nmixMedia').toString();

class Media {
  constructor(volume, options = {}) {
    Object.assign(this, { nodeType: 1, volume, paused: false, muted: false, ended: false }, options);
  }
  querySelectorAll() { return []; }
}

function root(...children) {
  const listeners = new Map();
  return {
    children, listeners, scans: 0,
    querySelectorAll() { this.scans++; return children; },
    addEventListener(name, handler) { listeners.set(name, handler); },
    removeEventListener(name) { listeners.delete(name); },
    emit(target, type = 'volumechange') { listeners.get(type)?.({ target }); },
    insert(el) {
      children.push(el);
      Object.assign(el, { parentNode: this, isConnected: true, ownerDocument: this.ownerDocument });
      this.observer?.([{ addedNodes: [el], removedNodes: [] }]);
    },
    remove(el) {
      children.splice(children.indexOf(el), 1);
      el.isConnected = false;
      this.observer?.([{ addedNodes: [], removedNodes: [el] }]);
    }
  };
}

function frame(...children) {
  const document = root(...children);
  document.ownerDocument = document;
  for (const el of children) Object.assign(el, { ownerDocument: document, isConnected: true });
  class MutationObserver {
    constructor(fn) { this.fn = fn; }
    observe(node) { this.node = node; node.observer = this.fn; }
    disconnect() { this.node.observer = null; }
  }
  const context = vm.createContext({ HTMLMediaElement: Media, document, MutationObserver, performance });
  // Execute a fresh function for every call as chrome.scripting.executeScript does.
  const set = level => ({ ...vm.runInContext('(' + serialized + ')(' + level + ')', context) });
  return { document, set };
}

test('independent levels, duplicate events, zero, baseline restoration and disposal', () => {
  const a = new Media(0.8);
  const b = new Media(0.4, { paused: true });
  const c = new Media(1, { muted: true });
  const { document, set } = frame(a, b, c);
  assert.deepEqual(set(60), { count: 3, playing: 1 });
  for (let i = 0; i < 10; i++) document.emit(a);
  set(60);
  assert.deepEqual([a.volume, b.volume, c.volume], [0.48, 0.24, 0.6]);
  assert.equal(c.muted, true);
  set(0);
  assert.equal(a.volume, 0);
  set(25);
  assert.equal(a.volume, 0.2);
  set(100);
  assert.deepEqual([a.volume, b.volume, c.volume], [0.8, 0.4, 1]);
  assert.equal(document.observer, null);
  assert.equal(document.listeners.size, 0);
  assert.equal(document.scans, 1);
});

test('external volume changes update baseline before or after an event', () => {
  const player = new Media(1);
  const { document, set } = frame(player);
  set(50);
  player.volume = 0.6;
  document.emit(player);
  assert.equal(player.volume, 0.3);
  player.volume = 0.8;
  set(25);
  assert.equal(player.volume, 0.2);
  set(100);
  assert.equal(player.volume, 0.8);
});

test('replacement elements and open shadow trees are attenuated without rescanning', () => {
  const { document, set } = frame();
  assert.deepEqual(set(50), { count: 0, playing: 0 });
  const first = new Media(0.4);
  document.insert(first);
  assert.equal(first.volume, 0.2);
  document.remove(first);
  assert.equal(first.volume, 0.4);
  const shadowRoot = root();
  const host = { nodeType: 1, shadowRoot, querySelectorAll: () => [] };
  Object.assign(shadowRoot, { host, ownerDocument: document });
  document.insert(host);
  const second = new Media(1);
  shadowRoot.insert(second);
  assert.equal(second.volume, 0.5);
  second.volume = 0.8;
  shadowRoot.emit(second, 'play');
  assert.equal(second.volume, 0.4);
  assert.deepEqual(set(60), { count: 1, playing: 1 });
  assert.equal(document.scans, 1);
  set(100);
  assert.equal(second.volume, 0.8);
  assert.equal(shadowRoot.listeners.size, 0);
});

test('frame state is isolated, invalid inputs are ignored, and a failed setter is contained', () => {
  const readOnly = new Media(1);
  Object.defineProperty(readOnly, 'volume', { get: () => 1, set: () => { throw Error('read only'); } });
  const one = new Media(1), two = new Media(1);
  const a = frame(readOnly, one), b = frame(two);
  assert.deepEqual(a.set(20), { count: 1, playing: 1 });
  b.set(90);
  a.set(200);
  a.set(-1);
  a.set(NaN);
  assert.deepEqual([one.volume, two.volume], [0.2, 0.9]);
  b.set(100);
  assert.deepEqual([one.volume, two.volume], [0.2, 1]);
});

test('rounded player feedback does not compound or keep rewriting the site level', () => {
  const player = new Media(0.83);
  const { document, set } = frame(player);
  set(33);
  player.volume = 0.27;
  document.emit(player);
  assert.equal(player.volume, 0.27);
  set(100);
  assert.equal(player.volume, 0.83);
  set(50);
  for (let i = 0; i < 8; i++) {
    player.volume = 1;
    document.emit(player);
  }
  assert.equal(player.volume, 1);
  set(25);
  assert.equal(player.volume, 0.25);
});
