// Chrome serializes this function alone into each permitted frame's isolated world.
function mixMedia(volume) {
  const empty = { count: 0, playing: 0 };
  if (!Number.isFinite(volume) || volume < 0 || volume > 100) return empty;
  const key = Symbol.for('tab-volume.media.v1');
  if (globalThis[key]) return globalThis[key](volume);

  let gain = volume / 100;
  const players = new Map();
  const roots = new Map();
  const events = ['play', 'playing', 'loadstart', 'volumechange'];
  const attached = node => node.isConnected && node.ownerDocument === document;

  function update(el, manual = false) {
    try {
      const level = el.volume;
      if (!Number.isFinite(level) || level < 0 || level > 1) return;
      let state = players.get(el);
      if (!state) {
        state = { base: level, applied: level, since: 0, changes: 0 };
        players.set(el, state);
      }
      if (manual) state.changes = 0;
      if (level !== state.applied) {
        // Some players round our volumechange to an integer percent.
        if (Math.round(state.applied * 100) / 100 !== level) state.base = level;
        state.applied = level;
        if (!manual) {
          const now = performance.now();
          if (now - state.since > 500) {
            state.since = now;
            state.changes = 0;
          }
          // A player forcibly resetting its level must not create an event loop.
          state.changes++;
        }
      }
      if (!manual && state.changes > 5) return;
      const next = state.base * gain;
      if (level === next || (!manual && level === Math.round(next * 100) / 100)) return;
      state.applied = next;
      el.volume = next;
    } catch {
      // One unsupported player must not prevent the other players from working.
      players.delete(el);
    }
  }

  function handle(event) {
    const el = event.target;
    if (el instanceof HTMLMediaElement && attached(el)) update(el);
  }

  function unwatch(root) {
    roots.get(root).disconnect();
    for (const name of events) root.removeEventListener(name, handle, true);
    roots.delete(root);
  }

  function mutations(records) {
    const added = new Set();
    let removed = false;
    for (const record of records) {
      if (record.removedNodes.length) removed = true;
      for (const node of record.addedNodes) {
        if (node.nodeType === 1 && attached(node)) added.add(node);
      }
    }
    if (removed) {
      for (const root of roots.keys()) {
        if (root.host && !attached(root.host)) unwatch(root);
      }
      for (const [el, state] of players) {
        if (attached(el)) continue;
        try {
          if (el.volume === state.applied) el.volume = state.base;
        } catch {}
        players.delete(el);
      }
    }
    // Only scan newly attached subtrees, never the entire page on each mutation.
    for (const node of added) {
      let parent = node.parentNode;
      while (parent && !added.has(parent)) parent = parent.parentNode;
      if (!parent) scan(node);
    }
  }

  function inspect(node) {
    if (node instanceof HTMLMediaElement) update(node, true);
    if (node.shadowRoot) watch(node.shadowRoot);
  }

  function scan(node) {
    if (node.nodeType === 1) inspect(node);
    for (const child of node.querySelectorAll('*')) inspect(child);
  }

  function watch(root) {
    if (roots.has(root)) return;
    if (gain !== 1) {
      const observer = new MutationObserver(mutations);
      observer.observe(root, { childList: true, subtree: true });
      for (const name of events) root.addEventListener(name, handle, true);
      roots.set(root, observer);
    }
    scan(root);
  }

  function summary() {
    let playing = 0;
    for (const [el, state] of players) {
      if (!el.paused && !el.ended && !el.muted && state.base > 0) playing++;
    }
    return { count: players.size, playing };
  }

  watch(document);
  if (gain !== 1) {
    globalThis[key] = percent => {
      gain = percent / 100;
      if (gain === 1) {
        for (const root of roots.keys()) unwatch(root);
        delete globalThis[key];
      }
      for (const el of players.keys()) update(el, true);
      return summary();
    };
  }
  return summary();
}
