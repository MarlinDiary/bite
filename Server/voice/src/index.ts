import Anthropic from "@anthropic-ai/sdk";
import { appId, appleRoot, base64, bytes, same, Untrusted, verifyAttestation } from "./attest.ts";
import { isChallenge, makeChallenge } from "./challenge.ts";
import { sonioxKey } from "./device.ts";
import type { Env } from "./env.ts";
import { written } from "./written.ts";

export { Device } from "./device.ts";

const model = "claude-sonnet-5-5";

/**
 * How what was said into a page is tidied: one person speaking is tidied into what they meant to
 * write, in the page's own kind of lines; several, a conversation, are only cleaned up, everything
 * said kept as said, not made into meeting notes (user, 2026-11-01).
 */
const prompts = {
  one: `You turn what someone said into a note into the text they meant to write there.

You're given the note as it was before they spoke, in <page>, and what they said, in <said>: a speech-to-text transcript, written into the note as they spoke, which they may have corrected or added to by typing.

- Write what they meant: drop fillers (嗯, 那个, 就是, um, like), false starts and repetition, and apply their corrections ("三点，不对，四点" becomes 四点), dropping whatever they took back.
- Keep their words and languages as said: Chinese with English words in it stays that way. Don't translate, summarize or add anything, unless they ask.
- Fix words the transcript misheard, often for others that sound the same (同音字, as 交水费 heard as 胶水费), from what makes sense said aloud and from names and terms in the note. Leave a word as it is if you can't tell what was meant.
- Fit the note: write in its kind of lines and its style. Things to do, added to a to-do list, are to-dos; items added to a list are items of it. Otherwise write sentences in paragraphs, punctuated as the language is written: full-width marks (，。？！：) in Chinese.
- If they say how to lay it out ("列成清单", "写成待办", "make this a list", "翻译成英文"), do it, and leave the instruction out.
- Write Markdown as the note does: "# " headings, "- " bullets, "1. " numbered items, "- [ ] " to-dos, "> " quotes, **bold**. Every line is a paragraph or item of its own: leave no blank lines between them, unless the note does.
- Output only the text that goes in place of <said>: nothing from the note before it, and no comment.`,
  several: `You clean up a conversation written into a note as it was said: several people speaking, written down by speech-to-text as they spoke, maybe corrected or added to by typing.

You're given the note as it was before, in <page>, and the conversation, in <said>.

- Fix words the transcript misheard, often for others that sound the same (同音字, as 交水费 heard as 胶水费), from what makes sense said aloud and from names and terms in the note, and typos. Leave a word as it is if you can't tell what was meant.
- Add punctuation as the language is written, full-width marks (，。？！：) in Chinese, and break it into paragraphs where the speaker changes or the subject does: a line each, with no blank lines between them, unless the note has them.
- Keep everything that was said, in the words and languages it was said in. Don't summarize, translate, reorder or add anything, and don't make it into notes.
- Output only the cleaned-up text that goes in place of <said>: nothing from the note before it, and no comment.`,
} as const;

/**
 * Bite's way in: once, an attestation of a key in the device's Secure Enclave, for a challenge
 * from here (`/v1/attest/challenge`, `/v1/attest`); then each request signed by that key, its
 * assertion in `X-Bite-Assertion` and the key's ID in `X-Bite-Key`, over the request's body,
 * which says when it was sent (see `Device`). A Soniox key comes for what's left of the device's
 * hour (`/v1/soniox-key`), and the app says how long each recording ran (`/v1/usage`).
 */
export default {
  async fetch(request, env): Promise<Response> {
    if (request.method !== "POST") return new Response("Not found", { status: 404 });
    switch (new URL(request.url).pathname) {
      case "/v1/attest/challenge":
        return Response.json({ challenge: base64(await makeChallenge(env.APP_TOKEN, Date.now())) });
      case "/v1/attest":
        return attest(request, env);
      case "/v1/soniox-key":
        return mint(request, env);
      case "/v1/usage":
        return usage(request, env);
      case "/v1/tidy":
        return tidy(request, env);
      default:
        return new Response("Not found", { status: 404 });
    }
  },
} satisfies ExportedHandler<Env>;

/** Whether the request carries the developer's token, compared in constant time (see `Env.APP_TOKEN`). */
function isDeveloper(request: Request, env: Env): boolean {
  const header = request.headers.get("Authorization") ?? "";
  if (!header.startsWith("Bearer ") || !env.APP_TOKEN) return false;
  return same(new TextEncoder().encode(header.slice("Bearer ".length)), new TextEncoder().encode(env.APP_TOKEN));
}

/** A request signed by a device's key: the key's ID, its assertion, and the body it signed. */
interface Signed {
  device: DurableObjectStub<import("./device.ts").Device>;
  assertion: Uint8Array;
  body: Uint8Array;
}

async function signed(request: Request, env: Env): Promise<Signed | null> {
  const keyId = request.headers.get("X-Bite-Key") ?? "";
  const assertion = request.headers.get("X-Bite-Assertion") ?? "";
  try {
    const id = bytes(keyId);
    if (id.length !== 32 || assertion.length === 0) return null;
    return {
      device: env.DEVICES.get(env.DEVICES.idFromName(base64(id))),
      assertion: bytes(assertion),
      body: new Uint8Array(await request.arrayBuffer()),
    };
  } catch {
    return null;
  }
}

/** Turned away: an unknown key is attested anew by the app, anything else isn't from Bite. */
function refused(reason: string): Response {
  return Response.json({ error: reason === "unknown key" ? "unknown_key" : "untrusted" }, { status: 401 });
}

/** Keeps a key the app's just attested, for a challenge from here: `key`, `attestation` and `challenge`, Base64. */
async function attest(request: Request, env: Env): Promise<Response> {
  const body = await request.json<{ key?: string; attestation?: string; challenge?: string }>().catch(() => null);
  let keyId: Uint8Array, attestation: Uint8Array, made: Uint8Array;
  try {
    keyId = bytes(body?.key ?? "");
    attestation = bytes(body?.attestation ?? "");
    made = bytes(body?.challenge ?? "");
  } catch {
    return new Response("Unreadable", { status: 400 });
  }
  if (keyId.length !== 32 || !(await isChallenge(env.APP_TOKEN, made, Date.now()))) return refused("untrusted");
  try {
    const attested = await verifyAttestation({ attestation, challenge: made, keyId, appId, root: appleRoot, now: Date.now() });
    const device = env.DEVICES.get(env.DEVICES.idFromName(base64(keyId)));
    if (!(await device.keep(attested.publicKey, attested.environment))) return refused("untrusted");
    return new Response(null, { status: 204 });
  } catch (error) {
    if (error instanceof Untrusted) return refused("untrusted");
    return new Response("Unreadable", { status: 400 });
  }
}

/**
 * A Soniox key for a recording, for what's left of the device's hour: `api_key`, which runs out
 * at `expires_at` unless used, the recording's `session`, the `seconds` it may run, and
 * `renews_at`, when a minute's left again if it runs them all. Once the hour's used, 429, with
 * `renews_at`.
 */
async function mint(request: Request, env: Env): Promise<Response> {
  if (isDeveloper(request, env)) {
    try {
      const key = await sonioxKey(env, 18000);
      return Response.json({ api_key: key.api_key, expires_at: key.expires_at, seconds: 18000 });
    } catch (error) {
      return new Response(error instanceof Error ? error.message : "Couldn't reach Soniox", { status: 502 });
    }
  }
  const sent = await signed(request, env);
  if (!sent) return refused("untrusted");
  const minted = await sent.device.mint(sent.assertion, sent.body);
  if ("refused" in minted) return refused(minted.refused);
  if ("failed" in minted) return new Response(minted.failed, { status: 502 });
  if ("usedUp" in minted) return Response.json({ renews_at: new Date(minted.usedUp).toISOString() }, { status: 429 });
  return Response.json({
    api_key: minted.key,
    expires_at: minted.expires,
    session: minted.session,
    seconds: minted.seconds,
    renews_at: new Date(minted.renewal).toISOString(),
  });
}

/** How long recordings ran: `reports`, each a `session` and its `seconds`. */
async function usage(request: Request, env: Env): Promise<Response> {
  if (isDeveloper(request, env)) return new Response(null, { status: 204 });
  const sent = await signed(request, env);
  if (!sent) return refused("untrusted");
  const checked = await sent.device.check(sent.assertion, sent.body);
  if ("refused" in checked) return refused(checked.refused);
  return new Response(null, { status: 204 });
}

/**
 * What was said into a page, tidied by Claude, streamed back as plain text as it's written, marked
 * at the end once all of it is (see `written`). The request has what was said as it stands on the
 * page, `said`, the page before it, `page`, both Markdown, how many people spoke, `speakers`, and
 * when it was sent, `time`, signed by the device's key as the others are. Sonnet at low effort,
 * thinking only between tools, which tidying calls none of: done 0.3 s behind the fastest in a
 * test of ten dictations, for a quarter of what Opus in fast mode costs (user, 2026-11-01).
 */
async function tidy(request: Request, env: Env): Promise<Response> {
  let text: string;
  if (isDeveloper(request, env)) {
    text = await request.text();
  } else {
    const sent = await signed(request, env);
    if (!sent) return refused("untrusted");
    const checked = await sent.device.check(sent.assertion, sent.body);
    if ("refused" in checked) return refused(checked.refused);
    text = new TextDecoder().decode(sent.body);
  }
  let body: { said?: string; page?: string; speakers?: number } | null;
  try {
    body = JSON.parse(text);
  } catch {
    body = null;
  }
  const said = body?.said?.trim();
  if (!said) return new Response("Nothing to tidy", { status: 400 });
  const page = body?.page?.trim() ?? "";
  const system = (body?.speakers ?? 1) > 1 ? prompts.several : prompts.one;
  const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY });
  let events;
  try {
    events = await client.beta.messages.create({
      model,
      max_tokens: 16000,
      system,
      messages: [{ role: "user", content: `<page>\n${page}\n</page>\n<said>\n${said}\n</said>` }],
      thinking: { type: "between_tools" },
      output_config: { effort: "low" },
      fallbacks: "default",
      betas: ["server-side-fallback-2026-07-01"],
      stream: true,
    });
  } catch (error) {
    return failure(error);
  }
  return new Response(written(events), {
    headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
  });
}

function failure(error: unknown): Response {
  if (error instanceof Anthropic.RateLimitError) return new Response("Busy", { status: 429 });
  if (error instanceof Anthropic.APIError) return new Response(`Claude answered ${error.status}`, { status: 502 });
  return new Response("Couldn't reach Claude", { status: 502 });
}
