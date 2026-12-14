import { test } from "node:test";
import assert from "node:assert/strict";
import { daily, left, renewal, settled, stopped, window } from "../src/allowance.ts";
import { isChallenge, makeChallenge } from "../src/challenge.ts";

const hour = 60 * 60 * 1000;
const at = Date.UTC(2026, 11, 14, 12);

test("a device has an hour, less what its recordings ran", () => {
  assert.equal(left([], at), daily);
  const sessions = [
    { id: "a", minted: at - 3 * hour, given: 3600, used: 600 },
    { id: "b", minted: at - 2 * hour, given: 3000, used: 900 },
  ];
  assert.equal(left(sessions, at), daily - 1500);
});

test("one not yet reported counts as running since its key, up to what it was given", () => {
  const running = [{ id: "a", minted: at - 5 * 60 * 1000, given: 3600 }];
  assert.equal(left(running, at), daily - 300);
  assert.equal(left(running, at + 2 * hour), 0);
});

test("recordings count for 24 hours", () => {
  const sessions = [{ id: "a", minted: at - window + 1000, given: 3600, used: 3600 }];
  assert.equal(left(sessions, at), 0);
  assert.equal(left(sessions, at + 1000), daily);
  assert.equal(renewal(sessions, at), at + 1000);
});

test("the hour's back in part when enough drops out for a minute", () => {
  const sessions = [
    { id: "a", minted: at - 20 * hour, given: 3600, used: 30 },
    { id: "b", minted: at - 10 * hour, given: 3570, used: 3570 },
  ];
  // The first frees only 30 seconds; a minute's back when the second drops out.
  assert.equal(renewal(sessions, at), at + 14 * hour);
});

test("the app's report settles a recording, but not past what it was given and could have run", () => {
  const sessions = [{ id: "a", minted: at - 10 * 60 * 1000, given: 900 }];
  assert.equal(settled(sessions, [{ session: "a", seconds: 120 }], at)[0].used, 120);
  assert.equal(settled(sessions, [{ session: "a", seconds: 5000 }], at)[0].used, 630);
  assert.equal(settled(sessions, [{ session: "a", seconds: -4 }], at)[0].used, 0);
  assert.equal(settled(sessions, [{ session: "z", seconds: 1 }], at)[0].used, undefined);
  assert.equal(settled(sessions, [{ session: "a", seconds: "1" }], at)[0].used, undefined);
});

test("reports on recordings out of the window are let go, with the recordings", () => {
  const sessions = [{ id: "a", minted: at - window - 1, given: 900 }];
  assert.deepEqual(settled(sessions, [{ session: "a", seconds: 10 }], at), []);
});

test("a recording starting stops the count of those before it", () => {
  const sessions = stopped([{ id: "a", minted: at - 60 * 1000, given: 3600 }], at);
  assert.equal(sessions[0].used, 60);
  assert.equal(left(sessions, at + hour), daily - 60);
});

test("a challenge is the relay's for five minutes, and only with its secret", async () => {
  const challenge = await makeChallenge("secret", at);
  assert.equal(challenge.length, 40);
  assert.ok(await isChallenge("secret", challenge, at + 4 * 60 * 1000));
  assert.ok(!(await isChallenge("secret", challenge, at + 6 * 60 * 1000)));
  assert.ok(!(await isChallenge("other", challenge, at)));
  const changed = challenge.slice();
  changed[0] ^= 1;
  assert.ok(!(await isChallenge("secret", changed, at)));
});
