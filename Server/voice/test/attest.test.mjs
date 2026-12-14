import { test } from "node:test";
import assert from "node:assert/strict";
import { createPrivateKey, sign } from "node:crypto";
import { readFileSync } from "node:fs";
import { appId, appleRoot, bytes, join, sha256, Untrusted, verifyAssertion, verifyAttestation } from "../src/attest.ts";
import { certificate, oids } from "../src/der.ts";
import { decodeCbor } from "../src/cbor.ts";

// An attestation as Apple makes one, from a test root (see fixtures/make.sh).
const fixture = Object.fromEntries(
  Object.entries(JSON.parse(readFileSync(new URL("fixtures/attestation.json", import.meta.url)))).map(([name, value]) => [name, bytes(value)]),
);
const leafKey = createPrivateKey({ key: Buffer.from(fixture.leafKey), format: "der", type: "pkcs8" });
const now = Date.UTC(2027, 0, 1);

/** CBOR, enough for App Attest's objects: maps with text keys, arrays, byte and text strings, small integers. */
function cbor(value) {
  const head = (major, length) =>
    length < 24 ? [(major << 5) | length] : length < 256 ? [(major << 5) | 24, length] : [(major << 5) | 25, length >> 8, length & 255];
  if (value instanceof Uint8Array) return Uint8Array.from([...head(2, value.length), ...value]);
  if (typeof value === "string") {
    const text = new TextEncoder().encode(value);
    return Uint8Array.from([...head(3, text.length), ...text]);
  }
  if (typeof value === "number") return Uint8Array.from(head(0, value));
  if (Array.isArray(value)) return join(Uint8Array.from(head(4, value.length)), ...value.map(cbor));
  const entries = Object.entries(value);
  return join(Uint8Array.from(head(5, entries.length)), ...entries.flatMap(([key, item]) => [cbor(key), cbor(item)]));
}

function attestation({ authData = fixture.authData, chain = [fixture.leaf, fixture.intermediate], fmt = "apple-appattest" } = {}) {
  return cbor({ fmt, attStmt: { x5c: chain, receipt: new Uint8Array(4) }, authData });
}

const attest = (overrides = {}) =>
  verifyAttestation({
    attestation: attestation(),
    challenge: fixture.challenge,
    keyId: fixture.keyId,
    appId,
    root: fixture.root,
    now,
    ...overrides,
  });

test("Apple's root is read as the P-384 root it is", () => {
  const root = certificate(appleRoot);
  assert.equal(root.curve, oids.p384);
  assert.deepEqual(root.issuer, root.subject);
  assert.equal(new Date(root.notAfter).toISOString(), "2045-03-15T00:00:00.000Z");
});

test("an attestation for the challenge, by Bite, is taken, with the key's environment", async () => {
  const attested = await attest();
  assert.equal(attested.environment, "development");
  assert.deepEqual(attested.publicKey, certificate(fixture.leaf).spki);
});

test("one for another challenge, key, app or root isn't", async () => {
  await assert.rejects(attest({ challenge: new Uint8Array(40) }), Untrusted);
  await assert.rejects(attest({ keyId: new Uint8Array(32) }), Untrusted);
  await assert.rejects(attest({ appId: "33G9D6C5H4.com.chenyeni.other" }), Untrusted);
  await assert.rejects(attest({ root: appleRoot }), Untrusted);
});

test("nor one whose chain is short, out of order or out of date", async () => {
  await assert.rejects(attest({ attestation: attestation({ chain: [fixture.leaf] }) }), Untrusted);
  await assert.rejects(attest({ attestation: attestation({ chain: [fixture.intermediate, fixture.leaf] }) }), Untrusted);
  await assert.rejects(attest({ now: Date.UTC(2200, 0, 1) }), Untrusted);
  await assert.rejects(attest({ attestation: attestation({ fmt: "packed" }) }), Untrusted);
});

test("nor one whose authenticator data were changed after the key's certificate was made", async () => {
  // A count of one: the nonce in the certificate no longer matches.
  const counted = fixture.authData.slice();
  counted[36] = 1;
  await assert.rejects(attest({ attestation: attestation({ authData: counted }) }), Untrusted);
});

/** An assertion by the attested key over `clientData`, counting `counter`. */
async function assertion(clientData, { counter = 1, rpId = appId } = {}) {
  const authenticatorData = join(await sha256(new TextEncoder().encode(rpId)), Uint8Array.of(0x40), Uint8Array.of(0, 0, 0, counter));
  const nonce = await sha256(join(authenticatorData, await sha256(clientData)));
  const signature = new Uint8Array(sign("sha256", nonce, leafKey));
  return cbor({ signature, authenticatorData });
}

const assert_ = async (clientData, made, counter = 0) =>
  verifyAssertion({ assertion: made, clientData, publicKey: certificate(fixture.leaf).spki, appId, counter });

test("a request signed by the key is taken, and its count returned", async () => {
  const clientData = new TextEncoder().encode(JSON.stringify({ time: 1, reports: [] }));
  assert.equal(await assert_(clientData, await assertion(clientData, { counter: 3 }), 2), 3);
});

test("one used before, changed after signing, or signed for another app isn't", async () => {
  const clientData = new TextEncoder().encode(JSON.stringify({ time: 1 }));
  const made = await assertion(clientData, { counter: 3 });
  await assert.rejects(assert_(clientData, made, 3), Untrusted);
  await assert.rejects(assert_(new TextEncoder().encode(JSON.stringify({ time: 2 })), made, 0), Untrusted);
  await assert.rejects(assert_(clientData, await assertion(clientData, { rpId: "33G9D6C5H4.com.other" })), Untrusted);
});

test("CBOR that runs short, goes on, or nests without end isn't read", () => {
  assert.throws(() => decodeCbor(Uint8Array.of(0x42, 1)));
  assert.throws(() => decodeCbor(Uint8Array.of(0x01, 0x01)));
  assert.throws(() => decodeCbor(Uint8Array.of(0x5f)));
  assert.throws(() => decodeCbor(new Uint8Array(20).fill(0x81)));
  assert.deepEqual(decodeCbor(cbor({ a: [1, "b", Uint8Array.of(2)] })), new Map([["a", [1, "b", Uint8Array.of(2)]]]));
});
