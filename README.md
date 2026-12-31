# PeekNotch

**See what your AI coding agents are doing, without going back to check.**

You give an agent a long task and switch to something else. A minute later you wonder: is it done? Is it
stuck? Is it waiting for me?

PeekNotch tells you at a glance. A tiny bot sits at the top of your Mac's screen, in the notch or right
where a notch would be. It keeps busy while your agent works, hops when your agent needs you, and cheers when
the job is done.

![PeekNotch: the bot in the notch, the list of all agents, one click to the terminal, a question before a risky command, the card when a task is done, and the Dashboard](images/demo.gif)

[Watch the 25-second video with sound](images/demo.mp4)

## What it does for you

- **Shows all your sessions.** Rest the mouse on the notch and they are all there, working or not.
- **Takes you there in one click.** Click a session to open its terminal, or the Claude, Codex, OpenCode or Antigravity app.
- **Tells you when a task is done.** The notch opens by itself for 30 seconds, with a button to go back.
- **Asks before risky commands.** When Pi wants to delete a folder or use `sudo`, you click **Allow** or **Deny**.
- **Shows the limits of your plans.** For Claude, Codex, OpenCode Go and Antigravity, see how much you have used and when it resets. A reset even brings confetti.
- **Adds up your usage.** The Dashboard counts tokens by day, model, project and more.

## Which agents it follows

| Agent | Status |
|---|---|
| **Pi** | ✅ Works, tested |
| **Claude Code**, in the terminal and in the Claude app | ✅ Works, tested |
| **Codex**, in the terminal and in the Codex app | ✅ Works, tested |
| **OpenCode**, in the terminal and in its app | ✅ Works, tested |
| **Antigravity**, in the terminal and in its app | ✅ Works; the app is less tested |

## Install

You need a Mac with macOS 13 or newer, and Pi, Claude Code, Codex, OpenCode or Antigravity.

**With Homebrew.** Paste this into Terminal:

```bash
brew install --cask sabuz796/tap/peeknotch
```

**Without Homebrew.**

1. Download the `.dmg` file from the [latest release](https://github.com/sabuz796/peeknotch/releases/latest).
2. Open it and drag **PeekNotch** into your **Applications** folder.

**The first time you open it,** macOS may stop you, because Apple has not checked the app. Open
**System Settings > Privacy & Security**, scroll down and click **Open Anyway**. On macOS 13 or 14 you can also
right-click the app and choose **Open**.

That's it. Start Pi, Claude Code, Codex, OpenCode or Antigravity, and the bot comes to life. If you don't use Pi, turn on **Open at
Login** so PeekNotch is there every day.

*Had Pi Status Bar before? This is the same app with a new name. Quit the old one first, and delete it if
you don't use Homebrew. Your settings stay.*

## Your privacy

**PeekNotch never sends your code or your conversations anywhere.** It has no account, no ads and no tracking,
and it never asks for or reads your logins. Your agents still talk to their own AI services, as they always do.

**What it reads**

- **Pi:** a small add-on tells PeekNotch what Pi is doing. The Dashboard also counts from Pi's history files.
- **Claude Code:** its status and history files. PeekNotch changes nothing in them.
- **Codex:** its session logs. PeekNotch changes nothing in them either.
- **OpenCode:** its session database, opened to read only.
- **Antigravity:** its lists of sessions and their logs, opened to read only.

Those history files hold your conversations too. PeekNotch takes only names and numbers from them, such as
the project, the model, the tool in use and the token count. What you said with Claude, Codex, OpenCode or Antigravity is never saved or shown.

**What it saves**

- Your settings, your usage numbers and a small log, on your Mac.
- For Pi, while a session is open: its folder and current step, the start of your first message and of Pi's
  latest reply, and any risky command waiting for your answer. PeekNotch shows these to you and deletes them when
  the session closes. After a crash, they go the next time PeekNotch runs.

All of this sits in `~/.pi/statusbar`, a folder other users of your Mac cannot open, and in the app's settings.

**When it goes online**

- **For updates:** once a day it asks GitHub if there is a new version. It sends nothing about your sessions.
  GitHub sees only what any website sees, such as your internet address and the app's version. Nothing is
  downloaded until you click **Update**. To turn the check off, go to **Help > Check Every Day**.
- **For your limits:** it runs Claude's own `claude` command, which asks Anthropic, OpenCode's own program, which
  asks OpenCode if you are signed in there, and Antigravity's own `agy` command, which asks Google. PeekNotch never sees your login. To turn it off, untick
  the agent under **Limits**. Codex's limits are already in its logs, so nothing is asked for them.

## Good to know

- **Settings:** click the bot in the notch. You can move it to the menu bar, turn on sounds, or choose which
  agents it follows.
- **Where did it go?** After 5 quiet minutes the bot hides. Rest the mouse at the top centre of the screen to
  see your sessions again.
- **Thinking words:** while an agent thinks, you see a word such as *Percolating…* or *Moonwalking…*. PeekNotch has
  the same 187 words as Claude Code 2.1.358, but picks its own, so Claude may show a different one.
- **Updates:** when there is a new version, the notch tells you. One click installs it.
- **Risky commands:** the question catches accidents. It does not lock your Mac, so still read what your agent
  wants to do.
- **Something looks wrong?** The [guide](docs/GUIDE.md) explains every feature and fixes common problems. Still
  stuck? [Tell me about it](https://github.com/sabuz796/peeknotch/issues/new).

## Uninstall

With Homebrew, this removes the app, the Pi add-on, your settings and your saved numbers:

```bash
brew uninstall --cask --zap sabuz796/tap/peeknotch
```

Without Homebrew, follow the [steps in the guide](docs/GUIDE.md#uninstall-without-homebrew).

## Want to help?

Ideas, bug reports and code are welcome. [CONTRIBUTING.md](docs/CONTRIBUTING.md) shows how to build the app and where
everything lives.

## Thank you

PeekNotch stands on the work of others: [Grok Bot](https://grokbot.yin.wiki/) for how the bot behaves,
[Thinking Orbs](https://www.thinkingorbs.com/) by [Yogesh](https://github.com/yogesharc/thinking-orbs),
[Sparkle](https://sparkle-project.org/) for updates,
[touchbar-claude](https://github.com/nokzon/touchbar-claude) by [@nokzon](https://github.com/nokzon) for the
Touch Bar, and [pi-infobar](https://github.com/phun333/pi-infobar) by [@phun333](https://github.com/phun333),
where the Dashboard's layout and look began.

Free and open source under the [MIT License](LICENSE). Orbs and Sparkle have [their own](licenses/).
