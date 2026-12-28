'use strict';
importScripts('media.js');
importScripts('preferences.js');

const session = chrome.storage.session;

const engineURL = chrome.runtime.getURL('engine.html');
const ongoing = new Map();
const key = id => 'mix:' + id;
const usedKey = id => 'used:' + id;
const initial = () => ({volume:100,mode:'media',muted:false,group:false});
const state = async id => ({...initial(), ...(await session.get(key(id)))[key(id)]});
const save = (id,s) => session.set({[key(id)]:s});
const isWeb = t => t && !t.incognito && /^https?:\/\//.test(t.url || '') &&
  !/^https?:\/\/(chromewebstore\.google\.com\/|chrome\.google\.com\/webstore)/.test(t.url);
const originOf = t => new URL(t.url).origin;
const streamMode = s => s.mode === 'stream';
const silent = (t,s) => streamMode(s) ? s.muted : Boolean(t.mutedInfo?.muted);

// Session storage survives worker restarts. Serialize per-tab writes while
// keeping unrelated sliders responsive.
function serial(lane, job) {
  const task = (ongoing.get(lane) || Promise.resolve()).then(job,job);
  ongoing.set(lane, task);
  function clear() { if (ongoing.get(lane) === task) ongoing.delete(lane); }
  task.then(clear, clear);
  return task;
}
async function webTab(id) {
  const t = await chrome.tabs.get(id);
  if (!isWeb(t)) throw Error('Bu sekme Chrome tarafından korunuyor.');
  return t;
}
async function media(id, volume) {
  const frames = await chrome.scripting.executeScript({
    target:{tabId:id, allFrames:true}, world:'ISOLATED', func:mixMedia, args:[volume]
  });
  if (!frames.some(f => f.result)) throw Error('access');
  const stats = {count:0,playing:0};
  for (const {result} of frames) {
    stats.count += result?.count || 0;
    stats.playing += result?.playing || 0;
  }
  return stats;
}
const engineOpen = async () => (await chrome.runtime.getContexts({
  contextTypes:['OFFSCREEN_DOCUMENT'], documentUrls:[engineURL]
})).length > 0;
async function engine(op,id,data={}) {
  const answer = await chrome.runtime.sendMessage({to:'engine',op,id,...data});
  if (!answer?.ok) throw Error(answer?.error || 'Ses bağlantısı kesildi.');
  return answer.ids;
}
async function closeIfEmpty() {
  if (await engineOpen() && !(await engine('list')).length) await chrome.offscreen.closeDocument();
}
function stop(id) {
  return serial('engine',async () => {
    if (await engineOpen()) {
      await engine('stop',id);
      await closeIfEmpty();
    }
  });
}

async function connect(t,s) {
  if (streamMode(s)) return;
  const id = t.id;
  const muted = silent(t,s);
  // Only an explicit menu or shortcut action can reach this point.
  await serial('engine',async () => {
    if (!await engineOpen()) {
      await chrome.offscreen.createDocument({
        url:'engine.html', reasons:['USER_MEDIA'],
        justification:'Seçilen sekmenin sesini ayarlayıp yerel ses çıkışına iletmek.'
      });
    }
    try {
      let streamId;
      try { streamId = await chrome.tabCapture.getMediaStreamId({targetTabId:id}); }
      catch { throw Error('grant'); }
      await engine('start',id,{streamId,volume:s.volume,muted});
      if (s.balance) await engine('set',id,{balance:s.balance});
      // Undo media attenuation only after the stream has its own gain.
      if (s.volume !== 100) await media(id,100);
      if (originOf(await webTab(id)) !== originOf(t)) throw Error('Sekme adresi değişti.');
      if (muted && t.mutedInfo?.extensionId === chrome.runtime.id) {
        // This mute is now handled by the gain node. Do not leave a
        // second native mute behind when Chrome ends the stream.
        await chrome.tabs.update(id,{muted:false});
      }
      await save(id,{...s,origin:originOf(t),mode:'stream',muted,empty:false});
    } catch (e) {
      await engine('stop',id).catch(() => {});
      await closeIfEmpty().catch(() => {});
      throw e;
    }
  });
}

async function remember(t,s) {
  if (!s.page) s.page = await preferences.page(t);
  await save(t.id,s);
  await preferences.remember(t,s);
}

// Restoring a level must not initiate tab capture, wake discarded pages,
// or undo a mute that the user set in Chrome.
let resetEpoch = 0;
async function restorePage(t,tabs) {
  if (!isWeb(t) || t.discarded) return;
  const epoch = resetEpoch;
  const pref = await preferences.find(t,tabs);
  if (!pref || epoch !== resetEpoch) return;
  const current = await webTab(t.id);
  if (current.url !== t.url || current.discarded || epoch !== resetEpoch) return;
  const s = {...initial(),...pref,origin:originOf(t)};
  if (s.muted && !current.mutedInfo?.muted) await chrome.tabs.update(t.id,{muted:true});
  if (s.volume !== 100) {
    try {
      const stats = await media(t.id,s.volume);
      s.empty = !stats.count || (current.audible && !stats.playing);
    } catch { s.empty = true; } // retry at document completion or first playback
  }
  if (epoch !== resetEpoch) return reset(t.id,s,t);
  await save(t.id,s);
}
async function restoreOpen() {
  const tabs = await chrome.tabs.query({});
  await Promise.allSettled(tabs.filter(isWeb).map(t => serial(t.id,async () => {
    if (!(await session.get(key(t.id)))[key(t.id)]) await restorePage(t,tabs);
  })));
  schedule();
}

async function setMute(t,s,muted,group=false,temporary=false) {
  if (streamMode(s)) await engine('set',t.id,{muted});
  else await chrome.tabs.update(t.id,{muted});
  s.muted = muted;
  s.group = group && muted;
  s.origin = originOf(t);
  if (temporary) await save(t.id,s);
  else await remember(t,s);
}
async function level(t,s,volume) {
  if (!Number.isFinite(volume)) throw Error('Geçersiz ses seviyesi.');
  volume = Math.min(100,Math.max(0,Math.round(volume)));
  if (volume === 0) return setMute(t,s,true);
  if (streamMode(s)) {
    await engine('set',t.id,{volume,muted:false});
  } else {
    let stats;
    if (volume !== 100 || s.volume !== 100) {
      try { stats = await media(t.id,volume); }
      catch { throw Error('access'); }
    }
    s.empty = volume !== 100 && (!stats.count || (t.audible && !stats.playing));
    if (silent(t,s)) await chrome.tabs.update(t.id,{muted:false});
  }
  Object.assign(s,{volume,muted:false,group:false,origin:originOf(t)});
  await remember(t,s);
}

async function reset(id,s,t,expired=false) {
  if (streamMode(s)) await stop(id);
  else if (!expired && s.volume !== 100) {
    try { await media(id,100); }
    catch { throw Error('access'); }
  }
  // Preserve the user's own native mute on reset.
  const current = t && await chrome.tabs.get(id).catch(() => null);
  if (current?.mutedInfo?.muted && current.mutedInfo.extensionId === chrome.runtime.id) {
    await chrome.tabs.update(id,{muted:false});
  }
  await session.remove(key(id));
}

// lastAccessed covers the history before this worker started, but switching
// between windows need not activate a new tab. Keep those visits in session
// storage, separate from the mixer state and never sent to the desktop.
let lastVisit = 0;
function rememberVisit(getTab) {
  const stamp = lastVisit = Math.max(Date.now(), lastVisit + 1);
  return serial('visits', async () => {
    const tab = await getTab();
    if (isWeb(tab)) await session.set({[usedKey(tab.id)]:stamp});
  }).catch(() => {}).finally(schedule);
}

async function list() {
  const [tabs,data] = await Promise.all([chrome.tabs.query({}),session.get(null)]);
  const visits = new Map();
  const entries = tabs.filter(isWeb).map(t => {
    const s = data[key(t.id)] || initial();
    visits.set(t.id, Math.max(t.lastAccessed || 0, data[usedKey(t.id)] || 0));
    return {
      id:t.id,title:(t.title || new URL(t.url).hostname).slice(0,220),origin:originOf(t),
      win:t.windowId,index:t.index+1,active:Boolean(t.active),balance:s.balance||0,
      audible:Boolean(t.audible),muted:silent(t,s),volume:s.volume,mode:s.mode,
      empty:Boolean(s.empty),group:Boolean(s.group),from:t.id === data.from,
      changed:Boolean(data[key(t.id)] && (s.volume !== 100 || streamMode(s) || s.muted || s.balance))
    };
  });
  return {entries,visits,note:data.note || ''};
}
async function dispatch(m) {
  if (m.op === 'list') return list();
  if (m.op === 'clearNote') return session.remove('note');
  if (m.op === 'group' || m.op === 'resetAll') {
    if (m.op === 'resetAll') {
      resetEpoch++;
      await preferences.clear();
    }
    const {entries} = await list();
    const chosen = entries.filter(e => m.op === 'resetAll' ? e.changed :
      m.restore ? e.group : !e.muted && m.ids?.includes(e.id));
    const results = await Promise.allSettled(chosen.map(({id}) => serial(id,async () => {
      const t = await webTab(id), s = await state(id);
      if (m.op === 'resetAll') return reset(id,s,t);
      if (m.restore && !s.group) return;
      if (!m.restore && silent(t,s)) return;
      if (m.restore && !streamMode(s) && t.mutedInfo?.extensionId !== chrome.runtime.id) {
        return save(id,{...s,muted:false,group:false});
      }
      return setMute(t,s,!m.restore,!m.restore,true);
    })));
    if (results.some(r => r.status === 'rejected')) throw Error('Bazı sekmeler değiştirilemedi. Site izinlerini kontrol et.');
    return;
  }
  const id = m.id;
  if (!Number.isInteger(id) || id < 0) throw Error('Sekme bulunamadı.');
  return serial(id,async () => {
    const t = await webTab(id), s = await state(id);
    if (m.origin && m.origin !== originOf(t)) throw Error('Adres değişti. Tekrar dene.');
    switch (m.op) {
      case 'level': return level(t,s,m.volume);
      case 'balance': {
        if (!streamMode(s) || !Number.isFinite(m.balance)) throw Error('Önce sekme sesini bağla.');
        s.balance = Math.max(-100, Math.min(100, Math.round(m.balance)));
        await engine('set',id,{balance:s.balance});
        return remember(t,s);
      }
      case 'mute': return setMute(t,s,Boolean(m.muted));
      case 'connect': return connect(t,s);
      case 'reset':
        await reset(id,s,t);
        return preferences.remember(t,null);
      case 'focus':
        await chrome.tabs.update(id,{active:true});
        await chrome.windows.update(t.windowId,{focused:true});
        return;
      default: throw Error('Tanımsız işlem.');
    }
  });
}

chrome.runtime.onMessage.addListener((m,sender,respond) => {
  if (sender.id !== chrome.runtime.id || m?.to !== 'worker') return;
  let task;
  if (sender.url === engineURL && m.op === 'ended') {
    task = serial(m.id,async () => {
      if (streamMode(await state(m.id))) await session.remove(key(m.id));
      await serial('engine',closeIfEmpty);
    });
  }
  else return;
  task.then(data => respond({ok:true,...data}),e => respond({ok:false,error:e.message}));
  return true;
});

async function openPanel(t, note='') {
  if (isWeb(t)) await session.set({from:t.id});
  connectMac();
  if (note) toMac({type:'error',message:note});
  toMac({type:'show',id:t?.id || 0});
  schedule();
}
chrome.action.onClicked.addListener(t => openPanel(t));
chrome.commands.onCommand.addListener(async (command,tab) => {
  if (command !== 'connect-audio') return;
  const t = tab || (await chrome.tabs.query({active:true,lastFocusedWindow:true}))[0];
  let note = '';
  try {
    if (!isWeb(t)) throw Error('Kısayolu ses çalan web sekmesinde kullan.');
    await dispatch({op:'connect',id:t.id,origin:originOf(t)});
  } catch (e) {
    note = e.message === 'grant' ? 'Sekmeyi aç, ardından ⌥⇧A tuşlarına bas.' : e.message;
  }
  await openPanel(t,note);
});

chrome.tabs.onRemoved.addListener(id => {
  serial('visits', () => session.remove(usedKey(id))).catch(() => {});
  serial(id,async () => {
    if (streamMode(await state(id))) await stop(id);
    await session.remove(key(id));
  }).catch(() => {});
});
chrome.tabs.onUpdated.addListener((id,change) => {
  const ready = change.status === 'complete' || change.audible || change.discarded === false;
  if (!change.url && !change.mutedInfo && !ready && !change.title) return;
  return serial(id,async () => {
    const s = (await session.get(key(id)))[key(id)];
    const t = await chrome.tabs.get(id);
    if (!s) {
      if (change.url || ready || change.title) await restorePage(t);
      return;
    }
    if (!isWeb(t) || (s.origin && s.origin !== originOf(t))) {
      await reset(id,s,t,true);
      return restorePage(t);
    }
    if (streamMode(s)) return;
    if (change.url && s.page && s.page.split('.')[0] !== (await preferences.page(t)).split('.')[0]) {
      await reset(id,s,t,t.discarded || change.status === 'loading');
      return restorePage(t);
    }
    if (change.mutedInfo && s.muted && (!t.mutedInfo?.muted || t.mutedInfo?.extensionId !== chrome.runtime.id)) {
      const wasGroup = s.group;
      s.muted = s.group = false;
      if (wasGroup) await save(id,s);
      else await remember(t,s);
    }
    if (!t.discarded && s.volume !== 100 && ready) {
      try {
        const stats = await media(id,s.volume);
        const empty = !stats.count || (t.audible && !stats.playing);
        if (s.empty !== empty) await save(id,{...s,empty});
      } catch { await save(id,{...s,empty:true}); }
    }
  }).catch(() => {});
});

// The app receives controls and metadata. All sound stays in Chrome.
const host = 'local.sekmesesleri.desktop';
let macPort, sendTimer, revision=0;
function toMac(msg) {
  try { macPort?.postMessage(msg); } catch {}
}

// Ask Chrome's own icon cache only. Neither a caller-supplied URL nor a
// website's favIconUrl is a network destination for the worker.
async function sendIcon({id, origin}, port) {
  if (!Number.isInteger(id) || id < 0 || !origin) return;
  const tab = await webTab(id);
  if (originOf(tab) !== origin) return;
  const local = new URL(chrome.runtime.getURL('_favicon/'));
  local.searchParams.set('pageUrl', tab.url);
  local.searchParams.set('size', '32');
  const response = await fetch(local.href, {
    mode:'same-origin', credentials:'omit', redirect:'error'
  });
  if (!response.ok || response.redirected) return;
  const body = await response.blob();
  if (body.size < 33 || body.size >= 12 * 1024) return; // Keep base64 under 16 KiB.
  const bytes = new Uint8Array(await body.arrayBuffer());
  if (![137,80,78,71,13,10,26,10].every((v,i) => bytes[i] === v)) return;
  const header = new DataView(bytes.buffer);
  if (header.getUint32(16) > 64 || header.getUint32(20) > 64) return;
  const bitmap = await createImageBitmap(body);
  bitmap.close();
  if (originOf(await webTab(id)) !== origin || macPort !== port) return;
  const png = btoa(String.fromCharCode(...bytes));
  if (png.length < 16384) toMac({type:'icon', id, origin, png});
}

function schedule() {
  if (!macPort || sendTimer) return;
  sendTimer = setTimeout(async () => {
    sendTimer = null;
    const generation = ++revision;
    const [{entries,visits}, {solo=0}] = await Promise.all([list(),session.get('solo')]);
    if (generation !== revision) return;
    const windows = [...new Set(entries.map(e => e.win))];
    const result = entries.map(e => ({...e,win:windows.indexOf(e.win)+1}));
    // Preserve Chrome's window/tab numbering, then sort before batching.
    result.sort((a,b) => visits.get(b.id) - visits.get(a.id) || Number(b.active) - Number(a.active));
    const size = 150;
    for (let i=0; i<result.length || i===0; i+=size) {
      toMac({type:'tabs',activationEvents:true,remembersLevels:true,entries:result.slice(i,i+size),first:i===0,last:i+size>=result.length,solo});
    }
  },45);
}
async function clearGroup() {
  await dispatch({op:'group',restore:true});
  await session.remove('solo');
}
async function isolate(m) {
  const {solo} = await session.get('solo');
  const t = await webTab(m.id);
  if (m.origin !== originOf(t)) throw Error('Sekmenin adresi değişti.');
  await clearGroup();
  if (m.id === solo) return;
  const {entries} = await list();
  const row = entries.find(e=>e.id===m.id);
  if (row.muted) throw Error('Önce bu sekmenin sesini aç.');
  await session.set({solo:m.id});
  await dispatch({op:'group',ids:entries.filter(e=>e.id!==m.id && !e.muted).map(e=>e.id)});
}
async function handleMac(m) {
  if (m.op === 'importLevels') {
    await preferences.importLevels(m.values);
    toMac({type:'imported'});
    return restoreOpen();
  }
  if (m.op === 'list') return;
  if (m.op === 'solo') return serial('group',()=>isolate(m));
  if (m.op === 'restore') return serial('group',clearGroup);
  if (m.op === 'resetAll' || m.op === 'group') {
    return serial('group',async()=>{
      await session.remove('solo');
      if (m.op === 'group') await clearGroup();
      return dispatch(m);
    });
  }
  if (!['level','mute','focus','connect','reset','balance'].includes(m.op)) return;
  if (!m.origin || !Number.isInteger(m.id)) throw Error('Sekme bulunamadı.');
  return dispatch(m);
}
function connectMac() {
  if (macPort) return;
  const port = chrome.runtime.connectNative(host);
  macPort=port;
  port.onMessage.addListener(m => {
    if (m?.op === 'icon') return sendIcon(m, port).catch(() => {});
    handleMac(m).catch(err=>toMac({type:'error',id:m.id || 0,message:err.message})).finally(schedule);
  });
  port.onDisconnect.addListener(()=>{
    void chrome.runtime.lastError;
    if (macPort === port) macPort = null;
  });
  schedule();
}
chrome.storage.onChanged.addListener((_,area)=>{ if(area==='session')schedule(); });
chrome.tabs.onRemoved.addListener(async (id)=>{
  if ((await session.get('solo')).solo === id) await serial('group',clearGroup);
  schedule();
});
chrome.tabs.onUpdated.addListener(async (id,change,tab)=>{
  if (change.audible && isWeb(tab)) {
    const {solo} = await session.get('solo');
    if (solo && solo!==id && !tab.mutedInfo?.muted) {
      await serial('group',async()=>{
        if ((await session.get('solo')).solo===solo)
          await dispatch({op:'group',ids:[id]});
      });
    }
  }
  if (['title','audible','mutedInfo','url','status'].some(k=>k in change)) schedule();
});
for (const event of [chrome.tabs.onCreated,chrome.tabs.onMoved,chrome.tabs.onAttached]) event.addListener(schedule);
chrome.tabs.onActivated.addListener(({tabId}) => {
  // Activation precedes URL availability for a new tab. Dismiss immediately,
  // without forwarding an identifier or waiting for the next list update.
  toMac({type:'hide'});
  return rememberVisit(() => chrome.tabs.get(tabId));
});
chrome.windows.onFocusChanged.addListener(windowId => {
  if (windowId < 0) return;
  return rememberVisit(async () => (await chrome.tabs.query({active:true,windowId}))[0]);
});
chrome.tabs.onCreated.addListener(t => {
  if (isWeb(t)) return serial(t.id,async () => {
    if (!(await session.get(key(t.id)))[key(t.id)]) await restorePage(t);
  }).catch(() => {});
});
function onReady() {
  chrome.alarms.create('reconnect',{periodInMinutes:1});
  connectMac();
  return restoreOpen();
}
chrome.runtime.onStartup.addListener(onReady);
chrome.runtime.onInstalled.addListener(onReady);
chrome.alarms.onAlarm.addListener(a=>{if(a.name==='reconnect')connectMac()});
connectMac();
restoreOpen().catch(() => {});
