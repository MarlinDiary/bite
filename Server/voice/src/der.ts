/**
 * Enough DER (X.690) and X.509 (RFC 5280) to check App Attest's certificates: elements read with
 * their bytes, and a certificate's signed part, signature, names, dates, key and extensions.
 */
export interface Element {
  tag: number;
  /** The whole element, tag and length included. */
  bytes: Uint8Array;
  /** What it holds. */
  value: Uint8Array;
}

export const tags = {
  integer: 0x02,
  bitString: 0x03,
  octetString: 0x04,
  oid: 0x06,
  utcTime: 0x17,
  generalizedTime: 0x18,
  sequence: 0x30,
} as const;

/** The element at the start of `bytes`. */
export function element(bytes: Uint8Array): Element {
  if (bytes.length < 2) throw new Error("DER: too short");
  const tag = bytes[0];
  if ((tag & 0x1f) === 0x1f) throw new Error("DER: long tags aren't read");
  let length = bytes[1];
  let header = 2;
  if (length & 0x80) {
    const size = length & 0x7f;
    if (size === 0 || size > 3) throw new Error("DER: a length that isn't read");
    if (bytes.length < 2 + size) throw new Error("DER: runs past the end");
    length = 0;
    for (const byte of bytes.subarray(2, 2 + size)) length = length * 256 + byte;
    header += size;
  }
  if (length > bytes.length - header) throw new Error("DER: runs past the end");
  return { tag, bytes: bytes.subarray(0, header + length), value: bytes.subarray(header, header + length) };
}

/** The elements a constructed element holds, in order. */
export function children(parent: Element): Element[] {
  const list: Element[] = [];
  let rest = parent.value;
  while (rest.length > 0) {
    const child = element(rest);
    list.push(child);
    rest = rest.subarray(child.bytes.length);
  }
  return list;
}

/** `parent`'s child at `index`, which must have `tag`. */
export function child(parent: Element, index: number, tag?: number): Element {
  const found = children(parent)[index];
  if (!found || (tag !== undefined && found.tag !== tag)) throw new Error("DER: not the element expected");
  return found;
}

/** An object identifier, dotted, as "1.2.840.10045.4.3.2". */
export function oid(node: Element): string {
  if (node.tag !== tags.oid || node.value.length === 0) throw new Error("DER: not an OID");
  const parts: number[] = [];
  let value = 0;
  for (const byte of node.value) {
    value = value * 128 + (byte & 0x7f);
    if (byte & 0x80) continue;
    if (parts.length === 0) parts.push(Math.min(Math.floor(value / 40), 2), value - Math.min(Math.floor(value / 40), 2) * 40);
    else parts.push(value);
    value = 0;
  }
  return parts.join(".");
}

export const oids = {
  ecPublicKey: "1.2.840.10045.2.1",
  p256: "1.2.840.10045.3.1.7",
  p384: "1.3.132.0.34",
  ecdsaWithSHA256: "1.2.840.10045.4.3.2",
  ecdsaWithSHA384: "1.2.840.10045.4.3.3",
} as const;

export interface Certificate {
  /** The part that's signed. */
  signed: Uint8Array;
  signatureAlgorithm: string;
  /** The signature, DER, as ECDSA's (r, s). */
  signature: Uint8Array;
  issuer: Uint8Array;
  subject: Uint8Array;
  notBefore: number;
  notAfter: number;
  /** SubjectPublicKeyInfo, whole, as WebCrypto imports it. */
  spki: Uint8Array;
  curve: string;
  /** The key itself: an EC point, 04 then x and y. */
  publicKey: Uint8Array;
  /** Each extension's value, by OID. */
  extensions: Map<string, Uint8Array>;
}

export function certificate(bytes: Uint8Array): Certificate {
  const whole = element(bytes);
  if (whole.tag !== tags.sequence || whole.bytes.length !== bytes.length) throw new Error("X.509: not a certificate");
  const signed = child(whole, 0, tags.sequence);
  const signatureAlgorithm = oid(child(child(whole, 1, tags.sequence), 0));
  const signature = bitString(child(whole, 2, tags.bitString));
  const fields = children(signed);
  // The version, [0], comes first when it isn't 1.
  let index = fields[0]?.tag === 0xa0 ? 1 : 0;
  index += 2; // serial number, signature algorithm
  const issuer = fields[index++];
  const validity = fields[index++];
  const subject = fields[index++];
  const spki = fields[index++];
  if (!issuer || !validity || !subject || !spki || spki.tag !== tags.sequence) throw new Error("X.509: fields missing");
  const algorithm = child(spki, 0, tags.sequence);
  if (oid(child(algorithm, 0)) !== oids.ecPublicKey) throw new Error("X.509: not an EC key");
  const extensions = new Map<string, Uint8Array>();
  for (const field of fields.slice(index)) {
    if (field.tag !== 0xa3) continue;
    for (const extension of children(child(field, 0, tags.sequence))) {
      const parts = children(extension);
      const value = parts[parts.length - 1];
      if (value?.tag !== tags.octetString) throw new Error("X.509: an extension without a value");
      extensions.set(oid(parts[0]), value.value);
    }
  }
  return {
    signed: signed.bytes,
    signatureAlgorithm,
    signature,
    issuer: issuer.bytes,
    subject: subject.bytes,
    notBefore: time(child(validity, 0)),
    notAfter: time(child(validity, 1)),
    spki: spki.bytes,
    curve: oid(child(algorithm, 1)),
    publicKey: bitString(child(spki, 1, tags.bitString)),
    extensions,
  };
}

/** A BIT STRING's bits, whole bytes of them, as keys and signatures are. */
function bitString(node: Element): Uint8Array {
  if (node.value[0] !== 0) throw new Error("DER: a bit string that isn't whole bytes");
  return node.value.subarray(1);
}

/** A UTCTime or GeneralizedTime, in Zulu, as milliseconds since 1970. */
function time(node: Element): number {
  const text = new TextDecoder().decode(node.value);
  const match =
    node.tag === tags.utcTime
      ? /^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(text)
      : node.tag === tags.generalizedTime
        ? /^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(text)
        : null;
  if (!match) throw new Error("X.509: a time that isn't read");
  let year = Number(match[1]);
  if (node.tag === tags.utcTime) year += year < 50 ? 2000 : 1900;
  const [month, day, hour, minute, second] = match.slice(2).map(Number);
  return Date.UTC(year, month - 1, day, hour, minute, second);
}

/** An ECDSA signature, DER's (r, s), as WebCrypto takes it: r then s, each `size` bytes. */
export function rawSignature(der: Uint8Array, size: number): Uint8Array {
  const sequence = element(der);
  if (sequence.tag !== tags.sequence || sequence.bytes.length !== der.length) throw new Error("ECDSA: not a signature");
  const integers = children(sequence);
  if (integers.length !== 2) throw new Error("ECDSA: not a signature");
  const raw = new Uint8Array(size * 2);
  integers.forEach((integer, index) => {
    if (integer.tag !== tags.integer) throw new Error("ECDSA: not a signature");
    let value = integer.value;
    while (value.length > 1 && value[0] === 0) value = value.subarray(1);
    if (value.length > size) throw new Error("ECDSA: a number too long");
    raw.set(value, size * (index + 1) - value.length);
  });
  return raw;
}
