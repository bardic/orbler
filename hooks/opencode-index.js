// OpenCode server entrypoint for orbler's plugin directory
// (installed as plugins/orbler/index.js). The shared implementation lives in
// opencode-state.js, which is installed beside this file.
import { OrblerServerPlugin, serverSetup } from "./opencode-state.js";

export default {
  id: "orbler.opencode",
  // V2 loads setup; V1-compatible loaders use the legacy server factory.
  setup: serverSetup,
  server: OrblerServerPlugin,
};
