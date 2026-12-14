import { DurableObject } from "cloudflare:workers";
import { appId, base64, bytes, verifyAssertion } from "./attest.ts";
import { least, left, type Report, renewal, type Session, settled, stopped } from "./allowance.ts";
import type { Env } from "./env.ts";

/** What's kept for a device's attested key. */
interface Key {
  /** SubjectPublicKeyInfo, Base64. */
  publicKey: string;
  /** The count of the last assertion it signed. */
  counter: number;
  environment: string;
}

/** What the app sends with each request, signed by its key. */
interface ClientData {
  /** When it was sent, in seconds since 1970. */
  time?: number;
  /** How long earlier recordings ran. */
  reports?: Report[];
}

/** A request turned away: the key isn't known, or the request isn't signed by it as it should be. */
export type Refused = { refused: "unknown key" | "untrusted" };

export type Minted =
  /** A key for `seconds`; if the recording runs them all, a minute's back at `renewal`. */
  | { key: string; expires: string; session: string; seconds: number; renewal: number }
  /** The hour's used: more is left at this time, in milliseconds. */
  | { usedUp: number }
  | { failed: string }
  | Refused;

/** How far a request's time may be from the relay's. */
const skew = 10 * 60;
/** How long a device that's stopped using voice input is remembered. */
const forgotten = 180 * 24 * 60 * 60 * 1000;

/**
 * One device's attested key, and its recordings of the last 24 hours (see `allowance`): named by
 * the key's ID, and taking one request at a time, so assertions are checked in order and two
 * recordings can't both be given what's left. What goes wrong is returned, not thrown, as a
 * throw inside `blockConcurrencyWhile` resets the object.
 */
export class Device extends DurableObject<Env> {
  /** Keeps a key just attested. One already kept isn't attested again. */
  async keep(publicKey: Uint8Array, environment: string): Promise<boolean> {
    return this.ctx.blockConcurrencyWhile(async () => {
      if (await this.ctx.storage.get<Key>("key")) return false;
      await this.ctx.storage.put<Key>("key", { publicKey: base64(publicKey), counter: 0, environment });
      await this.ctx.storage.setAlarm(Date.now() + forgotten);
      return true;
    });
  }

  /** Checks a request, what it says, `clientData`, signed by the key, and takes in its reports. */
  async check(assertion: Uint8Array, clientData: Uint8Array): Promise<{ checked: true } | Refused> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const data = await this.verified(assertion, clientData);
      if ("refused" in data) return data;
      await this.save(settled(await this.sessions(), data.reports ?? [], Date.now()));
      return { checked: true };
    });
  }

  /** A Soniox key for a recording, for what's left of the device's hour, or when it's back. */
  async mint(assertion: Uint8Array, clientData: Uint8Array): Promise<Minted> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const data = await this.verified(assertion, clientData);
      if ("refused" in data) return data;
      const now = Date.now();
      const sessions = stopped(settled(await this.sessions(), data.reports ?? [], now), now);
      const seconds = Math.floor(left(sessions, now));
      if (seconds < least) {
        await this.save(sessions);
        return { usedUp: renewal(sessions, now) };
      }
      let key: { api_key: string; expires_at: string };
      try {
        key = await sonioxKey(this.env, seconds);
      } catch (error) {
        await this.save(sessions);
        return { failed: error instanceof Error ? error.message : "Couldn't reach Soniox" };
      }
      const session = crypto.randomUUID();
      const kept = [...sessions, { id: session, minted: now, given: seconds }];
      await this.save(kept);
      const end = now + seconds * 1000;
      return { key: key.api_key, expires: key.expires_at, session, seconds, renewal: renewal(stopped(kept, end), end) };
    });
  }

  async alarm(): Promise<void> {
    await this.ctx.storage.deleteAll();
  }

  /** What the request says, once it's checked as signed by the key, after the last, and sent just now. */
  private async verified(assertion: Uint8Array, clientData: Uint8Array): Promise<ClientData | Refused> {
    const key = await this.ctx.storage.get<Key>("key");
    if (!key) return { refused: "unknown key" };
    let counter: number;
    try {
      counter = await verifyAssertion({ assertion, clientData, publicKey: bytes(key.publicKey), appId, counter: key.counter });
    } catch {
      return { refused: "untrusted" };
    }
    await this.ctx.storage.put<Key>("key", { ...key, counter });
    await this.ctx.storage.setAlarm(Date.now() + forgotten);
    let data: ClientData;
    try {
      data = JSON.parse(new TextDecoder().decode(clientData)) as ClientData;
    } catch {
      return { refused: "untrusted" };
    }
    if (typeof data.time !== "number" || Math.abs(data.time - Date.now() / 1000) > skew) return { refused: "untrusted" };
    if (data.reports !== undefined && !Array.isArray(data.reports)) return { refused: "untrusted" };
    return data;
  }

  private async sessions(): Promise<Session[]> {
    return (await this.ctx.storage.get<Session[]>("sessions")) ?? [];
  }

  private async save(sessions: Session[]): Promise<void> {
    await this.ctx.storage.put("sessions", sessions);
  }
}

/**
 * A Soniox key for one live transcription: it must be used within 5 minutes, and once only, and
 * the transcription it opens runs for `seconds` at most.
 */
export async function sonioxKey(env: Env, seconds: number): Promise<{ api_key: string; expires_at: string }> {
  const response = await fetch("https://api.soniox.com/v1/auth/temporary-api-key", {
    method: "POST",
    headers: { Authorization: `Bearer ${env.SONIOX_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      usage_type: "transcribe_websocket",
      expires_in_seconds: 300,
      single_use: true,
      max_session_duration_seconds: seconds,
    }),
  });
  if (!response.ok) throw new Error(`Soniox answered ${response.status}`);
  return response.json<{ api_key: string; expires_at: string }>();
}
