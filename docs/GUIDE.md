# PeekNotch guide

Every feature, setting and fix in one place. New here? Start with the [README](../README.md).

## Using it

**The bot.** A ball with two eyes cut out of it. It sits in one place at a time: the notch bar, or the
menu bar. Pick it in the settings menu, under **Bot**. In the menu bar it is drawn in the bar's own
text colour, so it is black on a light bar and white on a dark one. Everything else in the app is black like the
notch, whether your Mac is in light or dark mode.

- **Working** (Pi is thinking or running a tool): the head is busy. It rocks, looks around, and now
  and then spins or flips. In the menu bar, the text next to it says what is happening (`Editing`, `Running command`,
  …) with a timer of how long the turn has been going. While Pi thinks, it shows a thinking word
  instead (see [Thinking words](#-thinking-words)).
- **Waiting** (Pi needs your approval): it looks up at you and hops, with a red **!** badge on
  its top-right corner until you answer.
- **Done** (a turn just finished): a few happy hops with smiling eyes and a green **✓** badge for
  about 4 seconds. A turn you stop with Esc goes straight back to idle, with no hops, badge or sound.
- **Idle**: it breathes, glances around and blinks.

With Reduce Motion on, it holds one still pose per state and only blinks.

**The panel.** Click the bot in the menu bar, or move the mouse over the notch bar and click
**Dashboard**. It has two views, **Now** and **Dashboard**. Now lists your live sessions, each with its own
small orb (badge included) whose motion shows what that session is doing, its current step and how long the turn has run. Sessions waiting for you sort to the top, and an
idle one says how long it has rested, like **Idle · 2h**. The last line
shows today's tokens and cost.

| The orb | What the session is doing |
|---|---|
| A few bright dots wander | Thinking |
| A bright spot sweeps over it | Reading or searching files or the web |
| It spins | Running a command, or another tool |
| It spins at a tilt | Editing or writing a file |
| Dots light up where it clicks | Using a browser, or an app on your Mac |
| A few large dots turn slowly | A command or an agent still runs in the background (Claude Code only) |
| It squeezes together | Shortening a long chat (Pi only) |
| Dim, with a red **!** | Waiting for you |
| It turns slowly | Idle |

The **⋯** button opens a short menu with the settings and app actions. A click on the bot in the notch bar opens the same menu:

- **Bot**: **In the Notch** (the default) or **In the Menu Bar**. The Allow and Deny buttons and the session card
  are only in the notch bar; with the bot in the menu bar you answer in the terminal. There, **Show Activity
  Text** and **Show Timer** turn the label and the timer next to the bot on or off.
  **Hide After 5 Minutes** (on by default) takes the bot away after 5 minutes with nothing
  happening, even while Pi is still open, and brings it back when Pi works or asks you something. In the
  notch bar it only hides: rest the mouse where it was and your sessions open as before.
  Turn it off to keep the bot there for as long as any session is open.
- **Sessions**: Pi, the Claude CLI and app, the Codex CLI and app, the OpenCode CLI and app, and the Antigravity CLI and app, each on or off. What is not installed is grey until it
  is, and the last one that is on stays on. **Limits**: tick the agents whose limits you want in
  the notch. Until you choose, those that have limits show. One you tick that has none, like Pi or OpenCode's
  free models, shows its tokens and cost of today instead of a bar. The cost is the normal price of those tokens, also where a
  plan pays for them. What **Sessions** does not follow is grey. **Confetti at Reset** turns the confetti on or off.
- **Touch Bar** (only on a Mac with a Touch Bar): **Show in Touch Bar** puts the bot on the
  Touch Bar or takes it away (on by default). **Show Activity Text** and **Show Timer** choose what the
  open bar shows next to the bot, separately from the menu bar.
- **Sounds**: **When Waiting**, **When Done** and **With Confetti**, three optional notification sounds. Turning one on
  plays it once, so you hear what you chose. The last one is grey while no confetti can fall.
- **Open at Login** starts the app with your Mac (off by default). Pi starts the app by itself; the others do not.
- **Help**: **Check for Updates…**, **Check Every Day** (on; turn it off and the app never goes online by itself),
  **Report a Bug…** and **About PeekNotch**.
- **Quit PeekNotch**: closes the app. The extension will not bring it back until a new Pi session
  starts.

The panel never takes the keyboard, so the app you are typing in keeps the focus. Click anywhere
outside to dismiss it. Once you have clicked inside it, ⌘D opens the Dashboard, Esc closes it and ⌘Q quits.

**Clicking a session** goes to its exact tab in Terminal, Ghostty and Rex, for every agent.

- **Terminal and Ghostty:** the first click makes macOS ask whether PeekNotch may control that app. Click **Allow**. macOS can ask again after an update.
- **Rex:** turn on **Remote Control** in Rex under Settings > General.
- **tmux, cmux and kitty:** built in, but not tested yet. cmux asks like Terminal does. kitty needs `allow_remote_control socket-only` and
  `listen_on unix:/tmp/kitty` in your `kitty.conf`.

Without that, and in iTerm, Warp, Visual Studio Code, Alacritty, WezTerm and Hyper, the terminal comes to the front on the tab it last showed.

**The notch bar.** A black bar at the top centre of the screen: around the notch on a Mac that has one,
the same shape in its place on a Mac that does not. It shows the bot and the number of working sessions.
Move the mouse over it to see every open session, also one you have not used yet, and click one to go straight
to it, in its terminal or in the Claude, Codex or OpenCode app. For Antigravity its app comes to the front.

Every session that works or waits for you is always in the list, here and in the panel. Idle ones fill it up to three rows, the latest first;
the others are behind one line, like **3 more idle**. A session idle for two hours always goes behind that line, and after 24 hours it leaves
the list until you use it again. Click the line to see them all, and again to fold them. A long list scrolls. They also fold when
the bar or the panel closes.

When a turn finishes, the bar opens by itself for 30 seconds, also over a full-screen app: only the
finished session, with the start of Pi's reply, not the others. **Open Pi**, **Open Claude**, **Open Codex**, **Open OpenCode** or **Open Antigravity** goes back to that agent, whether it runs in its
app or in a terminal. Rest the mouse on it to keep it open; **‹ All** then shows every session. It stays closed while a question or the panel is open.

Click the bot for the settings, or **Dashboard** for the panel. On a Mac without a notch it covers the middle of the menu bar, which can hide menus of an app that has many.

**Claude Code.** Sessions in the Claude CLI and in the Claude app's Code tab show up next to Pi's, each with
its own logo. Click one to open it in the Claude app, or to bring its terminal to the front. Below the sessions are your
plan's 5-hour and weekly limits: how much is used, and when each starts over. While a limit is used up, the closed
notch bar counts down to the reset. When a limit resets, the notch bar says so and confetti falls with a short fanfare; if you
are away, it waits until you are back.

When Claude ends its turn but leaves a command or an agent running, the row says **Running in background** and the
turn counts as finished only once that ends. After an hour the session rests anyway, without the finish sound or
card, because it is then most likely a server you left on.

- There is no login in this app, and it never sees yours. It reads the small status files Claude Code keeps in
  `~/.claude/sessions` and, for the Dashboard and to say which tool a busy session is using or whether something still runs
  in the background, the session files in `~/.claude/projects`. Those hold your
  conversations too, but only numbers and names are taken from them: tokens, days, models, tools, project folders
  and lines per language. What was said is never saved or shown. It changes nothing in `~/.claude`.
- For the limits it runs `claude -p "/usage"` every few minutes, which uses none of your limit. This needs the
  `claude` command, signed in to a paid plan. Without it, the bars stay hidden.
- Neither is a fixed interface of Claude Code, so an update can hide the sessions or the bars, or show only
  that Claude is thinking, until this app catches up.
- Allow and Deny work for Pi only.

**Codex.** Sessions in the Codex CLI and in the Codex app (on newer Macs part of the ChatGPT app) show up the same way,
in violet. Click one to open it in the app, or to bring its terminal to the front. The name is the one Codex gives the
session itself.

- **Limits** come from Codex's own logs, so nothing is asked and there is no login here either. They are as fresh as
  Codex's last reply. A free plan has one monthly limit; paid plans have a weekly one, and some a 5-hour one too. When its time
  passes, a limit counts as empty, and the notch bar tells you. The countdown in the closed bar is Claude's
  if you have both.
- It finds a running Codex by its program and reads the logs that program holds open in `~/.codex/sessions`, plus the
  list of names in `~/.codex/session_index.jsonl`. Those logs hold your conversations too; only numbers, names and times are taken from
  them, never what was said. It changes nothing in `~/.codex` and never opens your login there.
- **Waiting for you** shows when Codex asks to run a command outside its sandbox. Other questions, such as leave to
  change a file elsewhere, do not show in its logs, so that session still looks busy. Answer in Codex itself.
- With several sessions in the Codex app, a command running in one can hide that another waits, until it ends.
- Sessions from scripts (`codex exec`) and from editor extensions are left out.
- The logs are not a fixed interface of Codex, so an update can hide sessions or limits until this app catches up.

**OpenCode.** Sessions in the OpenCode CLI and in its app show up the same way, in light grey. Click one to open it in the
app, or to bring its terminal to the front. The name is the one OpenCode gives the session. It needs OpenCode 2; with an
older one you see that the CLI is open, but not what it does.

- It finds a running OpenCode by its program and reads `~/.local/share/opencode/opencode.db`, opened to read only, plus the
  list of the CLI's tabs in `~/.local/state/opencode`. The database holds your conversations too; only numbers, names and
  times are taken from it, never what was said. Your login there is never read.
- In the CLI each tab you used since you opened it is a session. In the app it is each session used since then, for a day.
- **Waiting for you** shows when OpenCode asks to run a command, to change or read a file, or has a question of its own.
  It does not write that down for a web page or an MCP tool, so that session still looks busy. Answer in OpenCode itself.
- While a command runs in one session, another that waits for a yes to its own command can look busy, until the first ends.
- **Limits** show with OpenCode Go, the paid plan: 5-hour, weekly and monthly. The app asks the OpenCode that runs, which signs
  itself in, so there is no login here either. With OpenCode closed they stay as they were, and start over when their time comes.
  The free models have a limit too, but OpenCode says so only when it is used up, so its line shows today's use.
- Sessions from scripts (`opencode run`) are left out, unless its app is open: then they show as the app's.
- The database is not a fixed interface of OpenCode, so an update can hide sessions until this app catches up.

**Antigravity.** Sessions in the Antigravity CLI (`agy`) and in its app show up the same way, in bright blue. Click one to bring its terminal
or the app to the front. The app has no link to one session, so you pick it there yourself. The name is the one Antigravity gives the session.

- It finds a running Antigravity by its program and sees which sessions that program holds open. What they do comes from the list of
  sessions, the steps and the logs in `~/.gemini/antigravity-cli` and `~/.gemini/antigravity`, opened to read only. They hold your
  conversations too; only numbers, names and times are taken from them, never what was said. Your login there is never read.
- In the CLI each session it has open shows. In the app it is each session you used since it opened, for a day.
- **Waiting for you** shows when Antigravity asks for leave or has a question of its own, also when an agent it started asks. Answer in
  Antigravity itself.
- **Limits**: the weekly one of the Gemini models. The app asks the `agy` command, which signs itself in, so there is no login here
  either, and only while Antigravity is open. With it closed the limit stays as it was, and starts over when its time comes. Without the
  CLI there is no limit to show. If your plan has other limits, they do not show yet.
- Sessions from scripts (`agy -p`) and those of a shared server (`agy server`) are left out of the list; the Dashboard counts them.
- Other editors made with Antigravity, such as its IDE, are not followed.
- The files are not a fixed interface of Antigravity, so an update can hide sessions until this app catches up.

**Risky commands.** Pi asks before it runs a recursive `rm`, `sudo`, or `chmod`/`chown` with `777`. The
question appears in the terminal and in the notch bar at once, with the full command. Answer in either
place; the other one closes. Esc in the terminal means no. Good to know:

- Clicks in the notch bar count only half a second after a question appears, so a click meant for
  something else is not a yes.
- Where Pi has no terminal to ask in, such as `pi -p` or a background subagent, these commands are blocked.
- It matches the text of the command, so it catches accidents. It is not a sandbox: a script can still
  do anything your account can.
- Questions from other Pi extensions make the bot hop as before, but are answered in the terminal.

**The Touch Bar.** On a MacBook Pro with a Touch Bar, the bot shows there too, moving exactly like the
one in the menu bar. When a session starts, it opens on the left with the current step and timer (each
can be turned off in the ⋯ menu); tap the text to jump to the session's terminal. Tap the bot, or the close box, to
move it to the right, into the Control Strip, and tap it there to bring it back. When no session is left, it moves to the right by itself. macOS normally shows the Touch Bar only for the app in front, so
this uses private Touch Bar calls, the same ones other Touch Bar tools use. If a macOS update
removes them, the Touch Bar bot goes away and the rest of the app keeps working.

The **Dashboard** reads your Pi, Claude Code, Codex, OpenCode and Antigravity session history and shows totals for Today, 7 days, 30 days or all time:
tokens used, cost, sessions, active days, tokens per day (per hour for Today), and a ranking by model, project, language
or tool. Subagent runs add their tokens and cost but do not count as sessions of their own. It reads
the history in the background and caches the result, so opening it is fast.

With more than one agent on, **All** adds them up: orange is Claude, soft blue is Pi, violet is Codex, light grey is OpenCode, bright blue is Antigravity, and hovering a day or
a row gives each one's part. The other buttons show one alone; when their names do not fit, they show only the logos. Cost is Pi's and OpenCode's only, because the Claude, Codex and Antigravity plans
have no price per token.
**Languages** counts the lines an agent wrote with its tools for editing files. For Claude it also counts the lines its terminal
commands added, which only Claude writes down. A file that was only moved or renamed adds nothing. A command that changed more than 100 files is taken as a copy and left out, and so
are lock files. Files that are not written in a language, such as pictures, settings and plain text, are not listed.
Read the numbers as a good estimate.
Codex packs its older logs in a format PeekNotch does not read: what the Dashboard has counted stays, but sessions packed before
PeekNotch first saw them are missing.

## 🌀 Thinking words

While Pi thinks, the bot's label does not just say `Thinking…`. It shows one of **187 words**, the
spinner verbs from Claude Code, such as `Percolating…`, `Moonwalking…` or `Combobulating…`,
next to the timer.

- **One word per run.** A run keeps its word from start to finish, and the next run gets a new one.
- **The same word everywhere.** The menu bar, the panel, the tooltip and the Touch Bar always agree.
- **Only thinking changes.** Tool steps keep their real labels (`Editing`, `Running command`, …),
  and a waiting session still says `Awaiting input`.

## If something looks wrong

| Symptom | What to check |
|---|---|
| No bot in the menu bar | It is in the notch bar, at the top centre of the screen, unless you chose **Bot > In the Menu Bar**. No bot there either? Is Pi running? The bot only appears while a session is live, and with **Hide After 5 Minutes** on it steps aside after 5 minutes with nothing happening: rest the mouse at the top centre to see it (or turn that off under **Bot**). It comes back on the next run or prompt; if not, the app quit on purpose after the last session ended. If you use a menu bar manager (Dimble, Ice, Bartender), check its hidden section, then hold ⌘ and drag the bot where you want it. |
| The bot does not react | The extension may not be installed. Check that `~/.pi/agent/extensions/pi-statusbar.ts` exists, then start a new Pi session. |
| The icon is missing after an app update | The app copies the extension again on every version change. Launch the app once and start a new Pi session. |
| No sound | Check the sound settings in the panel's ⋯ menu. A session seen for the very first time never makes a sound, so opening the app does not replay what is happening now. |
| The app will not quit | An open panel keeps the app alive. Close it and it exits a few seconds later. |
| The Dashboard shows zero | The Dashboard reads Pi's session history from `~/.pi/agent/sessions`, Claude Code's from `~/.claude/projects`, Codex's from `~/.codex/sessions`, OpenCode's from `~/.local/share/opencode/opencode.db` and Antigravity's from `~/.gemini`, for the agents that are on under **Sessions**. It needs at least one finished session to show anything. |

The app and the Pi extension keep a small log of what went wrong, if you ever need to look:

```bash
tail -20 ~/.pi/statusbar/log.jsonl
```

## Uninstall without Homebrew

First quit PeekNotch (**⋯ > Quit**): while it runs, it makes its folder again. Then delete these, the app first, because it
puts the Pi extension back on every launch.

```bash
rm -rf "/Applications/PeekNotch.app"                          # the app
rm -f ~/.pi/agent/extensions/pi-statusbar.ts                  # the Pi extension
rm -f ~/.pi/agent/extensions/pi-statusbar.ts.bak              # your own edit of it, if there is one
rm -rf ~/.pi/statusbar                                        # saved numbers and the log
defaults delete io.github.sabuz796.pistatusbar                # the settings
rm -rf ~/Library/Caches/io.github.sabuz796.pistatusbar        # what the update check keeps
rm -rf ~/Library/HTTPStorages/io.github.sabuz796.pistatusbar*
```
