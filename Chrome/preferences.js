'use strict';

// Tab IDs expire. Identify a page by its address digest and position among
// duplicates. Only explicit settings go to disk, never URLs or titles.
const preferences = (() => {
  const local = chrome.storage.local;
  const storageKey = 'levels.v1';
  const limit = 512;
  const loaded = (async () => {
    await local.setAccessLevel({accessLevel:'TRUSTED_CONTEXTS'});
    const record = (await local.get(storageKey))[storageKey] || {};
    return {pages:record.pages || {}, legacy:record.legacy || {}, imported:!!record.imported};
  })();
  const hash = async value => {
    const bytes = new TextEncoder().encode(value);
    const result = new Uint8Array(await crypto.subtle.digest('SHA-256',bytes));
    return [...result].map(n => n.toString(16).padStart(2,'0')).join('');
  };
  const before = (a,b) => a.windowId < b.windowId ||
    (a.windowId === b.windowId && (a.index ?? a.id) < (b.index ?? b.id));
  const oldTitle = t => (t.title || new URL(t.url).hostname).slice(0,220);
  const oldKey = t => hash(originOf(t)+'\0'+oldTitle(t));
  const valid = r => r && Number.isInteger(r.volume) && r.volume > 0 && r.volume <= 100 &&
    typeof r.muted === 'boolean' && Number.isInteger(r.balance) && Math.abs(r.balance) <= 100;
  async function page(t, tabs) {
    const list = tabs || await chrome.tabs.query({});
    const slot = list.filter(x => isWeb(x) && x.url === t.url && before(x,t)).length;
    return (await hash(t.url))+'.'+slot;
  }
  async function commit(record) {
    const keys = Object.keys(record.pages);
    for (const id of keys.slice(0, Math.max(0,keys.length-limit))) delete record.pages[id];
    await local.set({[storageKey]:record});
  }
  // Serialize modifications across tabs without blocking the audio engine.
  function remember(t,s) {
    return serial('preferences',async () => {
      const record = await loaded;
      const id = s?.page || await page(t);
      if (Object.keys(record.legacy).length) delete record.legacy[await oldKey(t)];
      delete record.pages[id];
      if (s) {
        const entry = {volume:s.volume,muted:!!s.muted && !s.group,balance:s.balance || 0};
        if (entry.volume !== 100 || entry.muted || entry.balance) record.pages[id] = entry;
      }
      await commit(record);
    });
  }
  async function find(t,tabs) {
    const record = await loaded;
    if (!Object.keys(record.pages).length && !Object.keys(record.legacy).length) return;
    const list = tabs || await chrome.tabs.query({});
    const id = await page(t,list);
    if (valid(record.pages[id])) return {...record.pages[id],page:id};
    if (!Object.keys(record.legacy).length) return;
    const old = await oldKey(t);
    if (!valid(record.legacy[old])) return;
    const same = list.filter(x => isWeb(x) && originOf(x) === originOf(t) && oldTitle(x) === oldTitle(t));
    if (same.length !== 1) return;
    return serial('preferences',async () => {
      const entry = record.legacy[old];
      if (!entry || record.pages[id]) return;
      record.pages[id] = entry;
      delete record.legacy[old];
      await commit(record);
      return {...entry,page:id};
    });
  }
  function importLevels(values) {
    return serial('preferences',async () => {
      const record = await loaded;
      if (!record.imported) {
        record.imported = true;
        for (const [id,r] of Object.entries(values || {}).slice(0,limit)) {
          if (/^[a-f0-9]{64}$/.test(id) && valid(r)) {
            record.legacy[id] = {volume:r.volume, muted:r.muted, balance:r.balance};
          }
        }
      }
      await commit(record);
    });
  }
  function clear() {
    return serial('preferences',async () => {
      const record = await loaded;
      record.pages = {};
      record.legacy = {};
      record.imported = true;
      await commit(record);
    });
  }
  return {page,find,remember,clear,importLevels};
})();
