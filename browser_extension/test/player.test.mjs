import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

test('reports and seeks within the current song on a continuous media timeline', async () => {
  let reported;
  let receive;
  const video = {
    readyState: 4, paused: false, currentTime: 1017.493018, duration: 1048.761995,
    seekable: {length: 1, start: () => 0, end: () => video.duration},
  };
  const values = {'aria-valuemax': '230', 'aria-valuenow': '198'};
  const bar = {querySelector: selector => selector === '#progress-bar'
    ? {getAttribute: name => values[name]} : null};
  const context = vm.createContext({
    document: {
      querySelector: selector => selector === 'ytmusic-player-bar' ? bar : video,
      addEventListener() {},
    },
    navigator: {mediaSession: {metadata: {title: 'Test song'}}},
    setInterval() {},
    chrome: {runtime: {
      id: 'test',
      onMessage: {addListener(listener) { receive = listener; }},
      async sendMessage(message) { reported = message.track; },
    }},
  });
  vm.runInContext(await readFile(new URL('../dist/player.js', import.meta.url), 'utf8'), context);
  assert.equal(reported.duration, 230);
  assert.equal(reported.position, 198);
  assert.ok(reported.controls.includes('seek'));

  const seek = value => new Promise(resolve => receive({kind: 'command', command: 'seek', value},
    {id: 'test'}, reply => resolve(reply.ok)));
  assert.equal(await seek(60), true);
  assert.ok(Math.abs(video.currentTime - 878.761995) < 0.000001);
  assert.equal(await seek(231), false);

  video.currentTime = 300;
  assert.equal(await seek(60), false);
  assert.equal(reported.duration, 230);
  assert.ok(!reported.controls.includes('seek'));

  video.duration = 229;
  assert.equal(await seek(60), true);
  assert.equal(video.currentTime, 60);
  assert.equal(await seek(230), true);
  assert.equal(video.currentTime, 229);
});
