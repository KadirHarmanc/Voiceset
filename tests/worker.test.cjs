const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const read = file => fs.readFileSync(require.resolve('../Chrome/' + file), 'utf8');
const tick = () => new Promise(resolve => setImmediate(resolve));
const event = () => {
  const listeners = [];
  return {addListener(handler){listeners.push(handler);}, emit(...args){const res=listeners.map(fn=>fn(...args));return res[0];}};
};

// One isolated world per document. Run the function actually passed by the worker.
function frame(volume) {
  class HTMLMediaElement {}
  const player = Object.assign(new HTMLMediaElement(), {volume});
  const world = vm.createContext({
    HTMLMediaElement,
    document: {querySelectorAll: () => [player], addEventListener() {}, removeEventListener() {}},
    MutationObserver: class {observe() {} disconnect() {}},
    performance
  });
  return {
    player,
    run: (fn, args) => vm.runInContext('(' + fn + ')(...' + JSON.stringify(args) + ')', world)
  };
}

function setup({fetch, createImageBitmap, disk={}, configure} = {}) {
  const extension = 'sekmesesleri';
  const getURL = path => 'chrome-extension://' + extension + '/' + path;
  const pages = new Map([1, 2, 3, 4, 5].map(id => [id, {
    id, windowId: 1, url: 'https://player.test/' + id, audible: true,
    mutedInfo: id === 3 ? {muted: true, reason: 'user'} : {muted: false}
  }]));
  pages.get(4).incognito = true;
  pages.get(5).url = 'chrome://settings';
  const frames = new Map([[1, frame(.8)], [2, frame(.4)], [3, frame(1)]]);
  configure?.(pages,frames);
  const data = {}, streams = new Map(), windows = [], focuses = [];
  const flags = {offscreen: false, grant: true, access: true};
  const packets=[];
  const port={postMessage(m){packets.push(structuredClone(m))},onMessage:event(),onDisconnect:event()};
  const runtime = {
    connectNative(name){assert.equal(name,'local.sekmesesleri.desktop');return port;},
    onStartup:event(),onInstalled:event(),
    id: extension, getURL, onMessage: event(),
    async getContexts() { return flags.offscreen ? [{}] : []; },
    async sendMessage(message) {
      const {to, op, id, streamId, ...settings} = message;
      assert.equal(to, 'engine');
      assert.equal(flags.offscreen, true);
      if (op === 'start') {
        assert.equal(streamId, 'tab-' + id);
        streams.set(id, settings);
      } else if (op === 'set') Object.assign(streams.get(id), settings);
      else if (op === 'stop') streams.delete(id);
      else assert.equal(op, 'list');
      return {ok: true, ids: [...streams.keys()]};
    }
  };
  const chrome = {
    runtime, action: {onClicked: event()}, commands: {onCommand: event()},
    alarms:{onAlarm:event(),create(){}},storage: {onChanged:event(),local:{
      async setAccessLevel(m) { assert.equal(m.accessLevel,'TRUSTED_CONTEXTS'); },
      async get(key) { return structuredClone({[key]:disk[key]}); },
      async set(values) { Object.assign(disk,structuredClone(values)); }
    },session: {
      async get(key) { return structuredClone(key == null ? data : {[key]: data[key]}); },
      async set(values) { Object.assign(data, structuredClone(values)); },
      async remove(key) { delete data[key]; }
    }},
    tabs: {
      onUpdated: event(), onRemoved: event(),onCreated:event(),onMoved:event(),onActivated:event(),onAttached:event(),
      async get(id) {
        if (!pages.has(id)) throw Error('No tab');
        return structuredClone(pages.get(id));
      },
      async query(filters = {}) {
        return structuredClone([...pages.values()].filter(t =>
          Object.entries(filters).every(([key,value]) => t[key] === value)));
      },
      async update(id, changes) {
        const page = pages.get(id);
        if ('muted' in changes) {
          page.mutedInfo = {muted: changes.muted, reason: 'extension', extensionId: extension};
          this.onUpdated.emit(id, {mutedInfo: page.mutedInfo});
        }
        if (changes.active) page.active = true;
        return structuredClone(page);
      }
    },
    scripting: {async executeScript({target, world, func, args}) {
      if (!flags.access) throw Error('Permission denied');
      assert.equal(target.allFrames, true);
      assert.equal(world, 'ISOLATED');
      return [{result: frames.get(target.tabId).run(func, args)}];
    }},
    tabCapture: {async getMediaStreamId({targetTabId}) {
      if (!flags.grant) throw Error('No activeTab grant');
      return 'tab-' + targetTabId;
    }},
    offscreen: {
      async createDocument({url, reasons}) {
        assert.equal(flags.offscreen, false);
        assert.equal(url, 'engine.html');
        assert.deepEqual([...reasons], ['USER_MEDIA']);
        flags.offscreen = true;
      },
      async closeDocument() { assert.equal(streams.size, 0); flags.offscreen = false; }
    },
    windows: {
      onFocusChanged: event(),
      async getLastFocused() { return {left: 0, top: 0, width: 1280}; },
      async create(opts) {
        windows.push({...opts});
        pages.set(90, {id: 90, windowId: 9, url: opts.url});
      },
      async update(id, opts) { if (opts.focused) focuses.push(id); }
    }
  };
  const context = vm.createContext({chrome, URL, crypto:require("node:crypto").webcrypto, TextEncoder, console, setTimeout, clearTimeout,
    fetch, createImageBitmap, btoa,
    importScripts: name => vm.runInContext(read(name), context)
  });
  vm.runInContext(read('worker.js'), context, {filename: 'worker.js'});
  function send(op, id, args = {}) {
    if (op !== 'ended'){
      const request = {op,id,...args};
      const record = pages.get(id);
      if(record?.url && !request.origin) request.origin = new URL(record.url).origin;
      return context.handleMac(request).then(async()=>{const data=await context.list();return structuredClone({ok:true,...data});},err=>({ok:false,error:err.message}));
    }
    const from = op === 'ended' ? {url: getURL('engine.html')} : {url: getURL('panel.html'), tab: {id: 90}};
    return new Promise(resolve => {
      const reply = answer => resolve(structuredClone(answer));
      assert.equal(runtime.onMessage.emit({to: 'worker', op, id, ...args}, {id: extension, ...from}, reply), true);
    });
  }
  async function run(...args) {
    const answer = await send(...args);
    assert.equal(answer.ok, true, answer.error);
    return answer.entries;
  }
  const entry = async id => (await run('list')).find(entry => entry.id === id);
  return {disk,packets,port,chrome, pages, frames, flags, streams, windows, focuses, send, run, entry};
}

test('relative levels in two tabs on the same site, zero and unmute preserve the previous gain', async () => {
  const {run, entry, pages, frames} = setup();
  assert.deepEqual((await run('list')).map(e => e.id), [1, 2, 3]);
  await Promise.all([run('level', 1, {volume: 70}), run('level', 1, {volume: 60}), run('level', 2, {volume: 25})]);
  assert.equal(frames.get(1).player.volume, .48);
  assert.equal(frames.get(2).player.volume, .1);
  await run('level', 1, {volume: 0});
  assert.equal(pages.get(1).mutedInfo.muted, true);
  assert.equal((await entry(1)).volume, 60);
  await run('mute', 1, {muted: false});
  assert.equal((await entry(1)).muted, false);
  assert.equal(frames.get(1).player.volume, .48);
  await run('resetAll');
  assert.equal(frames.get(1).player.volume, .8);
  assert.equal(frames.get(2).player.volume, .4);
  assert.equal(pages.get(3).mutedInfo.reason, 'user');
});

test('group restore preserves prior native, individual and subsequent external mutes', async () => {
  const {run, entry, pages} = setup();
  const group = () => run('group', null, {ids: [1, 2, 3]});
  const restore = () => run('restore',null);
  await run('mute', 2, {muted: true});
  await group();
  assert.deepEqual((await run('list')).map(e => e.group), [true, false, false]);
  await restore();
  assert.deepEqual((await run('list')).map(e => e.muted), [false, true, true]);
  await group();
  pages.get(1).mutedInfo = {muted: true, reason: 'user'};
  await restore();
  assert.equal((await entry(1)).group, false);
  assert.equal(pages.get(1).mutedInfo.reason, 'user');
  await run('resetAll');
  assert.deepEqual((await run('list')).map(e => e.muted), [true, false, true]);
});

test('failed site access and stream grant leave no claims, no gain changes and no open engine', async () => {
  const {flags, send, entry, frames} = setup();
  flags.access = flags.grant = false;
  assert.deepEqual(await send('level', 1, {volume: 40}), {ok: false, error: 'access'});
  assert.deepEqual(await send('connect', 1), {ok: false, error: 'grant'});
  assert.equal(flags.offscreen, false);
  assert.equal((await entry(1)).changed, false);
  assert.equal(frames.get(1).player.volume, .8);
  assert.equal((await send('level', 4, {volume: 40})).ok, false);
  assert.equal((await send('level', 5, {volume: 40})).ok, false);
});

test('handover removes media attenuation and closes the engine only after the last stream', async () => {
  const {run, entry, flags, frames, streams, chrome, pages} = setup();
  await run('level', 1, {volume: 60});
  await Promise.all([run('connect', 1), run('connect', 2)]);
  assert.equal(frames.get(1).player.volume, .8);
  assert.equal(streams.get(1).volume, 60);
  await run('mute', 1, {muted: true});
  assert.equal(streams.get(1).muted, true);
  await run('level', 1, {volume: 34});
  assert.deepEqual(streams.get(1), {volume: 34, muted: false});
  assert.equal(streams.get(2).volume, 100);
  streams.delete(1);
  await run('ended', 1);
  assert.equal((await entry(1)).mode, 'media');
  assert.equal(flags.offscreen, true);
  pages.delete(2);
  chrome.tabs.onRemoved.emit(2);
  await tick();
  assert.equal(streams.size, 0);
  assert.equal(flags.offscreen, false);
});

test('same-origin reload restores gain, cross-origin navigation resets both media and stream modes', async () => {
  const {run, send, frames, pages, chrome, entry, flags} = setup();
  await run('level', 1, {volume: 50});
  frames.set(1, frame(.6));
  chrome.tabs.onUpdated.emit(1, {status: 'complete'});
  await tick();
  assert.equal(frames.get(1).player.volume, .3);
  await run('connect', 2);
  for (const id of [1, 2]) {
    frames.set(id, frame(.9));
    pages.get(id).url = 'https://other.test/';
    chrome.tabs.onUpdated.emit(id, {url: pages.get(id).url});
  }
  await tick();
  assert.equal(flags.offscreen, false);
  assert.equal((await entry(1)).changed, false);
  assert.equal((await entry(2)).changed, false);
  assert.equal((await send('level', 1, {origin: 'https://player.test', volume: 60})).ok, false);
  assert.equal(frames.get(1).player.volume, .9);
});

test('action and shortcut only message the desktop panel without opening browser windows', async () => {
  const {packets,chrome, pages, windows, focuses, entry, streams} = setup();
  await chrome.action.onClicked.emit(pages.get(1));
  await chrome.commands.onCommand.emit('connect-audio', pages.get(2));
  assert.equal(windows.length, 0);
  assert.deepEqual(packets.filter(m=>m.type==='show').map(m=>m.id),[1,2]);
  assert.equal(streams.has(2), true);
  assert.equal((await entry(2)).from, true);
});

test('stream takeover clears our native mute, but never a user-set mute', async () => {
  const {run, pages, streams, entry} = setup();
  await run('mute', 1, {muted:true});
  await run('connect', 1);
  assert.equal(streams.get(1).muted, true);
  await run('mute', 1, {muted:false});
  streams.delete(1);
  await run('ended', 1);
  assert.equal((await entry(1)).muted, false);
  await run('connect', 3);
  await run('reset', 3);
  assert.equal(pages.get(3).mutedInfo.reason, 'user');
  assert.equal(pages.get(3).mutedInfo.muted, true);
});

test('an audible tab with only a silent video suggests connecting the output', async () => {
  const {frames,entry,run} = setup();
  frames.get(1).player.muted = true;
  await run('level', 1, {volume:60});
  assert.equal((await entry(1)).empty, true);
  frames.get(1).player.muted = false;
  await run('level', 1, {volume:50});
  assert.equal((await entry(1)).empty, false);
  await run('level', 1, {volume:100});
  assert.equal((await entry(1)).empty, false);
});

test('Meet shortcut routes the existing 3% level to direct audio and keeps other tabs independent', async () => {
  const {run, entry, chrome, pages, frames, streams} = setup({
    configure(pages, frames) {
      pages.get(1).url = 'https://meet.google.com/example-room';
      pages.get(1).active = true;
      // The local preview is silent while the tab plays the remote call.
      frames.get(1).player.muted = true;
    }
  });
  await run('level', 2, {volume: 25});
  await run('level', 1, {volume: 3});
  assert.equal((await entry(1)).empty, true);
  assert.equal(streams.size, 0);

  await chrome.commands.onCommand.emit('connect-audio', pages.get(1));
  const call = await entry(1);
  assert.equal(call.mode, 'stream');
  assert.equal(call.empty, false);
  assert.equal(call.volume, 3);
  assert.deepEqual(streams.get(1), {volume: 3, muted: false});
  assert.equal(frames.get(1).player.volume, .8);
  assert.equal(frames.get(1).player.muted, true);

  await run('level', 1, {volume: 15});
  assert.equal(streams.get(1).volume, 15);
  assert.equal(streams.size, 1);
  assert.equal((await entry(2)).volume, 25);
  assert.equal(frames.get(2).player.volume, .1);
});

test('solo, switching tracks and restoring never release unrelated manual mutes', async () => {
  const {run,pages} = setup();
  await run('solo',1);
  assert.deepEqual((await run('list')).map(e=>e.muted),[false,true,true]);
  await run('solo',2);
  assert.deepEqual((await run('list')).map(e=>e.muted),[true,false,true]);
  await run('solo',2);
  assert.deepEqual((await run('list')).map(e=>e.muted),[false,false,true]);
  assert.equal(pages.get(3).mutedInfo.reason,'user');
});
test('closing a solo tab automatically restores prior levels', async () => {
  const {run,chrome,pages} = setup();
  await run('solo',1);
  pages.delete(1);
  chrome.tabs.onRemoved.emit(1);
  await tick();await tick();
  assert.deepEqual((await run('list')).map(e=>e.muted),[false,true]);
});
test('per-tab stereo balance clamps and resets independently of level',async()=>{
  const {run,entry,streams}=setup();
  await run('connect',1);await run('connect',2);
  await run('balance',1,{balance:-200});await run('balance',2,{balance:74});
  await run('level',1,{volume:43});
  assert.equal((await entry(1)).balance,-100);
  assert.equal(streams.get(1).volume,43);
  assert.equal(streams.get(2).balance,74);
  await run('reset',2);assert.equal((await entry(2)).balance,0);
});
test('native port sends only authorized tabs with no path or query',async()=>{
  const {port,packets,pages,frames}=setup();
  pages.get(1).url='https://player.test/private?part=3';
  port.onMessage.emit({op:'level',id:1,origin:'https://player.test',volume:40});
  await new Promise(resolve=>setTimeout(resolve,90));
  const list=packets.filter(p=>p.type==='tabs').at(-1);
  assert.equal(list.entries.length,3);
  assert.equal(list.entries[0].origin,'https://player.test');
  assert.equal(JSON.stringify(list).includes('private?part'),false);
  assert.equal(Math.round(frames.get(1).player.volume*100),32);
  assert.equal(list.first&&list.last,true);
  assert.equal(list.activationEvents,true);
});

async function nextSnapshot(packets) {
  const deadline = Date.now() + 1500;
  while (!packets.some(p => p.type === 'tabs' && p.last)) {
    if (Date.now() >= deadline) assert.fail('No native tab snapshot');
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  return packets.splice(0).filter(m => m.type === 'tabs').flatMap(m => m.entries);
}

test('cold-start recency across windows preserves tab positions and skips protected tabs', async () => {
  const {pages, packets} = setup();
  Object.assign(pages.get(1), {index:0, lastAccessed:10, active:true});
  Object.assign(pages.get(2), {index:1, lastAccessed:20});
  Object.assign(pages.get(3), {index:0, windowId:7, lastAccessed:30, audible:false});
  pages.get(4).lastAccessed = pages.get(5).lastAccessed = 40;
  const rows = await nextSnapshot(packets);
  assert.deepEqual(rows.map(t => [t.id,t.win,t.index]), [[3,2,1],[2,1,2],[1,1,1]]);
  assert.ok(rows.every(t => !('lastAccessed' in t) && !('visits' in t)));
});

test('activation and window focus refresh the native order without timestamps or audio changes', async () => {
  const {pages, packets, chrome, frames, run} = setup();
  Object.assign(pages.get(3), {windowId:8, active:true, audible:false});
  await run('level', 2, {volume:50});
  await nextSnapshot(packets);
  pages.get(2).active = true;
  await chrome.tabs.onActivated.emit({tabId:2,windowId:1});
  assert.deepEqual((await nextSnapshot(packets)).map(t => t.id), [2,3,1]);
  chrome.windows.onFocusChanged.emit(-1);
  await chrome.windows.onFocusChanged.emit(8);
  const focused = await nextSnapshot(packets);
  assert.deepEqual(focused.map(t => t.id), [3,2,1]);
  assert.equal(focused[1].volume, 50);
  assert.equal(frames.get(2).player.volume, .2);
  pages.get(1).active = true;
  pages.get(2).active = false;
  await chrome.tabs.onActivated.emit({tabId:1,windowId:1});
  assert.deepEqual((await nextSnapshot(packets)).map(t => t.id), [1,3,2]);
  assert.deepEqual((await run('list')).map(t => t.id), [1,2,3]);
});

test('only activation dismisses the panel, including a new tab with no URL', async () => {
  const {chrome,packets,pages} = setup();
  await nextSnapshot(packets);
  const hides = () => packets.filter(p => p.type === 'hide');
  await chrome.tabs.onCreated.emit({id:6,active:false});
  await chrome.tabs.onUpdated.emit(1,{title:'Same tab'},pages.get(1));
  assert.equal(hides().length,0);
  await chrome.tabs.onActivated.emit({tabId:6,windowId:1});
  await chrome.tabs.onActivated.emit({tabId:1,windowId:1});
  assert.deepEqual(hides(),[{type:'hide'},{type:'hide'}]);
});

test('recency sorts the whole snapshot before splitting into native packets', async () => {
  const {pages, packets} = setup();
  for (let id=6; id<=155; id++) pages.set(id, {...pages.get(1),id,lastAccessed:id});
  const rows = await nextSnapshot(packets);
  assert.equal(rows.length, 153);
  assert.deepEqual(rows.slice(0,3).map(t => t.id), [155,154,153]);
  assert.deepEqual(rows.slice(-3).map(t => t.id), [1,2,3]);
});

const iconPNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
const iconBytes = Buffer.from(iconPNG, 'base64');
const iconRequest = {op:'icon', id:1, origin:'https://player.test'};

test('icons are requested on demand from the extension cache with no redirects or list echoes', async () => {
  const queries = [];
  let released = false;
  const {port, packets, pages} = setup({
    async fetch(url, options) {
      queries.push({url:new URL(url), options:{...options}});
      return new Response(iconBytes, {headers:{'Content-Type':'image/png'}});
    },
    async createImageBitmap() { return {close() {released = true;}}; }
  });
  pages.get(1).url = 'https://player.test/watch?private=42&size=999';
  pages.get(1).favIconUrl = 'https://outside.test/bad.ico';
  await nextSnapshot(packets);
  assert.equal(queries.length, 0);
  await port.onMessage.emit({...iconRequest, url:'https://outside.test/override'});
  assert.equal(queries.length, 1);
  const {url, options} = queries[0];
  assert.equal(url.protocol, 'chrome-extension:');
  assert.equal(url.host, 'sekmesesleri');
  assert.equal(url.pathname, '/_favicon/');
  assert.deepEqual([...url.searchParams], [['pageUrl',pages.get(1).url],['size','32']]);
  assert.deepEqual(options, {mode:'same-origin',credentials:'omit',redirect:'error'});
  assert.equal(released, true);
  await new Promise(resolve => setTimeout(resolve, 75));
  assert.deepEqual(packets, [{type:'icon',id:1,origin:'https://player.test',png:iconPNG}]);
  const manifest = JSON.parse(read('manifest.json'));
  assert.ok(manifest.permissions.includes('favicon'));
  assert.match(manifest.content_security_policy.extension_pages, /connect-src 'self';/);
});

test('protected, closed, incognito and mismatched tabs never trigger an icon lookup', async () => {
  let requests = 0;
  const {port, pages, packets} = setup({async fetch() { requests++; }});
  pages.get(3).url = 'https://chromewebstore.google.com/detail/app';
  await nextSnapshot(packets);
  for (const input of [
    {id:3,origin:'https://chromewebstore.google.com'}, {id:4}, {id:5,origin:'null'},
    {id:88}, {id:-1}, {id:'1'}, {origin:''}, {origin:'https://outside.test'}
  ]) await port.onMessage.emit({...iconRequest, ...input});
  assert.equal(requests, 0);
  assert.deepEqual(packets, []);
});

test('missing, corrupt, oversized and stale cached icons fail silently', async () => {
  const responses = [
    () => new Response('', {status:404}),
    () => { throw Error('cache miss'); },
    () => new Response(Buffer.alloc(100)),
    () => new Response(Buffer.concat([iconBytes, Buffer.alloc(16384)])),
    () => new Response(iconBytes.subarray(0,40)),
    () => { pages.get(1).url = 'https://other.test/'; return new Response(iconBytes); }
  ];
  let decodes = 0;
  const {port, pages, packets} = setup({
    async fetch() { return responses.shift()(); },
    async createImageBitmap(blob) {
      decodes++;
      if (blob.size !== iconBytes.length) throw Error('invalid PNG');
      return {close() {}};
    }
  });
  await nextSnapshot(packets);
  for (let i=0; i<6; ++i) await port.onMessage.emit(iconRequest);
  assert.equal(responses.length, 0);
  assert.equal(decodes, 2);
  assert.deepEqual(packets, []);
});

test('new browser session restores page gains with new tab IDs and no private browsing data on disk', async () => {
  const disk={};
  const url='https://player.test/watch?v=private-film&state=email#demo';
  const first=setup({disk,configure(pages){pages.get(1).url=url;pages.get(1).title='Private film';}});
  await first.run('level',1,{volume:37});
  await first.run('level',2,{volume:16});
  await first.run('mute',2,{muted:true});
  assert.doesNotMatch(JSON.stringify(disk),/player\.test|private|email|watch|demo/i);
  assert.equal(Object.keys(disk['levels.v1'].pages).length,2);
  const next=setup({disk,configure(pages,frames) {
    pages.get(2).url=url;
    pages.get(1).url='https://player.test/2';
    pages.get(3).url='https://player.test/watch?v=other';
    frames.set(1,frame(1));frames.set(2,frame(1));
  }});
  await next.chrome.runtime.onStartup.emit();
  assert.equal((await next.entry(1)).volume,16);
  assert.equal((await next.entry(2)).volume,37);
  assert.equal(next.frames.get(2).player.volume,.37);
  assert.equal((await next.entry(1)).muted,true);
  assert.equal((await next.entry(2)).muted,false);
  assert.equal((await next.entry(3)).volume,100);
  assert.equal(next.pages.get(3).mutedInfo.reason,'user');
  await next.chrome.runtime.onStartup.emit();
  assert.equal(next.frames.get(2).player.volume,.37);
});

test('two copies of the same URL remain independent after startup', async () => {
  const disk={};
  const configure=pages=>{pages.get(2).url=pages.get(1).url;};
  const first=setup({disk,configure});
  await first.run('level',1,{volume:38});
  await first.run('level',2,{volume:69});
  const next=setup({disk,configure});
  await next.chrome.runtime.onStartup.emit();
  assert.equal((await next.entry(1)).volume,38);
  assert.equal((await next.entry(2)).volume,69);
  await next.run('reset',2);
  const again=setup({disk,configure});
  await again.chrome.runtime.onStartup.emit();
  assert.equal((await again.entry(1)).volume,38);
  assert.equal((await again.entry(2)).volume,100);
});

test('group mute and solo are temporary, individual zero and previous gain persist',async()=>{
  const disk={};const a=setup({disk});
  await a.run('level',1,{volume:22});
  await a.run('level',1,{volume:0});
  await a.run('group',null,{ids:[1,2,3]});
  const b=setup({disk});await b.chrome.runtime.onStartup.emit();
  assert.equal((await b.entry(1)).muted,true);
  assert.equal((await b.entry(1)).volume,22);
  assert.equal((await b.entry(2)).muted,false);
  await b.run('mute',1,{muted:false});
  await b.run('solo',2);
  const c=setup({disk});await c.chrome.runtime.onStartup.emit();
  assert.equal((await c.entry(1)).muted,false);
  assert.equal((await c.entry(1)).volume,22);
  assert.equal(c.pages.get(3).mutedInfo.reason,'user');
});

test('discarded tabs wait until loaded, navigation and reset all include closed pages',async()=>{
  const disk={};const a=setup({disk});
  await a.run('level',1,{volume:39});
  await a.run('level',2,{volume:48});
  const b=setup({disk,configure(pages){pages.get(1).discarded=true;pages.delete(2);}});
  await b.chrome.runtime.onStartup.emit();
  assert.equal(b.frames.get(1).player.volume,.8);
  b.pages.get(1).discarded=false;
  await b.chrome.tabs.onUpdated.emit(1,{status:'complete'});
  assert.equal((await b.entry(1)).volume,39);
  b.pages.get(1).url='https://player.test/2';
  await b.chrome.tabs.onUpdated.emit(1,{url:b.pages.get(1).url});
  assert.equal((await b.entry(1)).volume,48);
  b.pages.get(1).url='https://player.test/10';
  await b.chrome.tabs.onUpdated.emit(1,{url:b.pages.get(1).url});
  assert.equal((await b.entry(1)).volume,100);
  assert.equal(b.frames.get(1).player.volume,.8);
  await b.run('resetAll');
  const c=setup({disk});await c.chrome.runtime.onStartup.emit();
  assert.equal((await c.entry(1)).volume,100);
  assert.equal((await c.entry(2)).volume,100);
});

test('balance returns after explicit reconnect only and startup does not undo Chrome mutes',async()=>{
  const disk={};const a=setup({disk});
  await a.run('connect',1);
  await a.run('level',1,{volume:55});
  await a.run('balance',1,{balance:-35});
  await a.run('level',2,{volume:18});
  const b=setup({disk,configure(pages){pages.get(2).mutedInfo={muted:true,reason:'user'};}});
  await b.chrome.runtime.onStartup.emit();
  assert.equal(b.streams.size,0);
  assert.equal(b.flags.offscreen,false);
  assert.equal((await b.entry(1)).volume,55);
  assert.equal(b.pages.get(2).mutedInfo.reason,'user');
  await b.run('connect',1);
  assert.equal(b.streams.get(1).balance,-35);
});

test('pre-2.6 handoff imports once, waits for titles and never overwrites a newer adjustment', async () => {
  const disk={};const a=setup({disk});
  const oldKey=require('node:crypto').createHash('sha256').update('https://player.test\0Lecture').digest('hex');
  const values={[oldKey]:{volume:26,balance:0,muted:false}};
  await a.run('importLevels',null,{values});
  assert.equal((await a.entry(1)).volume,100);
  a.pages.get(1).title='Lecture';
  await a.chrome.tabs.onUpdated.emit(1,{title:'Lecture'});
  assert.equal((await a.entry(1)).volume,26);
  assert.ok(a.packets.some(p=>p.type==='imported'));
  await a.run('level',1,{volume:51});
  const b=setup({disk});await b.run('importLevels',null,{values});
  assert.equal((await b.entry(1)).volume,51);
  await b.run('resetAll');
  await b.run('importLevels',null,{values});
  assert.equal(Object.keys(disk['levels.v1'].legacy).length,0);
});
