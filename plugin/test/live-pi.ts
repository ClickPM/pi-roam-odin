// A real Pi in the test's process (`testServer` of the official `/v1/testing`) with this plugin loaded, and a client on
// its real WebSocket route. Upstream's own code answers every contract here, so these tests catch what a mock of our
// own making can't: a workspace id it refuses, a list that isn't read yet, a member that needs a watch.
// Everything it writes (data, home, session folders) lies in temporary folders its `close` removes.

import assert from "node:assert/strict";
import { cp, mkdtemp, readdir, readFile, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { BACKGROUND_CONTEXT as context, type PiRoamPrincipal, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import {
	owner,
	person,
	TEST_MODEL_PROVIDER,
	type TestServer,
	testModelProvider,
	testServer,
	thingsStore,
} from "@earendil-works/pi-roam/v1/testing";
import type { CallMethod, CallParamsMap, CallResultMap, StreamOp, TopicName, TopicSnapMap } from "../protocol.ts";

const ROOT = fileURLToPath(new URL("../", import.meta.url));
const FIXTURES = fileURLToPath(new URL("./fixtures/", import.meta.url));
/** Above any wait on a healthy machine, below the runner's own limit, so a stuck wait names itself. */
const WAIT_MS = 30_000;

type Person = Extract<PiRoamPrincipal, { readonly kind: "person" }>;
type Frame = {
	readonly kind: string;
	readonly subId?: string;
	readonly callId?: string;
	readonly topic?: string;
	readonly data?: unknown;
	readonly ops?: readonly StreamOp[];
	readonly code?: string;
	readonly message?: string;
	readonly [key: string]: unknown;
};

/** One live subscription: its first snapshot, and the ops that came since. */
export type LiveSub<T extends TopicName> = {
	readonly snap: TopicSnapMap[T];
	readonly frame: Frame;
	/** The first op named `op` that passes `check`, already here or to come. */
	op<N extends StreamOp["op"]>(
		op: N,
		check?: (found: Extract<StreamOp, { readonly op: N }>) => boolean,
	): Promise<Extract<StreamOp, { readonly op: N }>>;
	/** All ops received so far on this subscription, in arrival order. */
	ops(): readonly StreamOp[];
	close(): void;
};

export class LiveClient {
	readonly principal: Person;
	readonly #frames: Frame[] = [];
	readonly #waiting = new Set<() => void>();
	readonly #socket: WebSocket;
	#seq = 0;

	constructor(port: number, token: string, principal: Person) {
		this.principal = principal;
		// Node's WebSocket takes headers; the DOM type doesn't say so.
		const options = { headers: { authorization: `Bearer ${token}` } } as unknown as string[];
		this.#socket = new WebSocket(`ws://127.0.0.1:${port}/x/clickpm.odin/stream`, options);
		this.#socket.addEventListener("message", (event) => {
			this.#frames.push(JSON.parse(String(event.data)) as Frame);
			for (const wake of [...this.#waiting]) wake();
		});
	}

	async #until<T>(what: string, find: () => T | undefined): Promise<T> {
		const deadline = Date.now() + WAIT_MS;
		for (;;) {
			const found = find();
			if (found !== undefined) return found;
			const left = deadline - Date.now();
			if (left <= 0) {
				throw new Error(`no ${what}; last frames: ${JSON.stringify(this.#frames.slice(-3)).slice(0, 2_000)}`);
			}
			await new Promise<void>((resolve) => {
				const wake = (): void => {
					clearTimeout(timer);
					this.#waiting.delete(wake);
					resolve();
				};
				const timer = setTimeout(wake, left);
				this.#waiting.add(wake);
			});
		}
	}

	hello(): Promise<Frame> {
		return this.#until("hello", () => this.#frames.find((frame) => frame.kind === "hello"));
	}

	/** The first frame that answers a subscription to `topic`: a `snap`, or an `error`. */
	async trySub(topic: TopicName, params: object = {}): Promise<Frame> {
		const subId = `s${++this.#seq}`;
		this.#send({ kind: "sub", subId, topic, params });
		return this.#until(`answer to ${topic}`, () => this.#frames.find((frame) => frame.subId === subId));
	}

	async sub<T extends TopicName>(topic: T, params: object = {}): Promise<LiveSub<T>> {
		const frame = await this.trySub(topic, params);
		assert.equal(frame.kind, "snap", `${topic}: ${frame.code} ${frame.message}`);
		const subId = frame.subId!;
		return {
			snap: frame.data as TopicSnapMap[T],
			frame,
			op: <N extends StreamOp["op"]>(op: N, check?: (found: Extract<StreamOp, { readonly op: N }>) => boolean) =>
				this.#until(`${op} on ${topic}`, () => {
					for (const { subId: of, ops } of this.#frames) {
						if (of !== subId) continue;
						for (const each of ops ?? []) {
							const found = each as Extract<StreamOp, { readonly op: N }>;
							if (each.op === op && (check === undefined || check(found))) return found;
						}
					}
					return undefined;
				}),
			ops: () => this.#frames.flatMap((each) => (each.subId === subId && each.ops !== undefined ? each.ops : [])),
			close: () => this.#send({ kind: "unsub", subId }),
		};
	}

	/** The frame that answers a call: a `result`, or an `error`. */
	async tryCall(method: CallMethod, params: object = {}): Promise<Frame> {
		const callId = `c${++this.#seq}`;
		this.#send({ kind: "call", callId, method, params });
		return this.#until(`answer to ${method}`, () => this.#frames.find((frame) => frame.callId === callId));
	}

	async call<M extends CallMethod>(method: M, params: CallParamsMap[M]): Promise<CallResultMap[M]> {
		const frame = await this.tryCall(method, params);
		assert.equal(frame.kind, "result", `${method}: ${frame.code} ${frame.message}`);
		return frame.data as CallResultMap[M];
	}

	/** Asserts that `method` is refused with `code`; answers the refusal's message. */
	async refused(code: string, method: CallMethod, params: object = {}): Promise<string> {
		const frame = await this.tryCall(method, params);
		assert.deepEqual([frame.kind, frame.code], ["error", code], `${method}: ${frame.message}`);
		return frame.message ?? "";
	}

	#send(frame: object): void {
		this.#socket.send(JSON.stringify(frame));
	}

	close(): void {
		this.#socket.close();
	}
}

export type LivePi = {
	readonly server: TestServer;
	/** Pi's root workspace. */
	readonly pi: WorkspaceId;
	/** The owner's client: signed in as "Ann", so no name of the machine's user gets into a frame. */
	readonly ann: LiveClient;
	/** The machine owner's stored display name in Pi's database (normalized to "Ann" in fixtures). */
	readonly ownerName: string;
	/** The model provider's thing id; `""` without one. */
	readonly provider: string;
	/** A client signed in as a new person with `role` at Pi's root. */
	join(name: string, role: "viewer" | "participant" | "editor"): Promise<LiveClient>;
	close(): Promise<void>;
};

/** Starts a Pi whose model answers `script` in turn (the last one repeating), or one with no model provider. */
export async function livePi(script: readonly string[] | "no provider"): Promise<LivePi> {
	// Only the plugin's own files: its `node_modules` holds Pi Roam's plugins, and no plugin may lie inside another.
	const parent = await realpath(await mkdtemp(join(tmpdir(), "pi-odin-live-")));
	const plugin = join(parent, "clickpm.odin");
	for (const name of await readdir(ROOT)) {
		if (/\.tsx?$/.test(name) || name === "plugin.json" || name === "package.json") {
			await cp(join(ROOT, name), join(plugin, name));
		}
	}
	const server = await testServer({ plugins: [plugin, TEST_MODEL_PROVIDER], bases: "installed" }, context);
	const clients: LiveClient[] = [];
	const close = async (): Promise<void> => {
		for (const client of clients) client.close();
		await server.close(context);
		await rm(parent, { recursive: true, force: true });
	};
	try {
		const machineOwner = await owner(server, context);
		const { pi } = await thingsStore(server.host, context);
		const provider =
			script === "no provider"
				? ""
				: await testModelProvider(server, { workspace: pi, by: machineOwner, script }, context);
		const connect = async (principal: Person): Promise<LiveClient> => {
			const client = new LiveClient(server.port, server.token(principal), principal);
			clients.push(client);
			await client.hello();
			return client;
		};
		return {
			server,
			pi,
			provider,
			ann: await connect({ ...machineOwner, name: "Ann" }),
			ownerName: machineOwner.name,
			join: async (name, role) => connect(await person(server, { name, in: [pi], role }, context)),
			close,
		};
	} catch (error) {
		await close();
		throw error;
	}
}

/**
 * Asserts that `frame`, with what differs from run to run replaced, is the shared fixture `file` that the Odin parser
 * reads too: what Odin is tested on is what a real Pi sends. `UPDATE_FIXTURES=1` writes the file instead.
 */
export async function matchesFixture(
	file: string,
	frame: object,
	names: Readonly<Record<string, string>>,
	fixed: Readonly<Record<string, unknown>> = {},
): Promise<void> {
	const entries = Object.entries(names);
	const stable = JSON.parse(
		JSON.stringify(frame, (key, value: unknown) => {
			if (Object.hasOwn(fixed, key) && value !== undefined) return fixed[key];
			if (typeof value !== "string") return value;
			let text = value;
			for (const [id, name] of entries) text = text.replaceAll(id, name);
			return text;
		}),
	) as unknown;
	const path = join(FIXTURES, file);
	if (process.env.UPDATE_FIXTURES === "1") await writeFile(path, `${JSON.stringify(stable, null, "\t")}\n`);
	assert.deepEqual(stable, JSON.parse(await readFile(path, "utf8")));
}
