/**
 * PeekNotch - menu bar companion extension.
 *
 * Listens to Pi lifecycle events and mirrors the current session state into
 * one tiny JSON file per session:
 *
 *   ~/.pi/statusbar/state.d/<sessionId>.json
 *
 * A separate Swift menu bar app polls that folder and renders the icon,
 * timer, and session list. Files are the whole protocol: they survive
 * crashes, support many sessions at once, and need no socket or port.
 *
 * State file schema (all fields always present):
 * {
 *   state:      "idle" | "thinking" | "tool" | "permission" | "done",
 *   label:      "Thinking…" | "Editing" | "Running command" | … (menu text),
 *   project:    "my-app" (basename of cwd),
 *   cwd:        "/Users/you/my-app",
 *   sessionId:  "<pi session id>",
 *   sessionName:"my fix" (pi session name, may be ""),
 *   firstMessage:"fix the login" (start of the first prompt, names an unnamed session, may be ""),
 *   lastMessage:"I changed the rule" (start of Pi's latest reply, may be ""),
 *   term_program: "iTerm.app" | "" (for click-to-focus, may be ""),
 *   pid:        12345 (this pi process; the app uses kill(pid,0) for liveness),
 *   startedAt:  1730000000 (unix sec the turn began, 0 = no clock),
 *   request:    { id, command } while a risky command waits for a yes, else null,
 *   ts:         1730000005 (unix sec of this write)
 * }
 *
 * A risky bash command (see isRisky) is held until the user answers, in the
 * terminal or in the app, which writes answers.d/<request id>.json.
 *
 * Install: nothing manual. The app bundles this file and writes it to
 * ~/.pi/agent/extensions/ on launch; start or restart a Pi session so Pi loads
 * it. Copy it by hand only if you want the extension without the app.
 * Uninstall: remove the app first, then this file and ~/.pi/statusbar; the app
 * reinstalls the extension on every launch, so it only stays gone once the app
 * is gone.
 */

import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { spawn, execFile, execFileSync } from "node:child_process";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const BUNDLE_ID = "io.github.sabuz796.pistatusbar";

const DIR = path.join(os.homedir(), ".pi", "statusbar");
const STATE_DIR = path.join(DIR, "state.d");
// The app's answers to permission requests, one file per request id.
const ANSWER_DIR = path.join(DIR, "answers.d");
const QUIT_MARKER = path.join(DIR, "quit-intent");
// The app drops {ts} here when a click-to-focus exits nonzero, which means
// the state file's pane id has probably gone stale.
const REFRESH_MARKER = path.join(DIR, "refresh-pane");
// One log file shared with the Swift app (logFilePath there). JSON lines,
// one record per event: {ts, level, source, event, ...fields}. Rotated at the
// cap so disk usage stays bounded.
const LOG_PATH = path.join(DIR, "log.jsonl");
const LOG_CAP_BYTES = 256 * 1024;

const TOOL_LABELS: Record<string, string> = {
	bash: "Running command",
	powershell: "Running command",
	edit: "Editing",
	write: "Writing",
	read: "Reading",
	grep: "Searching",
	find: "Searching",
	ls: "Browsing files",
	git: "Git operation",
	npm: "Running npm",
	npx: "Running npx",
	pnpm: "Running pnpm",
	yarn: "Running yarn",
	python: "Running Python",
	node: "Running Node.js",
	docker: "Docker operation",
};

type State = "idle" | "thinking" | "tool" | "permission" | "done";

interface PermissionRequest {
	id: string;
	command: string;
}

interface StatusFile {
	state: State;
	label: string;
	project: string;
	cwd: string;
	sessionId: string;
	sessionName: string;
	firstMessage: string;
	lastMessage: string;
	term_program: string;
	terminalApp: string;
	terminalWindowId: string;
	terminalWorkspaceId: string;
	pid: number;
	startedAt: number;
	request: PermissionRequest | null;
	ts: number;
}

const safeId = (s: string): string =>
	String(s || "").replace(/[^A-Za-z0-9_.-]/g, "").slice(0, 64) || "unknown";

// The state files name projects and working directories, so another account on
// the machine must not read them. mode applies only to a directory it creates,
// so an existing one is set again.
function privateDir(dir: string): void {
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	fs.chmodSync(dir, 0o700);
}

function log(level: "info" | "warn" | "error", event: string, fields: Record<string, unknown> = {}): void {
	try {
		try {
			if (fs.statSync(LOG_PATH).size > LOG_CAP_BYTES) {
				// rename replaces the old .1 in one step. Removing it first lets
				// the app delete the generation this one just moved.
				fs.renameSync(LOG_PATH, LOG_PATH + ".1");
			}
		} catch {}
		const rec = { ts: new Date().toISOString(), level, source: "extension", event, ...fields };
		privateDir(DIR);
		fs.appendFileSync(LOG_PATH, JSON.stringify(rec) + "\n");
	} catch {}
}

// Last non-prompt state per session. A blocking UI dialog (project-trust
// prompt, permission select, …) can open with NO run active; when it closes,
// ui_prompt_end must restore whatever was there before - not blindly write
// "thinking", which froze the icon on a clock-less thinking state forever.
const lastGood = new Map<string, { state: State; label: string; startedAt: number }>();
// Sessions with a UI prompt open: the beat must not clobber "permission".
const prompting = new Set<string>();
// Sessions whose chat is being shortened: the beat must not say "thinking".
const compacting = new Set<string>();
// How each session's first prompt starts: what tells unnamed sessions apart.
const firstMessages = new Map<string, string>();
// The start of Pi's latest reply.
const lastMessages = new Map<string, string>();
// The risky command each session is asking about, if any.
const requests = new Map<string, PermissionRequest>();

// Heartbeat: a working state is refreshed every 30s so the app can treat a
// stale timestamp as a dead/stuck session after ~3 missed beats instead of
// waiting out the old 15-minute cap. A long model think emits no events, so
// without this the timestamp would legitimately go stale mid-turn.
const HEARTBEAT_MS = 30_000;
const lastCtx = new Map<string, ExtensionContext>();
let beat: ReturnType<typeof setInterval> | null = null;

function stopBeatIfIdle(): void {
	if (!beat) return;
	// Another session may still be working; only stop when none is.
	for (const s of lastGood.values()) {
		if (s.state === "thinking" || s.state === "tool") return;
	}
	clearInterval(beat);
	beat = null;
}

function sessionIdOf(ctx: ExtensionContext): string {
	try {
		const id = ctx.sessionManager.getSessionId();
		if (id) return safeId(String(id));
	} catch {}
	return "unknown";
}

const oneLine = (text: string, max: number): string => [...text.replace(/\s+/g, " ").trim()].slice(0, max).join("");

function textOf(message: unknown, role: string): string {
	const m = message as { role?: unknown; content?: unknown } | undefined;
	if (m?.role !== role) return "";
	return typeof m.content === "string" ? m.content
		: Array.isArray(m.content) ? m.content.map((c) => (c?.type === "text" ? c.text : "")).join(" ") : "";
}

// The start of Pi's reply on one line, "" for anything else. Marks that only
// make sense at the start of a line go; `code` and **bold** stay for the app.
export function replyStart(message: unknown): string {
	return oneLine(textOf(message, "assistant").replace(/^[ \t]*(```.*|#+\s|[-*]\s)/gm, ""), 300);
}

// ~/a or /a/b/c and longer, spaces escaped as terminals drop them. /api/users
// is short and may be a web route, so it stays.
const LONG_PATH = /(?<=^|[\s"'`(])(?:~|\/(?:\\.|[^\s\\\/"'`)])+\/(?:\\.|[^\s\\\/"'`)])+)(?:\/(?:\\.|[^\s\\\/"'`)])+)*\/((?:\\.|[^\s\\\/"'`)])+)\/?/g;

// The start of a user message on one line, "" for anything else. Pi expands a
// skill command into the whole skill, so that is put back as it was typed. A
// path is only its last part, or a dropped file would fill the whole name.
export function promptStart(message: unknown): string {
	const typed = textOf(message, "user").replace(/^<skill name="([^"]+)"[\s\S]*?<\/skill>/, "/skill:$1");
	const short = typed.replace(LONG_PATH, (_path, last: string) => last.replace(/\\(.)/g, "$1"));
	return oneLine(short, 80);
}

function statePath(id: string): string {
	return path.join(STATE_DIR, id + ".json");
}

// Throws for a pipe too: reading one waits for ever, and Pi with it.
function readJson(file: string): any {
	if (!fs.statSync(file).isFile()) throw new Error("not a file");
	return JSON.parse(fs.readFileSync(file, "utf8"));
}

function readPrev(id: string): Partial<StatusFile> {
	try {
		return readJson(statePath(id)) ?? {}; // "null" is JSON too
	} catch {
		return {};
	}
}

function writeAtomic(file: string, obj: StatusFile): void {
	const tmp = file + "." + process.pid + ".tmp";
	try {
		privateDir(DIR);
		privateDir(STATE_DIR);
		fs.writeFileSync(tmp, JSON.stringify(obj));
		fs.renameSync(tmp, file);
	} catch (e) {
		// A failed write leaves the temp file behind, so drop it.
		try {
			fs.rmSync(tmp, { force: true });
		} catch {}
		log("error", "state-write-failed", { message: String(e) });
	}
}

function pidAlive(pid: number): boolean {
	if (!pid || pid <= 0) return false;
	try {
		process.kill(pid, 0);
		return true;
	} catch {
		return false;
	}
}

// NOTE: process.pid here IS the Pi process because the extension runs
// inside Pi's Node.js process space. If the extension ever runs out-of-process,
// this would need to derive the actual Pi PID from Pi's API.
// The check runs on every Pi event and the answer rarely changes, so cache
// it for a few seconds.
let appCacheAt = 0;
let appCacheVal = false;

// Far longer than ps, tmux or cmux ever need.
const PROBE_TIMEOUT_MS = 5000;

// The PID file is the source of truth: the Swift app writes its PID on
// startup and removes it on exit. A pgrep by bundle id cannot work here,
// because the running process command line is the app binary path
// (/Applications/PeekNotch.app/Contents/MacOS/PiStatusBar), not the
// bundle id. The pid must still be the app's: the file survives a crash,
// and macOS could hand the number to an unrelated process, which would
// block the relaunch for as long as that process lives.
function appRunning(): boolean {
	if (Date.now() - appCacheAt < 5000) return appCacheVal;
	let result = false;
	try {
		const pid = readJson(path.join(DIR, "app.pid"));
		if (pid && pidAlive(pid)) {
			const comm = execFileSync("ps", ["-o", "comm=", "-p", String(pid)], { encoding: "utf8", timeout: PROBE_TIMEOUT_MS });
			result = comm.includes("PiStatusBar");
		}
	} catch {}
	appCacheAt = Date.now();
	appCacheVal = result;
	return result;
}

// Best-effort relaunch: a session with live state but no app to show it
// brings the app back (install-while-open, crash, …). Skipped after an
// explicit menu Quit (quit-intent marker) - a new session_start clears it.
function ensureAppRunning(): void {
	try {
		if (fs.existsSync(QUIT_MARKER)) return;
		if (appRunning()) return;
		spawn("open", ["-g", "-b", BUNDLE_ID], { stdio: "ignore", detached: true }).unref();
	} catch {}
}

// Drop files left by dead sessions (crash, kill -9): they would otherwise
// pin a stale icon forever. Live files are untouched.
function sweepStale(): void {
	let files: string[] = [];
	try {
		files = fs.readdirSync(STATE_DIR).filter((f) => f.endsWith(".json"));
	} catch {
		return;
	}
	for (const f of files) {
		const full = path.join(STATE_DIR, f);
		const sid = f.slice(0, -5); // remove .json
		let o: any;
		try {
			o = readJson(full);
		} catch {
			// Could be a file being written; never delete on a parse failure
			log("warn", "unreadable-state-file", { file: f });
			continue;
		}
		if (!pidAlive(o?.pid)) {
			// Delete file and clean up maps
			lastCtx.delete(sid);
			lastGood.delete(sid);
			try { fs.rmSync(full, { force: true }); } catch {}
		}
	}
}

// Answers nobody collected: the terminal won the race, or Pi died waiting.
function sweepAnswers(): void {
	try {
		for (const f of fs.readdirSync(ANSWER_DIR)) {
			const full = path.join(ANSWER_DIR, f);
			if (Date.now() - fs.statSync(full).mtimeMs > 60_000) fs.rmSync(full, { force: true });
		}
	} catch {}
}

function writeState(
	ctx: ExtensionContext,
	pi: ExtensionAPI,
	state: State,
	label: string,
	opts: { freshClock?: boolean; remember?: boolean; clock?: number } = {},
): void {
	const id = sessionIdOf(ctx);
	const prev = readPrev(id);
	const cwd = ctx.cwd || (typeof prev.cwd === "string" ? prev.cwd : "");
	const now = Math.floor(Date.now() / 1000);
	let sessionName = "";
	try {
		sessionName = pi.getSessionName() || "";
	} catch {}
	// A working state must never carry a zero clock (that froze the spinner
	// with no timer): start it when none is running.
	const prevClock = typeof prev.startedAt === "number" ? prev.startedAt : 0;
	const startedAt =
		state === "thinking" || state === "tool"
			? (opts.clock ?? (opts.freshClock || !prevClock ? now : prevClock))
			: 0;
	const out: StatusFile = {
		state,
		label,
		project: cwd ? path.basename(cwd) : (typeof prev.project === "string" ? prev.project : ""),
		cwd,
		sessionId: id,
		sessionName,
		firstMessage: firstMessages.get(id) ?? "",
		lastMessage: lastMessages.get(id) ?? "",
		term_program: process.env.TERM_PROGRAM || "",
		terminalApp: typeof prev.terminalApp === "string" ? prev.terminalApp : "",
		terminalWindowId: typeof prev.terminalWindowId === "string" ? prev.terminalWindowId : "",
		terminalWorkspaceId: typeof prev.terminalWorkspaceId === "string" ? prev.terminalWorkspaceId : "",
		pid: process.pid,
		startedAt,
		request: state === "permission" ? (requests.get(id) ?? null) : null,
		ts: now,
	};
	if (opts.remember ?? true) {
		lastGood.set(id, { state, label, startedAt });
		compacting.delete(id);
	}
	writeAtomic(statePath(id), out);
	lastCtx.set(id, ctx);
	if (state === "thinking" || state === "tool") {
		if (!beat) {
			beat = setInterval(() => {
				for (const [sid, sctx] of lastCtx) {
					if (prompting.has(sid) || compacting.has(sid)) continue;
					const g = lastGood.get(sid);
					if (!g || (g.state !== "thinking" && g.state !== "tool")) continue;
					writeState(sctx, pi, g.state, g.label, { remember: false });
				}
			}, HEARTBEAT_MS);
			// Must not hold the runtime open on its own.
			beat.unref?.();
		}
	} else {
		// Work ended: an idle Pi must not keep a 30s timer alive for its whole life.
		stopBeatIfIdle();
	}
}


// Pure parsers for pane detection: one grammar for "which pane owns this
// process", no processes involved. Exported for the state machine test.
export type PaneHint = { app: string; paneId: string; workspaceId?: string } | null | undefined;

export function paneFromTmux(out: string, ancestors: number[],
	app: string): { app: string; paneId: string } | null {
	for (const line of out.split("\n")) {
		const [paneId, panePid] = line.trim().split(/\s+/);
		if (paneId && panePid && ancestors.includes(Number(panePid))) return { app, paneId };
	}
	return null;
}

// Rex names the pane in the environment. TERM_PROGRAM must agree: another
// terminal started from a Rex pane inherits REX_BLOCK.
export function paneFromRex(env: NodeJS.ProcessEnv): { app: string; paneId: string } | null {
	return env.TERM_PROGRAM === "rex" && env.REX_BLOCK ? { app: "Rex", paneId: env.REX_BLOCK } : null;
}

export function paneFromCmux(out: string): { app: string; paneId: string; workspaceId?: string } | null {
	try {
		const json = JSON.parse(out);
		const caller = json?.caller ?? {};
		const paneRef = typeof caller?.pane_ref === "string" ? caller.pane_ref : "";
		const workspaceRef = typeof caller?.workspace_ref === "string" ? caller.workspace_ref : "";
		if (paneRef) return { app: "cmux", paneId: paneRef, workspaceId: workspaceRef };
	} catch {}
	return null;
}

// Pane ids go stale when a pane is killed or moved. Re-detect periodically
// and rewrite the terminal fields of the state files this process owns, so
// click-to-focus follows. The refresh marker from the app re-detects early.
const PANE_TICK_MS = 3000;
const PANE_RECHECK_MS = 30_000;
let paneTimer: ReturnType<typeof setInterval> | null = null;
let lastPaneCheck = 0;

// Detection is async (execFile): a slow or hung ps/tmux must not block the Pi
// process it runs inside, both at startup and on the 3 s pane tick.
// execOut resolves nil on any error (binary missing, nonzero exit), an empty
// string for a command that ran and produced nothing. One that hangs is ended:
// the pane tick would leave another behind every time.
export function execOut(cmd: string, args: string[], timeout = PROBE_TIMEOUT_MS): Promise<string | null> {
	return new Promise((resolve) => {
		execFile(cmd, args, { encoding: "utf8", timeout, killSignal: "SIGKILL" }, (err, stdout) => resolve(err ? null : String(stdout)));
	});
}

async function detectPaneAsync(): Promise<PaneHint | null | undefined> {
	// One ps lists the whole process table; walk it in memory instead of one
	// ps spawn per ancestor.
	const table = await execOut("ps", ["-axo", "pid=,ppid="]);
	if (table === null) {
		// The one probe every branch depends on failed; the answer would be
		// noise, not an observation of "left the multiplexer".
		return undefined;
	}
	const parentOf = new Map<number, number>();
	for (const line of table.split("\n")) {
		const [pidText, ppidText] = line.trim().split(/\s+/);
		const child = Number(pidText);
		const parent = Number(ppidText);
		if (child > 0 && parent > 0) parentOf.set(child, parent);
	}
	// Collect ancestor pids, closest first.
	const ancestors: number[] = [];
	let pid = process.pid;
	for (let i = 0; i < 16; i++) {
		const ppid = parentOf.get(pid);
		if (!ppid || ppid === pid) break;
		ancestors.push(ppid);
		pid = ppid;
	}
	if (ancestors.length === 0) return null;

	const tmuxOut = await execOut("tmux", ["list-panes", "-a", "-F", "#{pane_id} #{pane_pid}"]);
	const tmux = tmuxOut ? paneFromTmux(tmuxOut, ancestors, "tmux") : null;
	if (tmux) return tmux;
	const rex = paneFromRex(process.env);
	if (rex) return rex;
	const cmux = paneFromCmux((await execOut("cmux", ["identify"])) ?? "");
	if (cmux) return cmux;
	return null;
}

function patchWith(pane: PaneHint): void {
	const app = pane ? pane.app : "";
	const paneId = pane ? pane.paneId : "";
	const workspaceId = pane?.workspaceId ?? "";
	for (const id of lastCtx.keys()) {
		const prev = readPrev(id);
		// Only files this process owns; another Pi process patches its own.
		if (prev.pid !== process.pid) continue;
		if (prev.terminalApp === app && prev.terminalWindowId === paneId
			&& prev.terminalWorkspaceId === workspaceId) continue;
		if (typeof prev.state !== "string") continue;
		writeAtomic(statePath(id), { ...prev, terminalApp: app, terminalWindowId: paneId,
			terminalWorkspaceId: workspaceId, ts: Math.floor(Date.now() / 1000) } as StatusFile);
		log("info", "pane-updated", { sessionId: id, paneId: paneId || "(none)" });
	}
}

async function patchPaneFieldsAsync(): Promise<void> {
	const pane = await detectPaneAsync();
	// undefined = the probe itself failed. Writing then would blank a pane the
	// panel's click-to-focus depends on, over a result we know is garbage, so
	// the last known pane survives until a probe that actually answered.
	if (pane === undefined) return;
	patchWith(pane);
}

function paneTick(): void {
	// Immediate refresh requested by the app. The marker names the session;
	// a sibling Pi process must leave it for the real owner (matched by the
	// pid inside that session's own state file), unless the session is gone
	// or the marker is too old to be worth waiting for.
	let raw: any = null;
	try { raw = readJson(REFRESH_MARKER); } catch {}
	if (raw) {
		const sid = typeof raw.sessionId === "string" ? safeId(raw.sessionId) : "";
		let ours = sid === "";
		if (!ours) {
			const prev = readPrev(sid);
			ours = prev.pid === process.pid || !fs.existsSync(statePath(sid));
			const ts = typeof raw.ts === "number" ? raw.ts : 0;
			if (Math.floor(Date.now() / 1000) - ts > 15) ours = true;
		}
		if (ours) {
			try { fs.rmSync(REFRESH_MARKER, { force: true }); } catch {}
			lastPaneCheck = Date.now();
			void patchPaneFieldsAsync();
			return;
		}
	}
	if (Date.now() - lastPaneCheck >= PANE_RECHECK_MS) {
		lastPaneCheck = Date.now();
		void patchPaneFieldsAsync();
	}
}

function startPaneTimer(): void {
	if (paneTimer) return;
	paneTimer = setInterval(paneTick, PANE_TICK_MS);
	// Must not hold the runtime open on its own.
	paneTimer.unref?.();
}

// Commands worth a yes first: recursive rm, sudo, and chmod/chown 777. Matched
// on the text, so it is a safety net against accidents, not a sandbox.
// `--rm` is not rm, and sudo counts only where a command can start: at the
// start, after a separator or an opening quote, or behind a word that runs one.
// Each command is looked at from its first such word on, and only once: a search
// from every word would hold up Pi for minutes on a very long one.
function after(command: string, word: RegExp): string {
	const at = command.search(word);
	return at < 0 ? "" : command.slice(at);
}

export function isRisky(text: string): boolean {
	// A line continued with a backslash is one command, and so is one with a ";" that a backslash made plain.
	const joined = text.replace(/\\([^])/g, (pair, c) => (c === "\n" ? " " : ";&|".includes(c) ? "_" : pair));
	// 1024 is the longest path macOS takes.
	return joined.split(/[;&|\n]/).some((c) =>
		/\s(?:-(?=[a-z]*r)[a-z]+|--recursive)\b/i.test(after(c, /(?<![-\w])rm\b/i))
		|| /777/.test(after(c, /\b(?:chmod|chown)\b/i))
		|| /(?<=(?:^|[(){`"'!]|\b(?:if|then|elif|else|do|while|until)\s)\s*(?:\w+=\S*\s+)*(?:\/\S{0,1024}\/|\\)?)sudo\s+\S/i.test(c)
		|| /\s(?:\/\S*\/|\\)?sudo\s+\S/i.test(after(c, /\b(?:xargs|env|exec|command|time|timeout|nice|nohup|ssh|eval|watch|parallel|caffeinate|setsid|stdbuf)\b/i)));
}

// The command as text you can trust: characters that hide or reorder what is on
// screen are spelled out, as NotchRules.visible does in the notch bar.
export function visible(command: string): string {
	return command.replace(/[\p{Cc}\p{Cf}]/gu, (c) =>
		c === "\n" || c === "\t" ? c : `\\u{${c.codePointAt(0)!.toString(16).toUpperCase()}}`);
}

const ANSWER_POLL_MS = 200;

// The app's answer to this request, or undefined while there is none. Only the
// two exact words count; anything else is not an answer.
function takeAnswer(id: string): boolean | undefined {
	const file = path.join(ANSWER_DIR, id + ".json");
	let decision: unknown;
	try {
		decision = readJson(file)?.decision;
	} catch {
		return undefined;
	}
	// This runs in a timer, where an error would end Pi. sweepAnswers gets it later.
	try { fs.rmSync(file, { force: true }); } catch {}
	return decision === "allow" ? true : decision === "deny" ? false : undefined;
}

// Ask in the terminal and in the app at once. The first answer wins and closes
// the other: an app answer aborts the dialog, a terminal answer clears the
// request from the state file. Esc, an abort or a dialog error mean no.
async function askPermission(pi: ExtensionAPI, ctx: ExtensionContext, command: string): Promise<boolean> {
	const sid = sessionIdOf(ctx);
	const request = { id: randomUUID(), command };
	const dialog = new AbortController();
	let answer: boolean | undefined;
	const poll = setInterval(() => {
		answer ??= takeAnswer(request.id);
		if (answer !== undefined) dialog.abort();
	}, ANSWER_POLL_MS);
	try {
		requests.set(sid, request);
		const signal = ctx.signal ? AbortSignal.any([ctx.signal, dialog.signal]) : dialog.signal;
		// "No" comes first, so an Enter typed as the dialog opens is not a yes.
		const choice = ctx.ui.select(`Risky command:\n\n  ${visible(command)}\n\nAllow it?`, ["No", "Yes"], { signal });
		// ui_prompt_start writes this too, but not when another dialog is already open.
		writeState(ctx, pi, "permission", "Awaiting input", { remember: false });
		const typed = await choice;
		const allowed = typed === undefined ? answer === true && !ctx.signal?.aborted : typed === "Yes";
		log("info", "permission-answered", { sessionId: sid, allowed, from: typed === undefined && answer !== undefined ? "app" : "terminal" });
		return allowed;
	} finally {
		clearInterval(poll);
		requests.delete(sid);
		takeAnswer(request.id);
		// Another dialog is still open: keep waiting, but without this request.
		if (prompting.has(sid)) writeState(ctx, pi, "permission", "Awaiting input", { remember: false });
	}
}

export default function (pi: ExtensionAPI) {
	const safe = (fn: (ctx: ExtensionContext, event: unknown) => void) => async (event: unknown, ctx: ExtensionContext) => {
		try {
			fn(ctx, event);
		} catch (e) {
			log("warn", "handler-failed", { message: String(e) });
		}
	};

	pi.on(
		"session_start",
		safe((ctx) => {
			// A new session voids a prior explicit Quit.
			try {
				fs.rmSync(QUIT_MARKER, { force: true });
			} catch {}
			sweepStale();
			sweepAnswers();
			// Seed an idle file: shows the session as soon as it is open, and
			// clears any frozen state from a resume.
			const id = sessionIdOf(ctx);
			const cwd = ctx.cwd || "";
			const now = Math.floor(Date.now() / 1000);
			let sessionName = "";
			try {
				sessionName = pi.getSessionName() || "";
			} catch {}
			try {
				// A resumed or reloaded session already has its first prompt and
				// Pi's last reply.
				for (const e of ctx.sessionManager.getEntries()) {
					if (e.type !== "message") continue;
					const start = promptStart(e.message), reply = replyStart(e.message);
					if (start && !firstMessages.has(id)) firstMessages.set(id, start);
					if (reply) lastMessages.set(id, reply);
				}
			} catch {}
			writeAtomic(statePath(id), {
				state: "idle",
				label: "",
				project: cwd ? path.basename(cwd) : "",
				cwd,
				sessionId: id,
				sessionName,
				firstMessage: firstMessages.get(id) ?? "",
				lastMessage: lastMessages.get(id) ?? "",
				term_program: process.env.TERM_PROGRAM || "",
				terminalApp: "",
				terminalWindowId: "",
				terminalWorkspaceId: "",
				pid: process.pid,
				startedAt: 0,
				request: null,
				ts: now,
			});
			ensureAppRunning();
			startPaneTimer();
			// Record which multiplexer pane owns this session, if any, the same
			// way the pane tick does. Empty values keep the panel row read-only,
			// which is the safe default.
			lastCtx.set(id, ctx);
			void patchPaneFieldsAsync();
		}),
	);

	// A run starts: fresh clock, real activity.
	const onRunStart = (ctx: ExtensionContext) => {
		writeState(ctx, pi, "thinking", "Thinking…", { freshClock: true });
		ensureAppRunning();
	};
	pi.on("agent_start", safe(onRunStart));

	// The first prompt arrives after the run started: show it now, not at the
	// next tool call. A reply is followed at once by a tool call or the end of
	// the run, and that write carries it.
	pi.on("message_end", async (event, ctx) => {
		try {
			const id = sessionIdOf(ctx);
			const reply = replyStart(event.message);
			if (reply) lastMessages.set(id, reply);
			const start = firstMessages.has(id) ? "" : promptStart(event.message);
			if (!start) return;
			firstMessages.set(id, start);
			writeState(ctx, pi, "thinking", "Thinking…");
		} catch {}
	});

	// Later turns / tool round-trips: thinking, keep the turn clock.
	pi.on(
		"turn_start",
		safe((ctx) => writeState(ctx, pi, "thinking", "Thinking…")),
	);
	// Skip nested ends too: the parent tool is still running.
	pi.on("tool_execution_end", async (event, ctx) => {
		try {
			if (event.parentToolCallId) return;
			writeState(ctx, pi, "thinking", "Thinking…");
		} catch {}
	});

	// Tool starts: label per tool, keep the clock. Skip nested calls
	// (parentToolCallId set) - the parent tool already owns the label.
	pi.on("tool_execution_start", async (event, ctx) => {
		try {
			if (event.parentToolCallId) return;
			const name = event.toolName || "";
			writeState(ctx, pi, "tool", Object.hasOwn(TOOL_LABELS, name) ? TOOL_LABELS[name] : name ? `Using ${name}` : "Using tool");
		} catch {}
	});

	// Hold a risky command until the user allows it. One question at a time:
	// parallel calls queue. Anything that goes wrong here blocks the command.
	let asking: Promise<unknown> = Promise.resolve();
	pi.on("tool_call", async (event, ctx) => {
		if (event.toolName !== "bash") return undefined;
		const command = String((event.input as { command?: unknown }).command ?? "");
		if (!isRisky(command)) return undefined;
		if (!ctx.hasUI) return { block: true, reason: "Risky command blocked: there is no terminal to ask in" };
		const turn = asking.then(() => askPermission(pi, ctx, command));
		asking = turn.catch(() => {});
		try {
			return (await turn) ? undefined : { block: true, reason: "The user denied this command" };
		} catch (e) {
			log("error", "permission-ask-failed", { message: String(e) });
			return { block: true, reason: "Risky command blocked: asking for permission failed" };
		}
	});

	// Blocking UI prompt (confirm/select): Pi waits on the user. Not
	// remembered: ui_prompt_end restores lastGood instead.
	pi.on(
		"ui_prompt_start",
		safe((ctx) => {
			prompting.add(sessionIdOf(ctx));
			writeState(ctx, pi, "permission", "Awaiting input", { remember: false });
			// In the menu bar the app quits after 5 idle minutes; a prompt must bring it back.
			ensureAppRunning();
		}),
	);
	const restore = (ctx: ExtensionContext) => {
		const g = lastGood.get(sessionIdOf(ctx));
		// "done" marks the moment a run finished, not a state to come back to:
		// restoring it makes the app read permission -> done as a new finish.
		if (!g || g.state === "done") writeState(ctx, pi, "idle", "");
		else writeState(ctx, pi, g.state, g.label, { clock: g.startedAt });
	};
	pi.on("ui_prompt_end", async (_event, ctx) => {
		try {
			prompting.delete(sessionIdOf(ctx));
			ensureAppRunning();
			restore(ctx);
		} catch {}
	});

	// Pi shortens a long chat, by itself or on /compact. Without heartbeats: a
	// Pi that never says it ended reads as idle after the app's 3 minute cap.
	pi.on(
		"session_before_compact",
		safe((ctx) => {
			compacting.add(sessionIdOf(ctx));
			writeState(ctx, pi, "tool", "Shortening the chat", { remember: false });
		}),
	);
	pi.on("session_compact", safe(restore));
	pi.on("session_compact_failed", safe(restore));

	// Full run settled. aborted (Esc) → idle, else done.
	pi.on("agent_settled", async (event, ctx) => {
		try {
			if (event.aborted) writeState(ctx, pi, "idle", "");
			else writeState(ctx, pi, "done", "Done");
		} catch {}
	});

	// A /name rename must reach an idle session's file now, not at its next
	// write. Only the name changes, so a prompt's permission state and the
	// turn clock survive; a shut-down session (no file) stays gone.
	pi.on(
		"session_info_changed",
		safe((ctx) => {
			const id = sessionIdOf(ctx);
			const prev = readPrev(id);
			if (typeof prev.state !== "string") return;
			writeAtomic(statePath(id), { ...prev, sessionName: pi.getSessionName() || "",
				ts: Math.floor(Date.now() / 1000) } as StatusFile);
		}),
	);

	// Session gone: drop the file so the session leaves the aggregate.
	pi.on("session_shutdown", async (_event, ctx) => {
		try {
			const id = sessionIdOf(ctx);
			fs.rmSync(statePath(id), { force: true });
			lastCtx.delete(id);
			lastGood.delete(id);
			prompting.delete(id);
			compacting.delete(id);
			firstMessages.delete(id);
			lastMessages.delete(id);
			stopBeatIfIdle();
		} catch {}
	});
}
