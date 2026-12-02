import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

test('search preserves the player and hands off when the related tab starts', async () => {
  const commands = [];
  const opened = [];
  const responses = [];
  let receive;
  let native;
  const port = {
    onDisconnect: {addListener() {}},
    onMessage: {addListener(listener) { native = listener; }},
    postMessage(message) { responses.push(message); },
  };
  const context = vm.createContext({
    URL,
    chrome: {
      runtime: {
        connectNative: () => port,
        onMessage: {addListener(listener) { receive = listener; }},
      },
      tabs: {
        get: async () => ({windowId: 2}),
        create: async tab => { opened.push(tab); return {id: 12}; },
        sendMessage: async (id, message) => { commands.push([id, message.command]); },
        onRemoved: {addListener() {}},
      },
    },
  });
  vm.runInContext(await readFile(new URL('../dist/worker.js', import.meta.url), 'utf8'), context);
  const report = (id, message) => receive(message, {
    frameId: 0, url: 'https://music.youtube.com/', tab: {id},
  }, () => {});
  report(11, {kind: 'state', track: {playing: true, controls: ['search']}});
  native({kind: 'command', requestId: 'search', command: 'search', argument: 'a & b'});
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(opened.length, 1);
  assert.equal(opened[0].openerTabId, 11);
  assert.equal(new URL(opened[0].url).searchParams.get('q'), 'a & b');
  assert.deepEqual(commands, []);
  assert.equal(responses.at(-1).ok, true);

  report(32, {kind: 'playback-started'});
  assert.deepEqual(commands, []);
  report(12, {kind: 'playback-started'});
  assert.deepEqual(commands, [[11, 'pause']]);
});
