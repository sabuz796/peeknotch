# PeekNotch

The language of the menu bar app and its Pi extension: how one live coding-agent session is reported, ranked, and announced.

## Language

**Session state vocabulary**:
The small wall of states a session can be reported in: idle, thinking, tool, permission, done. One wall, fixed names, written by the extension and read by the app. Nothing outside this set is displayable.
_Avoid_: status, mode, phase

**Session reading**:
The single act of interpreting one session file right now: its effective state, glyphs, labels, tooltip parts, and the cue the transition owes. Once per session, produced by the SessionReading module.
_Avoid_: evaluation, assessment, render

**Lead session**:
The one session the menu bar item shows when several are live, picked by the reading rule of the SessionReading module: permission outranks working, working outranks idle, ties break by recency.
_Avoid_: top session, current session, priority session

**Bot**:
The animated mark that stands for the lead session: in the menu bar or on the notch bar, one at a time, and on the Touch Bar. Drawn from a bot state, never from the session state directly.
_Avoid_: icon, π, mascot

**Bot state**:
What the bot plays: working (thinking or tool), waiting (permission), idle (everything else), and done, the one happy hop owed to a finished turn's cue rather than to any session state. Mapped from the effective state in one place, the SessionReading module.
_Avoid_: mode, status, animation

**Orb**:
The ball of moving dots on a session's row, in the Now view and the notch bar. Its motion tells thinking, running a command, looking things up, editing, using a browser or app, shortening the chat, work left in the background, waiting and idle apart. Mapped from the effective state and the label in the SessionReading module.
_Avoid_: spinner, loader, dot

**Badge**:
The coloured mark on the top-right corner of a bot or an orb: a red ! while its session is waiting, a green tick for a few seconds after a session's done cue. Decided in the SessionReading module; waiting outranks a recent finish.
_Avoid_: dot, indicator, notification

**Notch bar**:
The black bar at the top centre of the screen, around the notch or in its place. Closed, it shows the bot and the working count; open, every session, a finished session's card, or the question of a permission request.
_Avoid_: island, overlay, popup

**Card**:
One session up close in the notch bar: the start of Pi's latest reply, and a button that opens its terminal. A finished turn opens its session's card by itself; the others' have no reply on them.
_Avoid_: detail view, popover, preview

**Limit**:
How much of a plan's allowance is used, and when it starts over: Claude's 5-hour and weekly ones, asked from the `claude` command, and Codex's monthly, or 5-hour and weekly ones, read from its logs. Shown under the sessions.
_Avoid_: quota, usage, budget

**Reset**:
The moment a limit starts over: its time has passed and, for Claude, the `claude` command reports the next one. Told once, when someone is there to see it.
_Avoid_: refresh, renewal

**Now view**:
The panel view of the live sessions, one row each, waiting first, then working, then idle, ties by recency, the idle ones past the third row or two hours folded into one line and gone after a day, with today's totals beneath.
_Avoid_: session list, home

**Agent**:
Who did the work a number stands for: Pi, Claude Code, Codex, OpenCode or Antigravity (each CLI and app together). Each has one colour wherever it is counted.
_Avoid_: source, provider

**Dashboard**:
The panel view of usage over a chosen range: tokens, days, and the ranked models, projects, languages and tools. For one **agent** or all together. Built from the session transcripts of Pi, Claude Code, Codex and Antigravity and the database of OpenCode, and kept in the dashboard cache, never from state files.
_Avoid_: stats, usage tab

**Reported state**:
The state a session's file reported on the previous reading, kept by the app per session id. Reported state is what makes transitions audible; a session seen for the very first time is never announced.
_Avoid_: last state, previous state, before-state

## Protocol terms

**State file**:
One JSON file in `~/.pi/statusbar/state.d/`, one per session, written atomically by the extension and read by the app. The only inter-process medium. Named by the session id.
_Avoid_: session file, state.d file

**Permission request**:
A risky command held until the user answers, carried in the state file as `request` with its own id. Asked in the terminal and the notch bar at once; the first answer wins.
_Avoid_: approval, prompt

**Answer file**:
The app's allow or deny for one permission request, in `answers.d/`, named by the request id. Collected and deleted by the extension.
_Avoid_: response, reply file

**State directory**:
The 0700 folder `~/.pi/statusbar` and its `state.d/`, the keeper of state files, the log, markers and the dashboard cache. Private to the user's account.
_Avoid_: statusbar folder, data dir

**Marker**:
A small file at the state directory root that carries a cross-process instruction: the focus refresh marker (redetect your pane), the quit intent (do not relaunch the app). Written and consumed by both sides under the same-user protocol.
_Avoid_: signal file, flag file
