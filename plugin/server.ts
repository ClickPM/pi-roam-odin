// Server facet: serves single-use stream tickets and the `/x/clickpm.odin/stream` WebSocket data plane.

import { contribute, defineFacet, forbidden } from "@earendil-works/p4/v1";
import { Http, type WebSocketHandle } from "@earendil-works/p4/v1/server";
import { SignIns } from "@earendil-works/p4/v1/server/sign-in";
import { OdinBridge, STREAM_ROUTE } from "./contract.ts";
import { odinPlugin } from "./plugin.ts";

const PROTOCOL_VERSION = 1;
const P4_TARGET_RANGE = "1.10.x";

export default defineFacet((host, self) => {
	host.serve(OdinBridge, () => ({
		ticket: async (_args, ctx) => {
			if (ctx.principal?.kind !== "person" || ctx.principal.signIn === undefined) {
				throw forbidden("A signed-in person session is required to open an Odin stream.");
			}
			const signIns = await self.get(SignIns, {}, ctx);
			try {
				return await signIns.urlToken(
					{ signIn: ctx.principal.signIn, path: STREAM_ROUTE, lasts: "once" },
					ctx,
				);
			} finally {
				signIns.release();
			}
		},
	}));

	contribute(host, odinPlugin.id("stream-socket"), (part) => {
		part.contribute(Http, {
			sockets: {
				[STREAM_ROUTE]: (socket, _request, ctx) => handleStream(socket, ctx.principal?.kind),
			},
		});
	});
});

function handleStream(socket: WebSocketHandle, principalKind: string | undefined): void {
	if (principalKind !== "person") {
		socket.close(4403, "forbidden");
		return;
	}
	socket.send(JSON.stringify({ kind: "hello", v: PROTOCOL_VERSION, p4: P4_TARGET_RANGE }));
}
