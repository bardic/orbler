// OpenCode TUI entrypoint for orbler's plugin directory
// (installed as plugins/orbler/tui.js). The shared implementation lives in
// opencode-state.js, which is installed beside this file.
import { setup } from "./opencode-state.js";

export default {
  id: "orbler.opencode.tui",
  setup,
};
