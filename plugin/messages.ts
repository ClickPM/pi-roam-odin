// Localized user-facing strings for the Odin Remastered bridge plugin.

import { odinPlugin } from "./plugin.ts";

export const messages = odinPlugin.messages({
	en: {
		toggleEngine: "Switch to Remastered UI",
		toggleBadge: "Remastered",
	},
	de: {
		toggleEngine: "Zur Remastered-Oberfläche wechseln",
		toggleBadge: "Remastered",
	},
});
