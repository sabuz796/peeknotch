/**
 * Permission gate test for extensions/pi-statusbar.ts: a risky command waits,
 * and the terminal and the app can each answer it.
 *
 * Runs in-process against a throwaway HOME, like extension.test.mjs, but with
 * real timers, because the gate polls for the app's answer.
 *
 * Run from the repo root: node --test --test-timeout=20000 --test-force-exit tests/permission.test.mjs
 */

import test from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";

const home = fs.mkdtempSync(path.join(os.tmpdir(), "pi-permission-test-"));
process.env.HOME = home;
// Looks alive to appRunning(), so nothing launches the real app.
const root = path.join(home, ".pi", "statusbar");
const bin = path.join(home, "bin");
fs.mkdirSync(root, { recursive: true });
fs.mkdirSync(bin);
fs.writeFileSync(path.join(bin, "ps"), '#!/bin/sh\n[ "$2" = "comm=" ] && echo PiStatusBar && exit 0\nexit 1\n', { mode: 0o755 });
process.env.PATH = bin + ":" + process.env.PATH;
fs.writeFileSync(path.join(root, "app.pid"), String(process.pid));
test.after(() => fs.rmSync(home, { recursive: true, force: true }));

const { default: register, isRisky, visible } = await import(
	fileURLToPath(new URL("../extensions/pi-statusbar.ts", import.meta.url)));

const answers = path.join(root, "answers.d");
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(check) {
	for (let i = 0; i < 100; i++) {
		const v = check();
		if (v) return v;
		await wait(20);
	}
	assert.fail("timed out");
}

// A session with Pi's dialog behaviour: select() resolves with the typed
// choice, or undefined when its signal aborts, and prompt events surround it.
function session(id, over = {}) {
	const handlers = {};
	register({ on: (name, fn) => { handlers[name] = fn; }, getSessionName: () => "" });
	const dialogs = [];
	const ctx = {
		cwd: "/tmp/" + id, hasUI: true, sessionManager: { getSessionId: () => id },
		ui: {
			select(title, options, { signal }) {
				queueMicrotask(() => handlers.ui_prompt_start({}, ctx));
				return new Promise((resolve) => {
					const d = { title, options, closed: false };
					d.type = (v) => {
						if (d.closed) return;
						d.closed = true;
						resolve(v);
						queueMicrotask(() => handlers.ui_prompt_end({}, ctx));
					};
					signal.addEventListener("abort", () => d.type(undefined));
					dialogs.push(d);
				});
			},
		},
		...over,
	};
	const file = path.join(root, "state.d", id + ".json");
	return {
		handlers, ctx, dialogs,
		state: () => fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {},
		run: (command, toolName = "bash") => handlers.tool_call({ toolName, input: { command } }, ctx),
	};
}
function answer(id, body) {
	fs.mkdirSync(answers, { recursive: true });
	fs.writeFileSync(path.join(answers, id + ".json"), body);
}
const DENIED = { block: true, reason: "The user denied this command" };

test("which commands are risky", () => {
	for (const c of ["rm -rf build", "rm -fr build", "rm -r x", "rm -f -r x", "rm x --recursive", "rm \\\n -rf x",
		"cd a && sudo npm link", "chmod 777 f", "chmod -R 0777 f", "chown 777 f",
		"/bin/rm -rf x", "find . | xargs rm -r", "git rm -r --cached dist", "sudo ls", "A=1 sudo ls", "/usr/bin/sudo ls", "ls | sudo tee f",
		"if true; then sudo ls; fi", "echo $(sudo cat f)", "bash -c 'sudo ls'", "cat f | xargs -0 sudo ls", "env -i sudo ls", "\\sudo ls", "case $a in b) sudo ls;; esac", "eval sudo ls", "watch -n 5 sudo ls", "find . -exec sudo rm {} +", "echo a\nsudo ls", "A=a\\;b sudo ls", "echo \\\\; sudo ls"]) assert.strictEqual(isRisky(c), true, c);
	for (const c of ["ls -r", "rm file.txt", "rm -f file.txt", "rm a; ls -r", "npm run build", "chmod 644 f", "echo pseudocode",
		"docker run --rm -v $PWD:/app python:3 pip install -r requirements.txt", "docker run --rm img ls -lr", "grep -rn sudo docs/",
		'grep -rn "sudo" docs/', "git commit -m 'explain sudo rules'", "which sudo"])
		assert.strictEqual(isRisky(c), false, c);
});

test("a very long command does not hold Pi up", () => {
	const t = performance.now();
	for (const part of ["rm ", "rm -r_ ", "env ", "env a=b ", "\n", " ", "time /a/sudo "]) assert.strictEqual(isRisky("rm env " + part.repeat(300_000 / part.length)), part === "time /a/sudo ", part);
	assert.strictEqual(isRisky("rm -" + "r".repeat(300_000) + "_"), false);
	assert.ok(performance.now() - t < 2000);
});

test("the terminal question spells out what hides", async () => {
	assert.strictEqual(visible("rm -rf a\n\tb é"), "rm -rf a\n\tb é");
	assert.strictEqual(visible("rm \u202Ex\u200B\x1b[2K\r"), "rm \\u{202E}x\\u{200B}\\u{1B}[2K\\u{D}");
	const s = session("hidden");
	const result = s.run("rm -rf work\x1b[8m");
	const req = await until(() => s.state().request);
	assert.strictEqual(s.dialogs[0].title, "Risky command:\n\n  rm -rf work\\u{1B}[8m\n\nAllow it?");
	assert.strictEqual(req.command, "rm -rf work\x1b[8m", "the app gets it as it is");
	s.dialogs[0].type("No");
	assert.deepStrictEqual(await result, DENIED);
});

test("a safe command and another tool are not held", async () => {
	const s = session("safe");
	assert.strictEqual(await s.run("ls -la"), undefined);
	assert.strictEqual(await s.run("rm -rf x", "edit"), undefined);
	assert.strictEqual(s.dialogs.length, 0);
});

test("the app's Allow closes the terminal question and runs the command", async () => {
	const s = session("app-yes");
	await s.handlers.agent_start({}, s.ctx);
	const result = s.run("rm -rf build");
	const req = await until(() => s.state().request);
	assert.strictEqual(s.state().state, "permission");
	assert.strictEqual(req.command, "rm -rf build");
	assert.deepStrictEqual(s.dialogs[0].options, ["No", "Yes"]);
	answer(req.id, '{"decision":"allow"}');
	assert.strictEqual(await result, undefined);
	assert.strictEqual(s.dialogs[0].closed, true);
	await wait(20);
	assert.strictEqual(s.state().state, "thinking");
	assert.strictEqual(s.state().request, null);
	assert.deepStrictEqual(fs.readdirSync(answers), []);
});

test("an answer that cannot be deleted still counts and does not end Pi", async (t) => {
	const s = session("kept");
	const result = s.run("rm -rf x");
	const req = await until(() => s.state().request);
	answer(req.id, '{"decision":"allow"}');
	fs.chmodSync(answers, 0o500);
	t.after(() => { fs.chmodSync(answers, 0o700); fs.rmSync(path.join(answers, req.id + ".json")); });
	assert.strictEqual(await result, undefined);
});

test("the app's Deny closes the terminal question and blocks the command", async () => {
	const s = session("app-no");
	const result = s.run("sudo ls");
	const req = await until(() => s.state().request);
	answer(req.id, '{"decision":"deny"}');
	assert.deepStrictEqual(await result, DENIED);
	assert.strictEqual(s.dialogs[0].closed, true);
});

test("a terminal answer clears the app's question", async () => {
	for (const [typed, expected] of [["Yes", undefined], ["No", DENIED], [undefined, DENIED]]) {
		const s = session("term-" + typed);
		const result = s.run("rm -rf build");
		await until(() => s.state().request);
		s.dialogs[0].type(typed);
		assert.deepStrictEqual(await result, expected);
		await wait(20);
		assert.strictEqual(s.state().request, null);
		assert.notStrictEqual(s.state().state, "permission");
	}
});

test("a garbage answer or one for another request is not a yes", async () => {
	const s = session("garbage");
	const result = s.run("rm -rf build");
	const req = await until(() => s.state().request);
	answer("some-old-request", '{"decision":"allow"}');
	for (const body of ["{", '{"decision":true}', '{"decision":"ALLOW"}', "null"]) {
		answer(req.id, body);
		await wait(250);
		assert.strictEqual(s.dialogs[0].closed, false, body);
	}
	s.dialogs[0].type("No");
	assert.deepStrictEqual(await result, DENIED);
	fs.rmSync(path.join(answers, "some-old-request.json"));
});

test("parallel commands ask one at a time, each with its own request", async () => {
	const s = session("queue");
	const first = s.run("rm -rf a"), second = s.run("rm -rf b");
	const a = await until(() => s.state().request);
	await wait(50);
	assert.strictEqual(s.dialogs.length, 1);
	answer(a.id, '{"decision":"allow"}');
	assert.strictEqual(await first, undefined);
	const b = await until(() => s.state().request?.command === "rm -rf b" && s.state().request);
	assert.notStrictEqual(b.id, a.id);
	s.dialogs[1].type("No");
	assert.deepStrictEqual(await second, DENIED);
});

test("no terminal, a broken dialog and an aborted run all block", async () => {
	assert.strictEqual((await session("headless", { hasUI: false }).run("sudo ls")).block, true);
	const broken = session("broken", { ui: { select() { throw new Error("no tty"); } } });
	assert.strictEqual((await broken.run("sudo ls")).block, true);
	const stop = new AbortController();
	const s = session("aborted", { signal: stop.signal });
	const result = s.run("sudo ls");
	await until(() => s.state().request);
	stop.abort();
	assert.deepStrictEqual(await result, DENIED);
});

test("a new session sweeps old answers", async () => {
	answer("orphan", '{"decision":"allow"}');
	const old = new Date(Date.now() - 120_000);
	fs.utimesSync(path.join(answers, "orphan.json"), old, old);
	const s = session("sweep");
	await s.handlers.session_start({}, s.ctx);
	assert.deepStrictEqual(fs.readdirSync(answers), []);
});
