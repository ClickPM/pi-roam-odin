// Remote contract for minting single-use stream tickets bound to the caller's active sign-in.

import { method, obj, Server, str } from "@earendil-works/pi-roam/v1";
import { odinPlugin } from "./plugin.ts";

/** Stream socket route (`/x/clickpm.odin/stream`). */
export const STREAM_ROUTE = odinPlugin.route("stream");

/**
 * Issues a single-use URL token (`?pi-roam-token=...`) for `STREAM_ROUTE` tied to the caller's
 * current `signIn` so the desktop shell can open the data-plane WebSocket without creating a
 * competing `owner-link`.
 */
export const OdinBridge = odinPlugin.remote("bridge", {
	version: 1,
	params: {},
	hostAddress: () => Server(),
	admission: obj({}),
	state: {},
	methods: {
		ticket: method(obj({}), obj({ url: str() })),
	},
});
