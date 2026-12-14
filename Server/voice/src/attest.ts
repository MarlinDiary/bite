import { bytesField, decodeCbor, field } from "./cbor.ts";
import { type Certificate, certificate, child, element, oids, rawSignature, tags } from "./der.ts";

/**
 * App Attest, Apple's word that a request comes from Bite as it was signed and shipped, on a real
 * device: once, an attestation that a key in the device's Secure Enclave was made by Bite, and
 * then, with each request, an assertion signed by that key. The relay's token, inside every copy
 * of the app, can't say as much once the app's on the App Store (user, 2026-12-14). Checked as
 * Apple's "Validating apps that connect to your server" says.
 */

/** Bite's App ID: the team, then the bundle. */
export const appId = "33G9D6C5H4.com.chenyeni.bite";

/** Apple App Attestation Root CA, from apple.com/certificateauthority (SHA-256 1CB9823B…62 42C932). */
export const appleRoot = bytes(
  "MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYwJAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwKQXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNaFw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlvbiBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9ybmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdhNbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9auYen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijVoyFraWVIyd/dganmrduC1bmTBGwD",
);

/** Builds made by Xcode attest in Apple's development environment, those from the App Store in production. */
export type Environment = "development" | "production";

export interface Attested {
  /** The key's SubjectPublicKeyInfo, kept to check the assertions it signs. */
  publicKey: Uint8Array;
  environment: Environment;
}

/** A request that isn't from Bite as shipped, or not as it said. */
export class Untrusted extends Error {}

/** The extension in the key's certificate holding the nonce it was attested for. */
const nonceExtension = "1.2.840.113635.100.8.2";

/**
 * Checks that `attestation`, made for `challenge`, is Apple's word that `keyId`, the SHA-256 of
 * its public key, is a key Bite (`appId`) made in a device's Secure Enclave: the certificates
 * chain to Apple's `root`, the key's is for this challenge and these authenticator data, which
 * name Bite, count nothing yet, say which environment, and name the key.
 */
export async function verifyAttestation(input: {
  attestation: Uint8Array;
  challenge: Uint8Array;
  keyId: Uint8Array;
  appId: string;
  root: Uint8Array;
  now: number;
}): Promise<Attested> {
  const object = decodeCbor(input.attestation);
  if (field(object, "fmt") !== "apple-appattest") throw new Untrusted("Not an App Attest attestation");
  const statement = field(object, "attStmt");
  const chain = field(statement, "x5c");
  if (!Array.isArray(chain) || chain.length !== 2 || !chain.every((item) => item instanceof Uint8Array)) {
    throw new Untrusted("Not the two certificates App Attest sends");
  }
  const [leaf, intermediate] = (chain as Uint8Array[]).map(read);
  const root = read(input.root);
  for (const [subject, issuer] of [
    [intermediate, root],
    [leaf, intermediate],
  ] as const) {
    if (!same(subject.issuer, issuer.subject)) throw new Untrusted("A certificate not issued by the next");
    if (input.now < subject.notBefore || input.now > subject.notAfter) throw new Untrusted("A certificate out of date");
    if (!(await signedBy(subject, issuer))) throw new Untrusted("A certificate not signed by its issuer");
  }

  const authData = bytesField(object, "authData");
  const nonce = await sha256(join(authData, await sha256(input.challenge)));
  const extension = leaf.extensions.get(nonceExtension);
  if (!extension) throw new Untrusted("No nonce in the key's certificate");
  const certified = child(child(element(extension), 0, 0xa1), 0, tags.octetString).value;
  if (!same(certified, nonce)) throw new Untrusted("The key was attested for something else");

  if (leaf.curve !== oids.p256 || !same(await sha256(leaf.publicKey), input.keyId)) throw new Untrusted("Not the key named");
  const data = authenticatorData(authData);
  if (!same(data.rpIdHash, await sha256(new TextEncoder().encode(input.appId)))) throw new Untrusted("Not Bite's key");
  if (data.counter !== 0) throw new Untrusted("A key used before it was attested");
  if (authData.length < 55) throw new Untrusted("Authenticator data too short");
  const aaguid = new TextDecoder().decode(authData.subarray(37, 53));
  const environment: Environment | undefined =
    aaguid === "appattestdevelop" ? "development" : aaguid === "appattest\0\0\0\0\0\0\0" ? "production" : undefined;
  if (!environment) throw new Untrusted("Not App Attest's environment");
  const idLength = (authData[53] << 8) | authData[54];
  if (!same(authData.subarray(55, 55 + idLength), input.keyId)) throw new Untrusted("The data name another key");
  return { publicKey: leaf.spki, environment };
}

/**
 * Checks that `assertion` is the attested key's signature of `clientData`, the request as it was
 * sent, made by Bite after the last one checked, which counted `counter`: what's returned is its
 * own count, which the next must pass.
 */
export async function verifyAssertion(input: {
  assertion: Uint8Array;
  clientData: Uint8Array;
  publicKey: Uint8Array;
  appId: string;
  counter: number;
}): Promise<number> {
  const object = decodeCbor(input.assertion);
  const signature = bytesField(object, "signature");
  const authData = bytesField(object, "authenticatorData");
  const nonce = await sha256(join(authData, await sha256(input.clientData)));
  const key = await crypto.subtle.importKey("spki", input.publicKey, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  if (!(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, rawSignature(signature, 32), nonce))) {
    throw new Untrusted("Not signed by the key");
  }
  const data = authenticatorData(authData);
  if (!same(data.rpIdHash, await sha256(new TextEncoder().encode(input.appId)))) throw new Untrusted("Not Bite's key");
  if (data.counter <= input.counter) throw new Untrusted("An assertion used before");
  return data.counter;
}

function read(der: Uint8Array): Certificate {
  try {
    return certificate(der);
  } catch {
    throw new Untrusted("A certificate that isn't read");
  }
}

/** Whether `certificate` is signed by `issuer`'s key. */
async function signedBy(certificate: Certificate, issuer: Certificate): Promise<boolean> {
  const hash = { [oids.ecdsaWithSHA256]: "SHA-256", [oids.ecdsaWithSHA384]: "SHA-384" }[certificate.signatureAlgorithm];
  const curve = { [oids.p256]: { name: "P-256", size: 32 }, [oids.p384]: { name: "P-384", size: 48 } }[issuer.curve];
  if (!hash || !curve) throw new Untrusted("A signature that isn't checked");
  const key = await crypto.subtle.importKey("spki", issuer.spki, { name: "ECDSA", namedCurve: curve.name }, false, ["verify"]);
  return crypto.subtle.verify({ name: "ECDSA", hash }, key, rawSignature(certificate.signature, curve.size), certificate.signed);
}

/** The relying party (the App ID's SHA-256), the flags and the count at the start of authenticator data. */
function authenticatorData(data: Uint8Array): { rpIdHash: Uint8Array; counter: number } {
  if (data.length < 37) throw new Untrusted("Authenticator data too short");
  const counter = new DataView(data.buffer, data.byteOffset + 33, 4).getUint32(0);
  return { rpIdHash: data.subarray(0, 32), counter };
}

export async function sha256(data: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", data));
}

export function join(...parts: Uint8Array[]): Uint8Array {
  const whole = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
  let offset = 0;
  for (const part of parts) {
    whole.set(part, offset);
    offset += part.length;
  }
  return whole;
}

/** Whether two byte strings are the same, taking as long whichever byte differs. */
export function same(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let index = 0; index < a.length; index++) difference |= a[index] ^ b[index];
  return difference === 0;
}

export function bytes(base64: string): Uint8Array {
  return Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
}

export function base64(data: Uint8Array): string {
  let text = "";
  for (const byte of data) text += String.fromCharCode(byte);
  return btoa(text);
}
