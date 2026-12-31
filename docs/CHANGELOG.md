# Changelog

Versions are tags on this repository. Only released versions are listed here, newest first. The installed app is what each entry describes; build-internal work and documentation-only commits are left out unless they change what the app or its installer does.

## [0.2.0]

- **Antigravity** joins too, from its CLI and its app: its sessions with their own logo and orb, the finished card with **Open Antigravity**, the weekly limit of its Gemini models, and its part of the Dashboard. Sessions come from the files Antigravity keeps on your Mac, opened to read only; only numbers, names and times are taken from them. For the limit the app asks Antigravity's own `agy` command, so there is no login. A click brings its app to the front, but cannot open the exact session there.
- **OpenCode** joins too, from its CLI and its app: its sessions with their own logo and orb, the finished card with **Open OpenCode**, the limits of its paid plan, OpenCode Go (5-hour, weekly and monthly), and its part of the Dashboard, with the history of OpenCode 1. Sessions come from the database OpenCode keeps on your Mac, opened to read only; only numbers, names and times are taken from it. For the limits the app asks OpenCode itself, so there is no login.
- **Codex** joins Pi and Claude Code, from its CLI and its app: its sessions with their own logo and orb, the finished card with **Open Codex**, its limits (monthly on a free plan, 5-hour and weekly on a paid one) and its part of the Dashboard. Everything comes from the logs Codex keeps on your Mac; only numbers, names and times are taken from them, and there is no login.
- Pi Status Bar is now called **PeekNotch**, because it follows Claude Code as well as Pi. Your settings and history carry over. Quit the old app before you update. Homebrew then replaces it; otherwise delete `Pi Status Bar.app` too.
- Claude Code sessions, from the CLI and the Claude app, now show up next to Pi's, each with its logo, with your plan's 5-hour and weekly limits below them. When a limit resets, the notch bar says so and confetti falls with a short fanfare; **With Confetti** under **Sounds** turns the fanfare off. The app has no login of its own. Turn each part on or off in the ⋯ menu, where **Open at Login** is new too.
- The Dashboard counts Claude Code too. Switch between **All**, **Claude** and **Pi**; All adds them up and shows each one's part. Only numbers and names are taken from Claude's session files, never what was said, and your totals stay when Claude clears old files away.
- PeekNotch now updates itself. It checks once a day, and a small arrow next to the bot says when there is a new version. Click **Update** below your sessions, then **Install and Relaunch**. Nothing is downloaded before you click. **Check for Updates…** is in the ⋯ menu under **Help**, where you can turn the daily check off. This version is the last one you install by hand.
- The panel has its full colours as soon as it opens. On macOS 27 it was pale, with blank white buttons, until you clicked in it. Its background is now solid instead of see-through on macOS 26 and later.
- Opening PeekNotch without Pi, Claude Code, Codex, OpenCode or Antigravity now shows a welcome card that says where to get them; before, the app quit without a word. With one of them installed and no session running, a short **Ready** card says what to open.
- An open session shows up right away, before your first prompt in it. Pi or Claude Code open but not yet used was left out of the list.
- A long list of sessions stays short: what works or waits for you always shows, idle ones fill it up to three rows, and the rest is one click away behind a line like **3 more idle**. After two hours an idle session always goes behind that line, and after 24 hours it leaves the list until you use it again. A long list has a scroll bar. An idle session says for how long, like **Idle · 2h**.
- **Sessions** in the ⋯ menu shows what is installed, each with its logo. What is not is grey, and the last one that is on stays on: with only Claude Code, you could turn off everything and the app quit.
- The whole app is now black like the notch, in light mode too. The bot in the menu bar still follows the menu bar.
- The Dashboard's **Today** has a graph too: your tokens hour by hour. It was left out before, because one day made one column.
- On the Touch Bar, the bot now opens on the left with its step and timer when a session starts. Tap the bot to move it to the right and back; tap the text to jump to the session.
- The Dashboard's **Languages** list also counts the lines Claude adds with terminal commands, but not files it only moves. For the other agents these are not counted, and an empty list says so. Only languages are listed, no longer file types such as `plist` or `svg`. The first start reads Claude's history once more for this.
- The Dashboard's Tools list puts the most used tool first; it was sorted by name.
- The Dashboard says **Reading your history** during its first count. It said 0 tokens until that was done.
- The Dashboard's graph has every day where the clocks change at midnight, as in Egypt or Chile. For a week each year it was empty or lacked today.
- Your saved numbers are kept when the app cannot read them, for example after going back to an older version. They were written over.
- If you edit the Pi extension, your copy in `pi-statusbar.ts.bak` now outlives later updates. The second update replaced it.
- A program that hangs, such as `tmux`, can no longer pile up copies of itself while Pi is open, and a damaged session file no longer stops Pi's new sessions from showing.
- Damaged or unusual files can no longer hang the app or Pi, close the app, or leave a closed session in the list for ever. In the Dashboard, one wrong date or price no longer spoils the numbers, and files that cannot be read no longer keep new ones from being counted.
- The Dashboard no longer holds up the app when you have worked in many hundreds of folders. Each list shows its first 100 rows and says how many more there are.
- A run of more than an hour shows as **2h 5m**, not 125m 3s.
- Uninstalling with Homebrew and `--zap` also removes your settings and what the update check keeps.
- Each session row now has its own orb instead of a second copy of the bot, from [Thinking Orbs](https://www.thinkingorbs.com/) (MIT). Its motion tells thinking, running a command, looking things up, editing a file, using a browser or an app, waiting and idle apart, for Pi and Claude Code. For Pi it also shows when a long chat is being shortened.
- A Claude session that ends its turn with a command or an agent still running says **Running in background**, not finished, until that ends.
- A session without a name now shows how its first prompt starts, with its project next to the status, so two sessions in one folder can be told apart. A long file path in it is only the file's name. `/name` still wins.
- Clicking a session goes to its exact tab in Terminal, Ghostty and Rex, for every agent. For Terminal and Ghostty, macOS asks once whether PeekNotch may control that app; Rex needs its **Remote Control** turned on under Settings > General. Otherwise the terminal comes to the front. tmux, cmux and kitty are built in too, but not tested yet.
- A notch bar at the top centre of the screen, on Macs with and without a notch. It shows the bot and how many sessions are working; move the mouse over it to see every session, and click one to go straight to it, in its terminal or in the Claude app. **Dashboard** opens the full panel under it, and a click on the bot opens the settings.
- When a turn finishes, the notch bar opens by itself for 30 seconds with only that session and the start of Pi's reply. **Open Pi** takes you back to Pi, **Open Claude** to Claude Code.
- The bot is now in one place at a time. It starts in the notch bar; choose **Bot > In the Menu Bar** in the ⋯ menu to have it back in the menu bar, with its text and timer, and no notch bar.
- Pi now asks before it runs a risky command: a recursive `rm`, `sudo`, or `chmod`/`chown` with `777`. The question appears in the terminal and in the notch bar with the full command. Answer in either place and the other one closes. Where Pi has no terminal to ask in, such as `pi -p` or a background subagent, these commands are blocked. This stays on when the notch bar is off.
- **Limits** in the ⋯ menu lists Pi, Claude, Codex, OpenCode and Antigravity with their logos. Tick the ones whose limits you want in the notch; one that has none, like Pi, shows today's tokens and cost. Each bar has its agent's logo.
- The ⋯ menu is much shorter: each part has its own submenu (**Bot**, **Sessions**, **Limits**, **Touch Bar**, **Sounds**, **Help**), and every setting is still there.
- **Hide When Idle** is now called **Hide After 5 Minutes**, under **Bot**. Turn it off to keep the bot there for as long as Pi is open. Your earlier choice is kept. In the notch bar the hidden bot is still there for the mouse: rest it at the top centre and your sessions open as before.
- The Dashboard shows a logo next to each model, by the family in its name: Claude, DeepSeek, GLM, MiniMax, MiMo, Nemotron, Kimi, Gemini, Qwen, Mistral, Muse, Llama and GPT. Other models get a small chip.
- The bot has five new moves. It thinks while Pi works, leans in for a closer look while Pi waits for you, sometimes does a spinning jump when a turn finishes, and stretches or dozes off when idle.
- The thinking words are now the same 187 that Claude uses. Ten are new, such as **Kerfuffling** and **Flambéing**, and eight are gone.

## [0.1.1]

- The app now steps aside when Pi has nothing going on. After 5 minutes with no session working or waiting for you, it quits, and the Pi extension starts it again on the next run or prompt. If you'd rather keep the bot up whenever Pi is open, turn off **Hide When Idle** in the ⋯ menu.
- Closing an extension dialog after a turn had finished played the done sound and made the bot cheer, as if a second turn had ended. It stays quiet now.
- The bot keeps its spot in the menu bar when the app restarts. macOS used to treat every restart as a new item and put it at the far left, where a menu bar manager such as Dimble, Ice or Bartender could hide it.
- The app no longer checks its own code signature before it installs the Pi extension. Anything able to edit the app could just as well edit the installed extension, so the check protected nothing, and a broken signature silently stopped extension updates.

Upgrading: launch the new app once, then start a new Pi session so Pi loads the updated extension. The bot may show up at the far left of the menu bar one time, or in your menu bar manager's hidden section. Hold ⌘ and drag it where you want it; it stays there from then on.

## [0.1.0]

The bot release.

- The π in the menu bar is now a small animated bot. It is busy while Pi works, hops while Pi waits for you, cheers when a turn finishes, and breathes when idle. With Reduce Motion on, it holds one still pose per state.
- One panel with two views, **Now** and **Dashboard**, replaces the separate dashboard window. Settings, Report a Bug, About and Quit sit in a ⋯ menu. On macOS 26 the panel uses the system Liquid Glass look.
- On a MacBook Pro with a Touch Bar, the bot also sits in the Control Strip. Tap it for the current step and timer; tap that to jump to the session. It can be turned off in the ⋯ menu.
- Pressing Esc to stop a turn no longer plays the done sound or makes the bot cheer.
- A tool that runs other tools (for example a codemode script) keeps its own label instead of flipping to "Thinking…" partway through.
- A `/name` rename shows up right away, even while the session is idle and the panel is open.
- Clicking a session row uses its current terminal pane, so a retry after a moved tmux pane works without reopening the panel.
- Dashboard: subagent runs add their tokens and cost but no longer count as sessions. With many transcripts growing at once, none of them is left behind. The first open after updating rescans your history once.
- Corrupt numbers in a session file can no longer crash the app or keep a dead session on screen.
- The app no longer rewrites its log at startup, which could damage records.
- The bot's behaviour is modelled on [Grok Bot](https://grokbot.yin.wiki/) (MIT). The keyframes, timings and shape are our own.

Upgrading: launch the new app once, then start a new Pi session so Pi loads the updated extension.

## [0.0.3]

Security and privacy release.

- The state folder is private again. `~/.pi/statusbar` and `state.d` are created with mode 0700 by the app and the extension, and an existing folder is closed again on every write. Other accounts on a shared Mac can no longer read your session files, project and working-directory names, or the log. The fix applies to existing installs on the next app launch. (#10)
- Click-to-focus is safer. Terminals are raised by name from a fixed list (Terminal, iTerm, Warp, Visual Studio Code, Ghostty, Alacritty, WezTerm, Hyper); any other `term_program` value in a session file now leaves the row without a focus target instead of reaching `open -a`. (#8)
- The bundled extension is installed only while the app bundle still matches its code signature. A signature that fails to validate is treated as tampering: the app refuses to copy anything into Pi and logs `extension-install-refused`. An edited copy in `~/.pi/agent/extensions` is backed up to `.bak` before replacement, as before. (#8)
- CI verifies the app seal (`codesign --verify --deep --strict`) after every build, because the install guard fails closed. (#9)
- The focus refresh marker is written atomically, so the extension can no longer read a half-written one. (#10)
- Log rotation is one step in both writers, so two simultaneous rotations no longer delete the moved log generation. (#11)
- If the state folder disappears while the app runs, the dashboard cache save recreates it at 0700 instead of the umask default. (post-audit fix)
- CI runs with `permissions: contents: read`; the release job keeps its own write scope.

## [0.0.2]

- Fixed session row clicks: the click routes through the row, so rows activate reliably.
- First stable release (no longer a prerelease).

## [0.0.1]

- Initial release: menu bar item with live Pi session state, panel, click-to-focus, dashboard, Homebrew cask and DMG install.

[0.1.0]: https://github.com/sabuz796/peeknotch/releases/tag/v0.1.0
[0.0.3]: https://github.com/sabuz796/peeknotch/releases/tag/v0.0.3
[0.0.2]: https://github.com/sabuz796/peeknotch/releases/tag/v0.0.2
[0.0.1]: https://github.com/sabuz796/peeknotch/releases/tag/v0.0.1
