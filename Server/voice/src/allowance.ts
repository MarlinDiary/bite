/**
 * How much voice input a device has: an hour in any 24 hours (user, 2026-12-14), as what Soniox is
 * paid for comes out of Bite's account. Each recording gets a key good for what's left, its
 * session; the app says how long it ran once it's over, and till then it's counted as running
 * since the key was made, up to what it was given, so a recording the app never reports on still
 * counts.
 */
export interface Session {
  id: string;
  /** When its key was made, in milliseconds. */
  minted: number;
  /** The seconds it was given. */
  given: number;
  /** The seconds it ran, once the app's said or a later recording has started. */
  used?: number;
}

export interface Report {
  session: string;
  seconds: number;
}

/** Seconds of voice input a device has in any `window`. */
export const daily = 3600;
export const window = 24 * 60 * 60 * 1000;
/** The fewest seconds a key is made for. */
export const least = 10;
/** How much longer than its key a recording can have run: it starts at the tap, before the key comes. */
const head = 30;

/** The seconds `session` counts for at `at`. */
export function counted(session: Session, at: number): number {
  return session.used ?? Math.min(session.given, Math.max(0, (at - session.minted) / 1000));
}

/** The seconds left at `at`. */
export function left(sessions: Session[], at: number): number {
  let used = 0;
  for (const session of sessions) {
    if (session.minted > at - window) used += counted(session, at);
  }
  return Math.max(0, daily - used);
}

/** When a minute is left again, as recordings drop out of the window. */
export function renewal(sessions: Session[], at: number): number {
  const times = sessions
    .map((session) => session.minted + window)
    .filter((time) => time > at)
    .sort((a, b) => a - b);
  for (const time of [at, ...times]) {
    if (left(sessions, time) >= 60) return time;
  }
  return at + window;
}

/** `sessions` without those out of the window, the app's reports on the rest taken in. */
export function settled(sessions: Session[], reports: Report[], at: number): Session[] {
  const kept = sessions.filter((session) => session.minted > at - window).map((session) => ({ ...session }));
  for (const report of reports) {
    const session = kept.find((candidate) => candidate.id === report.session);
    if (!session || typeof report.seconds !== "number" || !Number.isFinite(report.seconds)) continue;
    const most = Math.min(session.given + head, Math.max(0, (at - session.minted) / 1000 + head));
    session.used = Math.min(Math.max(0, report.seconds), most);
  }
  return kept;
}

/** A recording starting: those before it have stopped, so what they count for stops growing. */
export function stopped(sessions: Session[], at: number): Session[] {
  return sessions.map((session) => ({ ...session, used: counted(session, at) }));
}
