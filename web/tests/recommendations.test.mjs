import assert from 'node:assert/strict';
import test from 'node:test';
import { PlaybackEngagement } from '../src/assets/js/playback-engagement.js';

test('five actual seconds, once per episode; pauses, seeks and speed excluded', () => {
  const p = new PlaybackEngagement();
  assert.equal(p.sample(0, 0, true), false);
  assert.equal(p.sample(4, 4000, true), false);
  p.discontinuity();
  assert.equal(p.sample(80, 4100, true), false);
  assert.equal(p.sample(80, 14000, false), false);
  assert.equal(p.sample(80, 15000, true), false);
  assert.equal(p.sample(81, 16000, true), true);
  assert.equal(p.sample(82, 17000, true), false);
  const fast = new PlaybackEngagement();
  fast.sample(0, 0, true, 2);
  assert.equal(fast.sample(5, 2500, true, 2), false);
  assert.equal(fast.sample(10, 5000, true, 2), true);
  const jump = new PlaybackEngagement();
  jump.sample(0, 0, true);
  assert.equal(jump.sample(60, 1000, true), false);
  assert.equal(jump.played, 0);
});
