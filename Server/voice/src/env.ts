import type { Device } from "./device.ts";

export interface Env {
  /** Claude, for tidying what was said. */
  ANTHROPIC_API_KEY: string;
  /** Soniox, for the short-lived keys the app transcribes with. */
  SONIOX_API_KEY: string;
  /**
   * Lets a build in without App Attest, as Xcode's simulators can't attest: only ever on the
   * developer's own Mac, never in a build that ships. The attestation challenges are signed with it
   * too.
   */
  APP_TOKEN: string;
  /** Each device's attested key and recordings, by the key's ID. */
  DEVICES: DurableObjectNamespace<Device>;
}
