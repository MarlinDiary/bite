import { join, same } from "./attest.ts";

/**
 * Challenges to attest a key for, kept nowhere: a random part, when it was made, and the relay's
 * signature of both with `secret`, so any challenge it made in the last 5 minutes can be told
 * from one it didn't.
 */
export async function makeChallenge(secret: string, now: number): Promise<Uint8Array> {
  const made = new Uint8Array(24);
  crypto.getRandomValues(made.subarray(0, 16));
  new DataView(made.buffer).setBigUint64(16, BigInt(now));
  return join(made, (await signature(secret, made)).subarray(0, 16));
}

/** Whether the relay made `challenge` with `secret`, in the 5 minutes before `now`. */
export async function isChallenge(secret: string, challenge: Uint8Array, now: number): Promise<boolean> {
  if (challenge.length !== 40) return false;
  const made = challenge.subarray(0, 24);
  if (!same((await signature(secret, made)).subarray(0, 16), challenge.subarray(24))) return false;
  const age = now - Number(new DataView(made.buffer, made.byteOffset + 16, 8).getBigUint64(0));
  return age < 5 * 60 * 1000 && age > -60 * 1000;
}

async function signature(secret: string, data: Uint8Array): Promise<Uint8Array> {
  const raw = new TextEncoder().encode(`bite-voice attest challenge ${secret}`);
  const key = await crypto.subtle.importKey("raw", raw, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", key, data));
}
