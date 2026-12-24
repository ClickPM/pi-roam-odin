// Server facet: serves single-use stream tickets (`OdinBridge.ticket`) and the `/x/clickpm.odin/stream`
// WebSocket data plane. Never touches `owner-link`; every stream socket and RPC runs as `ctx.principal`.

import {
	type Admission,
	allow,
	type Ctx,
	constant,
	contribute,
	defineFacet,
	deny,
	forbidden,
	isChordError,
	type PiRoamPrincipal,
	untilAborted,
} from "@earendil-works/pi-roam/v1";
import { ModelProvider } from "@earendil-works/pi-roam/v1/providers";
import { Http, LinkOpened, ServerRuntime, Things, thingAs } from "@earendil-works/pi-roam/v1/server";
import { MachineConnections, type MachineKeep } from "@earendil-works/pi-roam/v1/server/environments";
import { SignIns } from "@earendil-works/pi-roam/v1/server/sign-in";
import { OdinBridge, STREAM_ROUTE } from "./contract.ts";
import { odinPlugin } from "./plugin.ts";
import { createChordStreamBackend, handleOdinStream } from "./stream.ts";

const PERSON_ADMITTED: Admission<Record<string, never>> = allow({});
const NOT_PERSON: Admission<never> = deny("clickpm.odin: OdinBridge is available to signed-in persons only");

export default defineFacet((host) => {
	host.serve(
		OdinBridge,
		(_params, _principal, _admitted, self) => {
			const signIns = self.get(SignIns, {});
			return {
				ticket: async (_args, ctx) => {
					if (ctx.principal?.kind !== "person" || ctx.principal.signIn === undefined) {
						throw forbidden("A signed-in person session is required to open an Odin stream.");
					}
					return signIns.urlToken({ signIn: ctx.principal.signIn, path: STREAM_ROUTE, lasts: "once" }, ctx);
				},
			};
		},
		{
			admit: (_params, principal) => constant(principal.kind === "person" ? PERSON_ADMITTED : NOT_PERSON),
		},
	);

	contribute(host, odinPlugin.id("stream-socket"), (part) => {
		const things = part.get(Things, {});
		const asModelProvider = thingAs(part, ModelProvider);
		const runtime = part.registry(ServerRuntime);
		const linkOpened = part.registry(LinkOpened);
		const machineKeep = part.registry(MachineConnections);

		let liveServerCtx: Ctx<PiRoamPrincipal> | undefined;
		part.onLive(async (ctx) => {
			liveServerCtx = ctx;
			try {
				await untilAborted(ctx);
			} finally {
				if (liveServerCtx === ctx) liveServerCtx = undefined;
			}
		});

		const readMachineKeep = (): MachineKeep | undefined => {
			try {
				return machineKeep.value;
			} catch (error) {
				if (isChordError(error, "unavailable") && error.reason === "undeclared") return undefined;
				throw error;
			}
		};

		const fallbackPiName = (): string => {
			try {
				return runtime.value.machine.hostname || "Pi";
			} catch {
				return "Pi";
			}
		};

		part.contribute(Http, {
			sockets: {
				[STREAM_ROUTE]: async (socket, request, ctx) => {
					let onLinkClosed: (() => void) | undefined;
					try {
						onLinkClosed = linkOpened.value(request, () => socket.close(4403, "forbidden"));
					} catch {
						// Ignore if LinkOpened is not composed in a minimal test host.
					}
					if (onLinkClosed !== undefined) {
						socket.once("close", onLinkClosed);
					}
					const backend = createChordStreamBackend(ctx as Ctx<PiRoamPrincipal>, {
						things,
						asModelProvider,
						serverCtx: () => liveServerCtx,
						machineKeep: readMachineKeep,
						fallbackPiName,
					});
					await handleOdinStream(socket, ctx.principal?.kind, backend);
				},
			},
		});
	});
});
