# Working on PeekNotch

Issues and pull requests are welcome. CI runs `./scripts/check.sh`; run it before opening a PR.

## How it works

Two small programs, talking through files. No server, no ports. The app itself goes online only for
its own updates; for the limits it runs the `claude` command, which asks Anthropic, OpenCode's
program, which asks OpenCode, and the `agy` command, which asks Google. Codex's are in its own logs.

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
it follows another agent too: nothing would start it again, so then it stays, hidden. With **Hide After 5 Minutes** on, the
bot goes away after 5 minutes in which no session is working or waiting for you (counted from when you
last opened the app or changed a setting). In the notch bar the app keeps running, hidden, so the mouse
can still open it; in the menu bar it quits, or hides if it follows another agent too. The Pi extension brings it back
the moment Pi starts a run or asks you something. It will not start a second copy of itself, and it cleans up session files belonging to processes that are gone.

## The code

You need a Mac with Xcode command line tools (`xcode-select --install`) and Node.js for the
TypeScript parts.

**Build it**

```bash
./build.sh
```

That makes `build/PeekNotch.app`. Add `--dmg` for a disk image. The first launch copies the Pi extension
into `~/.pi/agent/extensions/pi-statusbar.ts`, and Pi loads it from then on.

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
./scripts/check.sh --docs   # schema and file map checks only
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
| `Sources/PiStatusBarKit/` | Everything else in the app, one folder per part: see **Inside the app** below |
| `extensions/pi-statusbar.ts` | The Pi extension that writes the session files and holds risky commands |
| `tools/AppIcon/main.swift` | Renders `images/app-icon.svg` into an `.iconset`; `build.sh` makes the `.icns` |
| `tests/` | The package tests, their session fixtures, the extension state machine and the permission gate |
| `scripts/appcast.sh` | Writes and signs `appcast.xml`, the feed the app checks for updates |
| `scripts/check.sh` | The checks CI runs: build, tests, typecheck, schema/docs checks |
| `.githooks/pre-commit` | Staged whitespace and shell syntax check |
| `docs/GUIDE.md` | Every feature, setting and fix, for users |
| `docs/CHANGELOG.md` | What is new in each version; the release job puts it in the update card |
| `docs/GLOSSARY.md` | What the words in this project mean |
| `docs/CODING_STANDARDS.md` | Review rules for this repo |
| `build.sh` | Builds the app, both chip kinds, plus the icon and an optional DMG |
| `.github/workflows/` | CI on every push, and the release job that runs on a tag |
| `homebrew/Casks/peeknotch.rb` | The Homebrew entry; the release job fills in the version and copies it to the tap |
| `images/` | The app icon, the README video, and the language and model logos the app ships |
| `LICENSE`, `licenses/` | MIT, and the licenses of Thinking Orbs and Sparkle |

**Inside the app** (`Sources/PiStatusBarKit/`)

| Folder | What is in it |
|---|---|
| `App/` | App startup (`App`), the folders the app and the extension share (`AppPaths`), and the welcome and ready cards for a Mac with no session (`Guide`). `StatusController` owns the status item, the session polling and which state the bot plays. Its parts: `StatusController+Panel` opens the panel, orders the sessions, holds the settings and shows a session's terminal; `StatusController+Claude`, `StatusController+Codex`, `StatusController+OpenCode` and `StatusController+Antigravity` follow each agent |
| `Sessions/` | What counts as alive, stale or finished, and which terminal a session is in (`SessionRules`); what one session means: state, labels, cues, which one leads (`SessionReading`); the words shown while Pi thinks (`SpinnerWords`); a plan's limit, its reset and the bars (`Limits`) |
| `Claude/` | Claude's session files (`ClaudeSessions`), the tool it is using and what it left in the background (`ClaudeActivity`), its limits (`ClaudeUsage`), and the confetti when a limit starts over (`Confetti`) |
| `Codex/` | Finding a running Codex and its sessions (`CodexSessions`), and reading its logs (`CodexLog`) |
| `OpenCode/` | OpenCode's open sessions (`OpenCodeSessions`) and the limits of its paid plan (`OpenCodeLimits`) |
| `Antigravity/` | Antigravity's open sessions (`AntigravitySessions`) and its weekly limit (`AntigravityLimits`) |
| `Panel/` | The panel: the Now/Dashboard switch, the session rows, the ⋯ menu (`MenuPanel`); the Touch Bar bot, its hardware check and the bar it opens (`TouchBar`) |
| `Notch/` | The notch bar: its rules (`NotchRules`), its window (`NotchController`) and its contents (`NotchView`) |
| `Bot/` | The menu bar bot: its motion (`BotEngine`), its shape (`BotShape`) and the view (`BotView`); `AnimatedView` stops any mark nobody can see |
| `Orbs/` | The orb on each session row: `OrbCore` is Thinking Orbs, cut down to the looks the app shows, and `OrbView` draws it |
| `Dashboard/` | The numbers: read from Pi's, Claude's and Codex's logs (`Scanner`), from OpenCode (`OpenCodeScanner`) and from Antigravity (`AntigravityScanner`), kept by day (`Model`, `Store`) and added up for a range (`Snapshot`). The view (`StatsView`), its columns (`Charts`), its colours, number formats and small views (`Views`), and the language and model logos (`LanguageMarks`) |
| `Updates/` | `Updater` drives Sparkle, `UpdateState` holds what the cards and the line say, `UpdateViews` draws the line |
| `System/` | What the kernel says about running programs (`Processes`), running a command with a time limit (`RunProcess`), reading an agent's database (`Database`), the log the app and the extension share (`Log`), and the notification sounds (`Sounds`) |

**Releasing.** The version in the app comes from the newest git tag, so a release is a tag:

```bash
git tag v0.1.0 && git push origin v0.1.0
```

The Release workflow then runs the tests, builds the app, writes a `.dmg` and its SHA-256, verifies
the app signature, and publishes them as a GitHub release, with the signed update feed that installed
apps check. Name the version in `docs/CHANGELOG.md` first: its first lines are what the update card shows.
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

**House rules.** `AGENTS.md` is the project map; `docs/CODING_STANDARDS.md` is what
reviews enforce.

**Change the list.** Edit `Sources/PiStatusBarKit/Sessions/SpinnerWords.swift`: one word per line, the `…` is
added for you, and a line starting with `#` is skipped. Rebuild the app (`./build.sh`) to use the new
list. If the number of words changes, update the count in `testSpinnerWordListIsTheEditedFile`.
