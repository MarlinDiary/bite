/**
 * Enough CBOR (RFC 8949) to read what App Attest sends: maps, arrays, byte and text strings,
 * integers and the simple values, with definite lengths only, as Apple writes them. Anything else,
 * or anything that runs past its end, throws.
 */
export type Cbor = number | Uint8Array | string | boolean | null | undefined | Cbor[] | Map<Cbor, Cbor>;

/** How deep arrays and maps may nest: App Attest's go two deep. */
const deepest = 8;

export function decodeCbor(bytes: Uint8Array): Cbor {
  const reader = { bytes, offset: 0 };
  const value = read(reader, 0);
  if (reader.offset !== bytes.length) throw new Error("CBOR: bytes after the value");
  return value;
}

/** The value under `key` in a decoded map, which must be one. */
export function field(map: Cbor, key: string): Cbor {
  if (!(map instanceof Map)) throw new Error("CBOR: not a map");
  return map.get(key);
}

export function bytesField(map: Cbor, key: string): Uint8Array {
  const value = field(map, key);
  if (!(value instanceof Uint8Array)) throw new Error(`CBOR: ${key} isn't bytes`);
  return value;
}

interface Reader {
  bytes: Uint8Array;
  offset: number;
}

function read(reader: Reader, depth: number): Cbor {
  if (depth > deepest) throw new Error("CBOR: nested too deep");
  const initial = take(reader, 1)[0];
  const major = initial >> 5;
  const info = initial & 0x1f;
  switch (major) {
    case 0:
      return argument(reader, info);
    case 1:
      return -1 - argument(reader, info);
    case 2:
      return take(reader, argument(reader, info));
    case 3:
      return new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(take(reader, argument(reader, info)));
    case 4: {
      const count = argument(reader, info);
      const array: Cbor[] = [];
      for (let index = 0; index < count; index++) array.push(read(reader, depth + 1));
      return array;
    }
    case 5: {
      const count = argument(reader, info);
      const map = new Map<Cbor, Cbor>();
      for (let index = 0; index < count; index++) {
        const key = read(reader, depth + 1);
        map.set(key, read(reader, depth + 1));
      }
      return map;
    }
    case 6:
      // A tag says how to take what follows; nothing App Attest sends is tagged, so it's read as is.
      argument(reader, info);
      return read(reader, depth + 1);
    default:
      switch (info) {
        case 20:
          return false;
        case 21:
          return true;
        case 22:
          return null;
        case 23:
          return undefined;
        default:
          throw new Error("CBOR: a simple value or float that isn't read");
      }
  }
}

/** The number after an initial byte: a count, a length or an integer's value. */
function argument(reader: Reader, info: number): number {
  if (info < 24) return info;
  const size = { 24: 1, 25: 2, 26: 4, 27: 8 }[info];
  if (size === undefined) throw new Error("CBOR: indefinite lengths aren't read");
  let value = 0;
  for (const byte of take(reader, size)) value = value * 256 + byte;
  if (!Number.isSafeInteger(value)) throw new Error("CBOR: a number too large");
  return value;
}

function take(reader: Reader, count: number): Uint8Array {
  if (count > reader.bytes.length - reader.offset) throw new Error("CBOR: runs past the end");
  const bytes = reader.bytes.subarray(reader.offset, reader.offset + count);
  reader.offset += count;
  return bytes;
}
