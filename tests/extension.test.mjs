/**
 * State machine test for extensions/pi-statusbar.ts.
 *
 * Runs the extension in-process against a throwaway HOME so it never touches
 * the real ~/.pi/statusbar or launches the menu bar app. Node strips the
 * TypeScript types, so a plain .mjs file can import the .ts module directly.
 *
 * Run from the repo root: node tests/extension.test.mjs
 */

import test from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

test("pi-statusbar extension state machine", async (t) => {
	// Isolate HOME before the import: the extension reads os.homedir() once at
	// module load. A temp HOME also keeps its state.d writes off the real one.
	const home = fs.mkdtempSync(path.join(os.tmpdir(), "pi-statusbar-test-"));
	const oldHome = process.env.HOME;
	process.env.HOME = home;

	const statusDir = path.join(home, ".pi", "statusbar");
	fs.mkdirSync(statusDir, { recursive: true });

	// ensureAppRunning() returns early when the app looks alive. Claiming our
	// own PID makes appRunning() true, so it never spawns `open -g -b ...`.
	// The pid-identity check asks ps for the process name, so a tiny fake ps
	// names every process PiStatusBar. The process-tree query that pane
	// detection needs fails, which is exactly the "probe unreliable" path it
	// must survive. Anything else still runs the real ps.
	const binDir = path.join(home, "bin");
	fs.mkdirSync(binDir, { recursive: true });
	fs.writeFileSync(path.join(binDir, "ps"),
		"#!/bin/sh\nif [ \"$2\" = \"comm=\" ]; then echo PiStatusBar; elif [ \"$2\" = \"pid=,ppid=\" ]; then exit 1; else exec /bin/ps \"$@\"; fi\n");
	fs.chmodSync(path.join(binDir, "ps"), 0o755);
	process.env.PATH = binDir + ":" + process.env.PATH;
	fs.writeFileSync(path.join(statusDir, "app.pid"), String(process.pid));

	// Capture the 30s heartbeat instead of waiting for it. The extension also
	// starts a 3s pane-refresh timer, told apart by its interval. Both call
	// .unref(), so the stub must expose that.
	const realSetInterval = globalThis.setInterval;
	const realClearInterval = globalThis.clearInterval;
	let beat = null;
	let paneCb = null;
	let beatsCleared = 0;
	globalThis.setInterval = (cb, ms) => {
		if (ms === 30000) beat = cb;
		else if (ms === 3000) paneCb = cb;
		return { unref() {} };
	};
	globalThis.clearInterval = (handle) => {
		beatsCleared += 1;
		return realClearInterval(handle);
	};

	t.after(() => {
		globalThis.setInterval = realSetInterval;
		globalThis.clearInterval = realClearInterval;
		if (oldHome === undefined) delete process.env.HOME;
		else process.env.HOME = oldHome;
		fs.rmSync(home, { recursive: true, force: true });
	});

	const extensionPath = fileURLToPath(new URL("../extensions/pi-statusbar.ts", import.meta.url));
	const { default: register, execOut, paneFromTmux, paneFromCmux, paneFromRex, promptStart, replyStart } = await import(extensionPath);

	const handlers = {};
	const pi = {
		on: (name, fn) => {
			handlers[name] = fn;
		},
		getSessionName: () => "",
	};
	register(pi);

	const ctx = { cwd: "/tmp/my-app", sessionManager: { getSessionId: () => "sess-1" } };
	const stateFile = path.join(statusDir, "state.d", "sess-1.json");
	const readState = () => JSON.parse(fs.readFileSync(stateFile, "utf8"));
	const stateDirPath = path.join(statusDir, "state.d");
	const TOTAL = 64;
	const done = [];

	function step(name, fn) {
		fn();
		done.push(name);
		console.log("PASS " + name);
	}

	try {
		await handlers.session_start(undefined, ctx);
		step("session_start seeds idle", () => assert.strictEqual(readState().state, "idle"));

		// Issue 6: the files name projects and working directories, so the
		// directories must stay closed. The fixture creates statusDir readable.
		step("state dirs are owner only", () => {
			assert.strictEqual(fs.statSync(statusDir).mode & 0o777, 0o700);
			assert.strictEqual(fs.statSync(stateDirPath).mode & 0o777, 0o700);
		});

		// A. A run starts with a fresh clock.
		await handlers.agent_start(undefined, ctx);
		const started = readState();
		step("A agent_start -> thinking", () => assert.strictEqual(started.state, "thinking"));
		step("A agent_start starts the clock", () => assert.ok(started.startedAt > 0));

		// B. A tool call swaps the label but keeps the clock.
		await handlers.tool_execution_start({ toolName: "edit" }, ctx);
		const tooling = readState();
		step("B tool_execution_start -> tool", () => assert.strictEqual(tooling.state, "tool"));
		step("B tool_execution_start label", () => assert.strictEqual(tooling.label, "Editing"));

		// A call the tool made itself (codemode via ctx.executeTool) ends while
		// the parent still runs, so the parent keeps the icon.
		await handlers.tool_execution_end({ toolName: "read", parentToolCallId: "call-1" }, ctx);
		step("B nested tool_execution_end keeps the tool", () => {
			const nested = readState();
			assert.strictEqual(nested.state, "tool");
			assert.strictEqual(nested.label, "Editing");
		});

		// C. A blocking prompt takes over the icon.
		await handlers.ui_prompt_start(undefined, ctx);
		step("C ui_prompt_start -> permission", () => assert.strictEqual(readState().state, "permission"));
		step("C heartbeat keeps running while waiting", () => assert.strictEqual(beatsCleared, 0));

		// D. Regression: the heartbeat must not erase the prompt. The beat used
		// to rewrite the remembered tool state, dropping the amber dot. This
		// fails if the `if (prompting.has(sid)) continue;` guard is removed.
		step("D heartbeat captured", () => assert.strictEqual(typeof beat, "function"));
		beat();
		step("D heartbeat keeps permission", () => assert.strictEqual(readState().state, "permission"));

		// E. Closing the prompt restores the pre-prompt state and clock.
		await handlers.ui_prompt_end(undefined, ctx);
		const restored = readState();
		step("E ui_prompt_end -> tool", () => assert.strictEqual(restored.state, "tool"));
		step("E ui_prompt_end label", () => assert.strictEqual(restored.label, "Editing"));
		step("E ui_prompt_end clock is continuous", () =>
			assert.strictEqual(restored.startedAt, tooling.startedAt));

		// The parent tool's own end hands the turn back to the model.
		await handlers.tool_execution_end({ toolName: "edit" }, ctx);
		step("E top-level tool_execution_end -> thinking", () => {
			const ended = readState();
			assert.strictEqual(ended.state, "thinking");
			assert.strictEqual(ended.label, "Thinking…");
		});

		// Pi shortens the chat in the middle of a run. A beat meanwhile must not
		// say "thinking", and afterwards the run goes on with its clock.
		const running = readState();
		await handlers.session_before_compact({ reason: "threshold" }, ctx);
		step("E compacting is shown", () => {
			assert.strictEqual(readState().state, "tool");
			assert.strictEqual(readState().label, "Shortening the chat");
		});
		beat();
		step("E heartbeat keeps compacting", () => assert.strictEqual(readState().label, "Shortening the chat"));
		await handlers.session_compact({ reason: "threshold" }, ctx);
		step("E after compacting the run goes on", () => {
			assert.strictEqual(readState().state, "thinking");
			assert.strictEqual(readState().startedAt, running.startedAt);
		});

		// F. Esc / abort settles to idle.
		await handlers.agent_settled({ aborted: true }, ctx);
		step("F agent_settled aborted -> idle", () => assert.strictEqual(readState().state, "idle"));
		step("F heartbeat stops when the work ends", () => assert.ok(beatsCleared >= 1));

		// G. A normal finish settles to done.
		await handlers.agent_settled({ aborted: false }, ctx);
		const finished = readState();
		step("G agent_settled -> done", () => assert.strictEqual(finished.state, "done"));
		step("G agent_settled label", () => assert.strictEqual(finished.label, "Done"));

		// /compact on a finished session, twice: one works, one is cancelled.
		// "done" again would play the finish sound for no turn.
		for (const end of ["session_compact", "session_compact_failed"]) {
			await handlers.session_before_compact({ reason: "manual" }, ctx);
			step(`G /compact shows, then ${end}`, () => assert.strictEqual(readState().label, "Shortening the chat"));
			await handlers[end]({ reason: "manual" }, ctx);
			step(`G ${end} -> idle`, () => assert.strictEqual(readState().state, "idle"));
			await handlers.agent_settled({ aborted: false }, ctx);
		}

		// A /name rename on a settled session reaches the file without a turn.
		pi.getSessionName = () => "my fix";
		await handlers.session_info_changed({ name: "my fix" }, ctx);
		const renamed = readState();
		step("G session_info_changed writes the new name", () =>
			assert.strictEqual(renamed.sessionName, "my fix"));
		step("G session_info_changed keeps the state", () => {
			assert.strictEqual(renamed.state, "done");
			assert.strictEqual(renamed.label, "Done");
			assert.strictEqual(renamed.startedAt, 0);
		});

		// A dialog opened after the run finished must not restore "done": the
		// app would read permission -> done as a new finished turn and play it.
		await handlers.ui_prompt_start(undefined, ctx);
		await handlers.ui_prompt_end(undefined, ctx);
		step("G a dialog after the finish restores idle, not done", () => {
			const after = readState();
			assert.strictEqual(after.state, "idle");
			assert.strictEqual(after.label, "");
		});

		// H. Pane refresh: the app's failed-focus marker is consumed by the
		// pane timer, and the tick keeps the user-visible state fields intact
		// (terminal fields legitimately change when a multiplexer is present).
		step("H pane timer captured", () => assert.strictEqual(typeof paneCb, "function"));
		fs.writeFileSync(path.join(statusDir, "refresh-pane"), JSON.stringify({ ts: Math.floor(Date.now() / 1000) }));
		const beforePane = readState();
		paneCb();
		const afterPane = readState();
		step("H pane tick consumes the refresh marker", () =>
			assert.ok(!fs.existsSync(path.join(statusDir, "refresh-pane"))));
		step("H pane tick preserves the session row", () => {
			for (const key of ["state", "label", "project", "cwd", "sessionId", "pid", "started", "startedAt"]) {
				assert.strictEqual(afterPane[key], beforePane[key]);
			}
		});

		// J. The marker names its session. A session owned by another Pi
		// process must be left for up to 15 s; a stale marker is dropped so
		// no one waits on a dead owner.
		fs.writeFileSync(path.join(statusDir, "state.d", "foreignsess.json"),
			JSON.stringify({ pid: 1 }));
		fs.writeFileSync(path.join(statusDir, "refresh-pane"),
			JSON.stringify({ sessionId: "foreignsess", ts: Math.floor(Date.now() / 1000) }));
		paneCb();
		step("J sibling leaves a foreign marker", () =>
			assert.ok(fs.existsSync(path.join(statusDir, "refresh-pane"))));
		fs.writeFileSync(path.join(statusDir, "refresh-pane"),
			JSON.stringify({ sessionId: "foreignsess", ts: Math.floor(Date.now() / 1000) - 20 }));
		paneCb();
		step("J a stale foreign marker is dropped", () =>
			assert.ok(!fs.existsSync(path.join(statusDir, "refresh-pane"))));

		// K. The pane parsers the tick shares with startup: tmux matches only
		// own-ancestor panes, cmux reads its caller refs, garbage stays null.
		step("K tmux parser matches an ancestor pane", () =>
			assert.deepStrictEqual(
				paneFromTmux("%0 300\n%1 500\n", [300, 500], "tmux"),
				{ app: "tmux", paneId: "%0" }));
		step("L tmux parser ignores foreign panes", () =>
			assert.strictEqual(paneFromTmux("%0 999\n", [300], "tmux"), null));
		step("L cmux parser reads the caller refs", () =>
			assert.deepStrictEqual(
				paneFromCmux('{"caller":{"pane_ref":"p1","workspace_ref":"w1"}}'),
				{ app: "cmux", paneId: "p1", workspaceId: "w1" }));
		step("L cmux parser survives garbage", () =>
			assert.strictEqual(paneFromCmux("not json"), null));

		// M. Structured logging: a failed state write lands in log.jsonl as a
		// JSON record. A regular file where state.d belongs makes mkdir fail.
		fs.rmSync(path.join(statusDir, "state.d"), { recursive: true, force: true });
		fs.writeFileSync(path.join(statusDir, "state.d"), "not a directory");
		await handlers.tool_execution_start({ toolName: "edit" }, ctx);
		const logLine = fs.readFileSync(path.join(statusDir, "log.jsonl"), "utf8").trim().split("\n").pop();
		step("I handler failure is logged as JSON", () => {
			const rec = JSON.parse(logLine);
			assert.strictEqual(rec.level, "error");
			assert.strictEqual(rec.source, "extension");
			assert.strictEqual(rec.event, "state-write-failed");
		});
		// N. A re-detect whose own probe failed (ps exits 1 here) must keep the
		// pane it already wrote: blanking it would strand click-to-focus on
		// garbage, and the panel row needs the id to stay clickable. Section M
		// replaced state.d with a plain file for the logging test, so rebuild.
		fs.rmSync(path.join(statusDir, "state.d"), { force: true });
		fs.mkdirSync(path.join(statusDir, "state.d"));
		fs.writeFileSync(stateFile, JSON.stringify({
			state: "done", label: "Done", project: "x", cwd: "/tmp",
			sessionId: "sess-1", terminalApp: "cmux",
			terminalWindowId: "pane:999", terminalWorkspaceId: "workspace:9",
			pid: process.pid, ts: Math.floor(Date.now() / 1000),
		}));
		paneCb();
		await new Promise((resolve) => setTimeout(resolve, 60));
		const kept = JSON.parse(fs.readFileSync(stateFile, "utf8"));
		step("N failed re-detect keeps the known pane", () => {
			assert.strictEqual(kept.terminalApp, "cmux");
			assert.strictEqual(kept.terminalWindowId, "pane:999");
		});

		// O. Startup records the pane through the same async detection the tick
		// uses. A fake process table and a fake tmux make the detection succeed,
		// so the seeded idle file must end up carrying the pane fields.
		fs.writeFileSync(path.join(binDir, "ps"),
			"#!/bin/sh\nif [ \"$2\" = \"comm=\" ]; then echo PiStatusBar; elif [ \"$2\" = \"pid=,ppid=\" ]; then echo "
			+ process.pid + " 4242; echo 4242 1; else exec /bin/ps \"$@\"; fi\n");
		fs.chmodSync(path.join(binDir, "ps"), 0o755);
		fs.writeFileSync(path.join(binDir, "tmux"),
			"#!/bin/sh\nif [ \"$1\" = \"list-panes\" ]; then echo \"%9 4242\"; fi\nexit 0\n");
		fs.chmodSync(path.join(binDir, "tmux"), 0o755);
		const ctx2 = { cwd: "/tmp/second", sessionManager: { getSessionId: () => "sess-2" } };
		await handlers.session_start(undefined, ctx2);
		// Wait for the result, not a fixed time: a busy machine starts the fakes slowly.
		let seeded;
		for (let i = 0; i < 200 && !seeded?.terminalApp; i++) {
			await new Promise((resolve) => setTimeout(resolve, 50));
			seeded = JSON.parse(fs.readFileSync(path.join(statusDir, "state.d", "sess-2.json"), "utf8"));
		}
		step("O startup detection writes the pane", () => {
			assert.strictEqual(seeded.terminalApp, "tmux");
			assert.strictEqual(seeded.terminalWindowId, "%9");
		});
		step("O the seed keeps its idle state", () => {
			assert.strictEqual(seeded.state, "idle");
		});

		// P. The first prompt names an unnamed session, and only the first.
		const read2 = () => JSON.parse(fs.readFileSync(path.join(statusDir, "state.d", "sess-2.json"), "utf8"));
		await handlers.message_end({ message: { role: "user", content: [{ type: "text", text: "fix\n the login" }] } }, ctx2);
		step("P the first prompt is written at once", () => assert.strictEqual(read2().firstMessage, "fix the login"));
		await handlers.message_end({ message: { role: "user", content: "now the logout" } }, ctx2);
		await handlers.agent_settled({ aborted: false }, ctx2);
		step("P a later prompt does not replace it", () => assert.strictEqual(read2().firstMessage, "fix the login"));
		const ctx3 = { cwd: "/tmp/third", sessionManager: { getSessionId: () => "sess-3", getEntries: () => [
			{ type: "message", message: { role: "assistant", content: "hello" } },
			{ type: "message", message: { role: "user", content: "resumed work" } },
			{ type: "message", message: { role: "user", content: "more" } },
			{ type: "message", message: { role: "assistant", content: [{ type: "text", text: "all done" }] } }] } };
		await handlers.session_start(undefined, ctx3);
		step("P a resumed session has its first prompt from the start", () =>
			assert.strictEqual(JSON.parse(fs.readFileSync(path.join(statusDir, "state.d", "sess-3.json"), "utf8")).firstMessage,
				"resumed work"));
		step("P an expanded skill reads as it was typed", () =>
			assert.strictEqual(promptStart({ role: "user",
				content: '<skill name="rex" location="/x">\nlong body\n</skill>\n\nopen a tab' }), "/skill:rex open a tab"));
		step("P a long prompt is cut to 80 characters", () =>
			assert.strictEqual(promptStart({ role: "user", content: "🙂".repeat(100) }), "🙂".repeat(80)));

		step("P a long path in a prompt is only its last part", () =>
			assert.deepStrictEqual([
				"explain /Volumes/disk/Downloads/Screen\\ Shot\\ 1.png please", "read '/a/b/c.txt' and ~/notes.md", "clean /tmp/x/build/",
				"fix /api/users", "see https://example.test/a/b/c", "/skill:rex and/or src/a/b.ts"].map((content) => promptStart({ role: "user", content })),
			["explain Screen Shot 1.png please", "read 'c.txt' and notes.md", "clean build",
				"fix /api/users", "see https://example.test/a/b/c", "/skill:rex and/or src/a/b.ts"]));
		step("P a huge odd path does not hold Pi up", () => {
			const t = performance.now();
			promptStart({ role: "user", content: "/a".repeat(50000) + "/\\" });
			promptStart({ role: "user", content: " /a".repeat(50000) });
			assert.ok(performance.now() - t < 500);
		});

		// R. Pi's latest reply.
		step("R a resumed session has Pi's last reply from the start", () =>
			assert.strictEqual(JSON.parse(fs.readFileSync(path.join(statusDir, "state.d", "sess-3.json"), "utf8")).lastMessage, "all done"));
		await handlers.message_end({ message: { role: "assistant", content: [{ type: "text", text: "Looking at `a.ts`" }, { type: "toolCall" }] } }, ctx2);
		await handlers.tool_execution_start({ toolName: "edit", args: {} }, ctx2);
		step("R a tool call carries the reply", () => assert.strictEqual(read2().lastMessage, "Looking at `a.ts`"));
		await handlers.message_end({ message: { role: "assistant", content: [{ type: "toolCall" }] } }, ctx2);
		await handlers.tool_execution_end({}, ctx2);
		step("R a reply without text keeps the last one", () => assert.strictEqual(read2().lastMessage, "Looking at `a.ts`"));
		step("R a reply is one line without heading, list and fence marks", () =>
			assert.strictEqual(replyStart({ role: "assistant", content: "## Done\n\n- one\n- `two`\n```ts\nx - 1\n```" }), "Done one `two` x - 1"));
		step("R a long reply is cut to 300 characters", () =>
			assert.strictEqual(replyStart({ role: "assistant", content: "é".repeat(400) }), "é".repeat(300)));
		step("R a user message is not a reply", () => assert.strictEqual(replyStart({ role: "user", content: "x" }), ""));

		step("R many empty lines do not hold Pi up", () => {
			const t = performance.now();
			assert.strictEqual(replyStart({ role: "assistant", content: "\n".repeat(200_000) + "  - x" }), "x");
			assert.ok(performance.now() - t < 500);
		});
		await handlers.tool_execution_start({ toolName: "constructor" }, ctx2);
		step("R a tool named like a part of every object keeps its name", () => assert.strictEqual(read2().label, "Using constructor"));

		// Q. Rex names its pane in the environment.
		step("Q a Rex pane is read from the environment", () =>
			assert.deepStrictEqual(paneFromRex({ TERM_PROGRAM: "rex", REX_BLOCK: "block:1" }), { app: "Rex", paneId: "block:1" }));
		step("Q an inherited REX_BLOCK in another terminal is ignored", () =>
			assert.strictEqual(paneFromRex({ TERM_PROGRAM: "vscode", REX_BLOCK: "block:1" }), null));

		// S. A state file that holds "null", another session's or its own.
		const file4 = path.join(statusDir, "state.d", "sess-4.json"), junk = path.join(statusDir, "state.d", "junk.json");
		const ctx4 = { cwd: "/tmp/fourth", sessionManager: { getSessionId: () => "sess-4", getEntries: () => [] } };
		for (const file of [file4, junk]) fs.writeFileSync(file, "null");
		await handlers.session_start(undefined, ctx4);
		step("S a session starts beside a null file", () => assert.strictEqual(JSON.parse(fs.readFileSync(file4, "utf8")).state, "idle"));
		step("S the null file is gone", () => assert.ok(!fs.existsSync(junk)));
		fs.writeFileSync(file4, "null");
		await handlers.agent_start(undefined, ctx4);
		step("S a session's own null file is written anew", () => assert.strictEqual(JSON.parse(fs.readFileSync(file4, "utf8")).state, "thinking"));

		fs.rmSync(file4);
		execFileSync("mkfifo", [file4]);
		await handlers.agent_start(undefined, ctx4);
		step("S a pipe in its place does not hold Pi up", () => assert.strictEqual(JSON.parse(fs.readFileSync(file4, "utf8")).state, "thinking"));

		// T. A program that hangs.
		const asked = performance.now(), hung = await execOut("sleep", ["30"], 100);
		step("T a hung program is ended and answers nothing", () => {
			assert.strictEqual(hung, null);
			assert.ok(performance.now() - asked < 10_000);
		});
	} finally {
		const failed = done.length !== TOTAL;
		console.log(
			"\n" + (failed ? "FAIL" : "PASS") + ": " + done.length + "/" + TOTAL + " checks passed" +
				(failed ? " (stopped at first failure, see above)" : ""),
		);
	}
});
