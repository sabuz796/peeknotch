# PeekNotch

A small app for the top of your Mac's screen, in the notch or the menu bar, that shows what your
coding agents are doing right now: Pi and Claude Code, side by side.

You start a long task, switch to your editor, and get on with your day. A tiny bot stays on screen
so you can see at a glance whether an agent is working, waiting for your approval, or finished.
No window to open. No dock icon. Nothing to keep in the foreground.

```
 ●        ← the menu bar bot: busy while working, hops when it needs you
```

![PeekNotch: the bot working in the menu bar, hopping when Pi needs you, and the panel with its Now and Dashboard views](images/demo.gif)

[Watch it with sound (MP4, 20 s)](images/demo.mp4)

## What you get

| Where | What it shows |
|---|---|
| The bot, in the notch bar or the menu bar (your choice) | A small bot (a ball with two eyes) that is busy while an agent thinks or runs a tool, hops while one waits for your approval, and cheers when a turn ends. In the menu bar it also shows the current step and a timer (`Editing  1m 1s`) |
| The panel, **Now** (click the bot in the menu bar, or **Dashboard** in the open notch bar) | Your live sessions, each with a small orb whose motion shows what it is doing, the ones waiting for you first, and today's tokens and cost |
| The panel, **Dashboard** | Tokens for a time range, cost, sessions, active days, tokens per day, and a ranking of models, projects, languages or tools |
| The notch bar (top centre, with or without a real notch) | The bot and how many sessions are working. Hover to see your sessions, and what Pi said last in each; it opens by itself with **Allow** and **Deny** when Pi wants to run a risky command |
| Claude Code, next to Pi | Your Claude CLI and Claude app sessions in the same list, your plan's 5-hour and weekly limits, and confetti when one resets |
| The Touch Bar (MacBook Pro with a Touch Bar) | The same bot in the Control Strip. Tap it to open a bar with the current session's status; tap that to jump to the session |
| The **⋯** menu in the panel | The settings, Report a Bug, About and Quit |

**PeekNotch was called Pi Status Bar** up to version 0.1.1. Your settings and history carry over. Quit the
old app before you update. Homebrew then replaces it; if you installed it from the DMG or built it yourself,
delete `Pi Status Bar.app` too.

## Install

You need macOS 13 or newer, and Pi, Claude Code or both. Pi starts the app by itself. If you only use
Claude Code, open the app once and turn on **Open at Login**, on the card it shows or in its ⋯ menu. With
neither installed, the app says where to get them.

**🍺 Recommended: Homebrew**

```bash
brew install --cask sabuz796/tap/peeknotch
```

Upgrading later is the same command; run it again and Homebrew updates the app in place:

```bash
brew upgrade --cask sabuz796/tap/peeknotch
```

Homebrew installs and updates the app for you. Use this way when you can.

**🍎 Or download the disk image (DMG)**

[![Download for Mac](https://img.shields.io/badge/Download_for-Mac-3A3A3C?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/sabuz796/peeknotch/releases/latest) [![Release](https://img.shields.io/github/v/release/sabuz796/peeknotch?style=for-the-badge&color=FF9500)](https://github.com/sabuz796/peeknotch/releases/latest)

Every release ships a `.dmg`, named `PeekNotch-<version>.dmg`. The buttons above take you to the
[latest release](https://github.com/sabuz796/peeknotch/releases/latest) page.

1. Open the `.dmg` file. macOS mounts it as a drive.
2. Drag **PeekNotch** into your **Applications** folder.
3. Eject the drive.

The app is signed ad-hoc, not notarized, so macOS may block the first launch either way.
Right-click the app and choose **Open**, or run
`xattr -dr com.apple.quarantine "/Applications/PeekNotch.app"` once.

**🔧 Or build it yourself**

**1. Build the app**

```bash
cd peeknotch
./build.sh
```

That produces `build/PeekNotch.app`. Add `--dmg` if you would rather have a disk image.

**2. Put it in your Applications folder**

```bash
cp -R "build/PeekNotch.app" /Applications/
```

**3. Start it once**

```bash
open "/Applications/PeekNotch.app"
```

The first launch copies the Pi extension into `~/.pi/agent/extensions/pi-statusbar.ts`. From then on
Pi loads it automatically, and the bot appears whenever a Pi session is running.

No session data is uploaded. The app goes online for one thing: once a day it asks GitHub whether there is a
new version, and it downloads one only when you click **Update**. The app only reads and writes small
files in your own home folder.

## Uninstall

Installed with Homebrew? One command removes the app, the Pi extension and the saved state:

```bash
brew uninstall --cask --zap sabuz796/tap/peeknotch
```

If you installed from the DMG or built it yourself, delete these three. Do the app first: it reinstalls the Pi extension on every launch, so the extension only stays gone once the app is gone.

```bash
rm -rf "/Applications/PeekNotch.app"              # the app
rm ~/.pi/agent/extensions/pi-statusbar.ts          # the Pi extension
rm -rf ~/.pi/statusbar                             # saved state
```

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
small orb (badge included) whose motion shows what that session is doing, its current step and how long the turn has run. Sessions waiting for you sort to the top. The last line
shows today's tokens and cost.

The **⋯** button opens a short menu with the settings and app actions. A click on the bot in the notch bar opens the same menu:

- **Bot**: **In the Notch** (the default) or **In the Menu Bar**. The Allow and Deny buttons and the session card
  are only in the notch bar; with the bot in the menu bar you answer in the terminal. There, **Show Activity
  Text** and **Show Timer** turn the label and the timer next to the bot on or off.
  **Hide After 5 Minutes** (on by default) takes the bot away after 5 minutes with nothing
  happening, even while Pi is still open, and brings it back when Pi works or asks you something. In the
  notch bar it only hides: rest the mouse where it was and your sessions open as before.
  Turn it off to keep the bot there for as long as any session is open.
- **Sessions**: Pi, the Claude CLI and the Claude app, each on or off. What is not installed is grey until it
  is, and the last one that is on stays on. **Claude Limits**: **Show Limits** and **Confetti at Reset** turn the
  two bars and the confetti on or off; it is grey without Claude Code.
- **Touch Bar** (only on a Mac with a Touch Bar): **Show in Touch Bar** puts the bot in the Control
  Strip or takes it away (on by default). **Show Activity Text** and **Show Timer** choose what the
  open bar shows next to the bot, separately from the menu bar.
- **Sounds**: **When Waiting** and **When Done**, two optional notification sounds. Turning one on
  plays it once, so you hear what you chose.
- **Open at Login** starts the app with your Mac (off by default). Pi starts the app by itself; Claude does not.
- **Help**: **Check for Updates…**, **Check Every Day** (on; turn it off and the app never goes online by itself),
  **Report a Bug…** and **About PeekNotch**.
- **Quit PeekNotch**: closes the app. The extension will not bring it back until a new Pi session
  starts.

The panel never takes the keyboard, so the app you are typing in keeps the focus. Click anywhere
outside to dismiss it. Once you have clicked inside it, ⌘D opens the Dashboard, Esc closes it and ⌘Q quits.

**Clicking a session** brings its terminal to the front, so you can go answer whatever Pi is asking. This works for known terminals: Terminal, iTerm, Warp, Visual Studio Code, Ghostty, Alacritty, WezTerm, Hyper and Rex. In tmux and cmux it goes to the exact pane, and in Rex to the exact tab once you turn on **Remote Control** in Rex under Settings > General (without it, Rex opens on whichever tab it last showed); for tmux, the terminal that shows it comes forward too. A session in another terminal shows no click target and you raise that window yourself, so a name from a session file can never launch an arbitrary app.

**The notch bar.** A black bar at the top centre of the screen: around the notch on a Mac that has one,
the same shape in its place on a Mac that does not. It shows the bot and the number of working sessions.
Move the mouse over it to see every open session, also one you have not used yet, and click one for its card: the start of Pi's latest reply,
what it is doing now, and a button named after its terminal, such as **Open Ghostty**, that takes you
there. With one session the card opens right away.

When a turn finishes, the bar opens by itself for 30 seconds, also over a full-screen app: only the
finished session, not the others. **Open Terminal** goes back to Pi, in whichever terminal it runs, and **Open Claude** to Claude Code, in its
app or its terminal. Rest the mouse on it to keep it open; **‹ All** then shows every session. It stays closed while a question or the panel is open.

Click the bot for the settings, or **Dashboard** for the panel. On a Mac without a notch it covers the middle of the menu bar, which can hide menus of an app that has many.

**Claude Code.** Sessions in the Claude CLI and in the Claude app's Code tab show up next to Pi's, each with
its own logo. Click one to open it in the Claude app, or to bring its terminal to the front. Below the sessions are your
plan's 5-hour and weekly limits: how much is used, and when each starts over. While a limit is used up, the closed
notch bar counts down to the reset. When a limit resets, the notch bar says so and confetti falls; if you
are away, it waits until you are back.

- There is no login in this app, and it never sees yours. It reads the small status files Claude Code keeps in
  `~/.claude/sessions` and, for the Dashboard, the session files in `~/.claude/projects`. Those hold your
  conversations too, but only numbers and names are taken from them: tokens, days, models, tools, project folders
  and lines per language. What was said is never saved or shown. It changes nothing in `~/.claude`.
- For the limits it runs `claude -p "/usage"` every few minutes, which uses none of your limit. This needs the
  `claude` command, signed in to a paid plan. Without it, the bars stay hidden.
- Neither is a fixed interface of Claude Code, so an update can hide the sessions or the bars until this app catches up.
- Allow and Deny work for Pi only.

**Risky commands.** Pi asks before it runs a recursive `rm`, `sudo`, or `chmod`/`chown` with `777`. The
question appears in the terminal and in the notch bar at once, with the full command. Answer in either
place; the other one closes. Esc in the terminal means no. Good to know:

- Clicks in the notch bar count only half a second after a question appears, so a click meant for
  something else is not a yes.
- Where Pi has no terminal to ask in, such as `pi -p` or a background subagent, these commands are blocked.
- It matches the text of the command, so it catches accidents. It is not a sandbox: a script can still
  do anything your account can.
- Questions from other Pi extensions make the bot hop as before, but are answered in the terminal.

**The Touch Bar.** On a MacBook Pro with a Touch Bar, the bot also sits in the Control Strip at the
right end of the bar, moving exactly like the one in the menu bar. Tap it to open a full-width bar
with the current step and timer (each can be turned off in the ⋯ menu); tap that to jump to the session's terminal, or use
the close box to fold it back. macOS normally shows the Touch Bar only for the app in front, so
this uses private Touch Bar calls, the same ones other Touch Bar tools use. If a macOS update
removes them, the Touch Bar bot goes away and the rest of the app keeps working.

The **Dashboard** reads your Pi and Claude Code session history and shows totals for Today, 7 days, 30 days or all time:
tokens used, cost, sessions, active days, tokens per day (per hour for Today), and a ranking by model, project, language
or tool. Subagent runs add their tokens and cost but do not count as sessions of their own. It reads
the history in the background and caches the result, so opening it is fast.

With both agents on, **All** adds them up: orange is Claude, blue is Pi, and hovering a day or a row gives each
one's part. **Claude** and **Pi** show one alone. Cost is Pi's only, because a Claude plan has no price per token.

## 🌀 Thinking words

While Pi thinks, the bot's label does not just say `Thinking…`. It shows one of **185 words**, the
spinner verbs from Claude Code, such as `Percolating…`, `Moonwalking…` or `Combobulating…`,
next to the timer.

- **One word per run.** A run keeps its word from start to finish, and the next run gets a new one.
- **The same word everywhere.** The menu bar, the panel, the tooltip and the Touch Bar always agree.
- **Only thinking changes.** Tool steps keep their real labels (`Editing`, `Running command`, …),
  and a waiting session still says `Awaiting input`.

**Change the list.** Edit `Sources/PiStatusBarKit/SpinnerWords.swift`: one word per line, the `…` is
added for you, and a line starting with `#` is skipped. Rebuild the app (`./build.sh`) to use the new
list. If the number of words changes, update the count in `testSpinnerWordListIsTheEditedFile`.

## How it works

Two small programs, talking through files. No server, no ports. The app itself goes online only for
its own updates; for Claude's limits it runs the `claude` command, which asks Anthropic.

```
  Pi (running your agent)
        │  writes one small JSON file per session
        ▼
  ~/.pi/statusbar/state.d/<sessionId>.json
        │  read every 0.4 seconds
        ▼
  PeekNotch.app  →  the menu bar item, the panel (Now and Dashboard)
```

1. **The Pi extension** (`extensions/pi-statusbar.ts`) listens for Pi's events (a session starting, a
   tool running, a prompt waiting for you, a turn finishing) and writes one JSON file per session.
2. **The app** (`Sources/`) reads that folder, works out which session matters most (waiting for you
   beats working beats idle) and draws the icon.

A risky command goes the other way too: the extension puts the request in the session's file and waits,
and the app writes your answer to `~/.pi/statusbar/answers.d/<request id>.json`.

Because the state lives in files, a crash leaves the data intact, several sessions can be watched at
once, and there is nothing to install on a server or keep in sync. The state folder is private to
your user account (0700), so other accounts on the machine cannot read your session files or the
log.

The app also looks after itself: it quits when no Pi process is left, unless
it follows Claude Code too: nothing would start it again, so then it stays, hidden. With **Hide After 5 Minutes** on, the
bot goes away after 5 minutes in which no session is working or waiting for you (counted from when you
last opened the app or changed a setting). In the notch bar the app keeps running, hidden, so the mouse
can still open it; in the menu bar it quits, or hides if it follows Claude Code. The Pi extension brings it back
the moment Pi starts a run or asks you something. It will not start a second copy of itself, and it cleans up session files belonging to processes that are gone.

## If something looks wrong

| Symptom | What to check |
|---|---|
| No bot in the menu bar | It is in the notch bar, at the top centre of the screen, unless you chose **Bot > In the Menu Bar**. No bot there either? Is Pi running? The bot only appears while a session is live, and with **Hide After 5 Minutes** on it steps aside after 5 minutes with nothing happening: rest the mouse at the top centre to see it (or turn that off under **Bot**). It comes back on the next run or prompt; if not, the app quit on purpose after the last session ended. If you use a menu bar manager (Dimble, Ice, Bartender), check its hidden section, then hold ⌘ and drag the bot where you want it. |
| The bot does not react | The extension may not be installed. Check that `~/.pi/agent/extensions/pi-statusbar.ts` exists, then start a new Pi session. |
| The icon is missing after an app update | The app copies the extension again on every version change. Launch the app once and start a new Pi session. |
| No sound | Check the two sound settings in the panel's ⋯ menu. A session seen for the very first time never makes a sound, so opening the app does not replay what is happening now. |
| The app will not quit | An open panel keeps the app alive. Close it and it exits a few seconds later. |
| The Dashboard shows zero | The Dashboard reads Pi's session history from `~/.pi/agent/sessions` and Claude Code's from `~/.claude/projects`, for the agents that are on under **Sessions**. It needs at least one finished session to show anything. |

The app keeps a log of its own decisions in the macOS system log, if you ever need to look (the program inside is still called `PiStatusBar`):

```bash
log show --last 5m --predicate 'process == "PiStatusBar"' | tail -20
```

## Working on the code

You need a Mac with Xcode command line tools (`xcode-select --install`) and Node.js for the
TypeScript parts.

**Build and install in one go**

```bash
PISTATUS_VERSION=0.0.1 ./build.sh
pkill -f PiStatusBar
rm -rf "/Applications/PeekNotch.app"
cp -R "build/PeekNotch.app" /Applications/
open "/Applications/PeekNotch.app"
```

**Run the checks**

```bash
./scripts/check.sh          # build, tests, typecheck, schema/docs checks
./scripts/check.sh --docs   # schema and README checks only
```

Enable the optional pre-commit whitespace/shell check once per clone:
`git config core.hooksPath .githooks`.

The dashboard tests scan `tests/fixtures/sessions`, so a parser change cannot
land untested.

**Where things live**

| Path | What it is |
|---|---|
| `Package.swift` | One package: the library, the executable and the tests |
| `Sources/PiStatusBar/main.swift` | Entry point. Starts the app from the library |
| `Sources/PiStatusBarKit/App.swift` | App startup |
| `Sources/PiStatusBarKit/AppPaths.swift` | The state directory layout the app and the extension share |
| `Sources/PiStatusBarKit/StatusController.swift` | Status item, session polling, which state the bot plays |
| `Sources/PiStatusBarKit/StatusController+Panel.swift` | Opening and closing the panel, session order, the settings |
| `Sources/PiStatusBarKit/StatusController+Claude.swift` | Following Claude Code: its sessions, limits, resets, and Open at Login |
| `Sources/PiStatusBarKit/Guide.swift` | What is installed, and the welcome and ready cards for a Mac with no session |
| `Sources/PiStatusBarKit/SessionRules.swift` | The rules for what counts as alive, stale or finished |
| `Sources/PiStatusBarKit/SessionReading.swift` | What one session means: effective state, glyphs, labels, cues, lead selection |
| `Sources/PiStatusBarKit/RunProcess.swift` | Running a command with a time limit and collecting what it prints |
| `Sources/PiStatusBarKit/SpinnerWords.swift` | The words shown while Pi thinks, one per line; edit the list to change them |
| `Sources/PiStatusBarKit/Bot/` | The menu bar bot: its motion (`BotEngine`), its shape (`BotShape`) and the view (`BotView`); `AnimatedView` stops any mark nobody can see |
| `Sources/PiStatusBarKit/Updates/` | Updates: `Updater` drives Sparkle, `UpdateState` holds what the cards and the line say |
| `Sources/PiStatusBarKit/Orbs/` | The orb on each session row: `OrbCore` is Thinking Orbs, unchanged, and `OrbView` draws it |
| `Sources/PiStatusBarKit/Notch/` | The notch bar: its rules (`NotchRules`), its window (`NotchController`) and its contents (`NotchView`) |
| `Sources/PiStatusBarKit/Claude/` | Reading Claude's session files (`ClaudeSessions`) and limits (`ClaudeUsage`), the two bars (`ClaudeLimitsView`) and the confetti |
| `Sources/PiStatusBarKit/TouchBar.swift` | The Touch Bar bot: the private Control Strip calls, the hardware check, the bar it opens |
| `Sources/PiStatusBarKit/MenuPanel.swift` | The panel: the Now/Dashboard switch, session rows, the ⋯ menu |
| `Sources/PiStatusBarKit/Sounds.swift` | The two notification sounds and when they fire |
| `Sources/PiStatusBarKit/Log.swift` | The JSONL log the app and the extension share |
| `Sources/PiStatusBarKit/Dashboard/` | The Dashboard: scanning, storing and drawing the numbers (`StatsView.swift`) |
| `extensions/pi-statusbar.ts` | The Pi extension that writes the session files and holds risky commands |
| `tools/AppIcon/main.swift` | Renders `images/app-icon.svg` into an `.iconset`; `build.sh` makes the `.icns` |
| `tests/` | The package tests, their session fixtures, the extension state machine and the permission gate |
| `scripts/appcast.sh` | Writes and signs `appcast.xml`, the feed the app checks for updates |
| `scripts/check.sh` | The checks CI runs: build, tests, typecheck, schema/docs checks |
| `.githooks/pre-commit` | Staged whitespace and shell syntax check |
| `CODING_STANDARDS.md` | Review rules for this repo |
| `build.sh` | Builds the app, both chip kinds, plus the icon and an optional DMG |
| `.github/workflows/` | CI on every push, and the release job that runs on a tag |
| `LICENSE` | MIT |

**Releasing.** The version in the app comes from the newest git tag, so a release is a tag:

```bash
git tag v0.1.0 && git push origin v0.1.0
```

The Release workflow then runs the tests, builds the app, writes a `.dmg` and its SHA-256, verifies
the app signature, and publishes them as a GitHub release, with the signed update feed that installed
apps check. Name the version in `CHANGELOG.md` first: its first lines are what the update card shows.
`PISTATUS_VERSION=0.1.0 ./build.sh`
overrides the version by hand for a local build. CI runs `./scripts/check.sh` on every push to
`main`, then builds the app and verifies its signature.

**The update key.** An app only installs an update signed with your private key, so do this once:

1. `.build/artifacts/sparkle/Sparkle/bin/generate_keys` makes the key, keeps it in your Keychain and
   prints the public half. Put that in `build.sh` as `UPDATE_KEY`.
2. The same command with `-x <file>` exports the private half. Add it to the repository's secrets as
   `SPARKLE_PRIVATE_KEY`, keep a copy somewhere safe, such as a password manager, and delete the file.

Never commit the private half. If it is lost, installed apps cannot update any more and people have to
install the next version by hand.

**House rules.** `AGENTS.md` is the project map; `CODING_STANDARDS.md` is what
reviews enforce.

## Contributing

Issues and pull requests are welcome. CI runs `./scripts/check.sh`; run it before opening a PR.

## Credits

The bot's behaviour is modelled on [Grok Bot](https://grokbot.yin.wiki/) (MIT). The keyframes,
timings and shape are our own.

Updates are done by [Sparkle](https://sparkle-project.org/) (MIT, [license](licenses/sparkle.txt)).

The orbs on the session rows are [Thinking Orbs](https://www.thinkingorbs.com/) by
[Yogesh](https://github.com/yogesharc/thinking-orbs) (MIT, [license](licenses/thinking-orbs.txt)).

The Touch Bar bot uses the approach of
[touchbar-claude](https://github.com/nokzon/touchbar-claude) by
[@nokzon](https://github.com/nokzon): a Control Strip item that opens a system-wide bar.

The Dashboard started from the Pi Stats dashboard of
[pi-infobar](https://github.com/phun333/pi-infobar) by
[@phun333](https://github.com/phun333). Credit for the original layout and look goes there.

## License

MIT. See [LICENSE](LICENSE).
