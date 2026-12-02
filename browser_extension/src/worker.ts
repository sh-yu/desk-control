const deskNativeName = 'local.deskcontrol.music';
const deskTabs = new Map<number, {track: SongState; seen: number; playingAt: number}>();
const searchGroups = new Map<number, Set<number>>();
let deskPort: chrome.runtime.Port | undefined;
let deskReconnectAt = 0;

function currentDeskTab() {
  const now = Date.now();
  for (const [id, tab] of deskTabs) {
    if (now - tab.seen > 5400) deskTabs.delete(id);
  }
  return [...deskTabs.entries()].sort((a, b) =>
    Number(b[1].track.playing) - Number(a[1].track.playing) ||
    b[1].playingAt - a[1].playingAt || b[1].seen - a[1].seen)[0];
}

function tryNative() {
  if (deskPort || Date.now() < deskReconnectAt || deskTabs.size === 0) return;
  try {
    const port = chrome.runtime.connectNative(deskNativeName);
    deskPort = port;
    port.onDisconnect.addListener(() => {
      void chrome.runtime.lastError;
      if (deskPort === port) deskPort = undefined;
      deskReconnectAt = Date.now() + 3500;
    });
    port.onMessage.addListener((message) => void dispatchDeskCommand(port, message));
  } catch {
    deskReconnectAt = Date.now() + 3500;
  }
}

function publishDeskTab() {
  const current = currentDeskTab();
  tryNative();
  try {
    deskPort?.postMessage({kind: 'state', track: current?.[1].track ?? null});
  } catch {
    deskPort = undefined;
    deskReconnectAt = Date.now() + 3500;
  }
}

function pauseRelatedPlayers(id: number) {
  for (const other of searchGroups.get(id) ?? []) {
    if (other !== id) void chrome.tabs.sendMessage(other, {kind: 'command', command: 'pause'}).catch(() => {});
  }
}

async function dispatchDeskCommand(port: chrome.runtime.Port, message: {
  kind?: string; requestId?: string; command?: string; value?: unknown; argument?: unknown;
}) {
  if (message.kind !== 'command' || !message.requestId || !message.command) return;
  const pick = currentDeskTab();
  let ok = false;
  try {
    if (pick && pick[1].track.controls.includes(message.command)) {
      const [id] = pick;
      if (message.command === 'search') {
        const query = typeof message.argument === 'string' ? message.argument.trim() : '';
        if (query && query.length <= 160) {
          const target = new URL('https://music.youtube.com/search');
          target.searchParams.set('q', query);
          const player = await chrome.tabs.get(id);
          const results = await chrome.tabs.create({
            windowId: player.windowId, openerTabId: id, active: true, url: target.href,
          });
          if (results.id != null) {
            const group = searchGroups.get(id) ?? new Set([id]);
            group.add(results.id);
            searchGroups.set(id, group);
            searchGroups.set(results.id, group);
          }
          ok = true;
        }
      } else if (message.command === 'focus') {
        const tab = await chrome.tabs.update(id, {active: true});
        if (tab?.windowId != null) await chrome.windows.update(tab.windowId, {focused: true});
        ok = true;
      } else {
        const reply = await chrome.tabs.sendMessage(id, message);
        ok = reply?.ok === true;
      }
    }
  } catch {
    ok = false;
  }
  try { port.postMessage({requestId: message.requestId, ok}); } catch { /* Host went away. */ }
}

chrome.runtime.onMessage.addListener((message, sender, respond) => {
  const id = sender.tab?.id;
  if (id == null || sender.frameId !== 0 || !sender.url?.startsWith('https://music.youtube.com/')) return;
  if (message?.kind === 'playback-started') {
    pauseRelatedPlayers(id);
    respond({ok: true});
    return;
  }
  if (message?.kind !== 'state') return;
  const track = message.track as SongState | null;
  const now = Date.now();
  if (track) {
    const previous = deskTabs.get(id);
    const started = track.playing && !previous?.track.playing;
    const playingAt = started ? now : previous?.playingAt ?? 0;
    deskTabs.set(id, {track, seen: now, playingAt});
    if (started) pauseRelatedPlayers(id);
  } else {
    deskTabs.delete(id);
  }
  publishDeskTab();
  respond({ok: true});
});

chrome.tabs.onRemoved.addListener((id) => {
  searchGroups.get(id)?.delete(id);
  searchGroups.delete(id);
  if (deskTabs.delete(id)) publishDeskTab();
});
