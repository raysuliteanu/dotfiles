import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  pi.registerCommand("rename", {
    description: "Set session display name",
    handler: async (args, ctx) => {
      const name = args.trim();
      if (!name) {
        const current = pi.getSessionName();
        ctx.ui.notify(current ? `Session name: ${current}` : "Usage: /rename <name>");
        return;
      }
      pi.setSessionName(name);
      ctx.ui.notify(`Session name: ${pi.getSessionName()}`);
    },
  });
}
