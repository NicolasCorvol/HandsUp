# HandsUp

A small floating window for macOS that shows what your Claude Code agents are doing **in VS Code**. Tuck it away and work on something else: it comes back when an agent finishes or needs you. Click an agent to go to its conversation.

![HandsUp, unfolded and tucked away](docs/screenshot.png)

## Install

Needs macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/NicolasCorvol/HandsUp.git
cd HandsUp
scripts/build-app.sh
open build/HandsUp.app
```

The first click makes VS Code ask whether the Claude Code extension may open the link.

Optional: `scripts/launch-with-claude.sh install` makes HandsUp open with Claude Code. It adds two hooks to your Claude Code settings; `uninstall` removes them.

Recommended: `scripts/track-background-tasks.sh install` tells apart an agent that is **Done** from one that has **Replied** while tasks are still running in the background (one hand up). It adds `Stop` and `UserPromptSubmit` hooks to your Claude Code settings; `uninstall` removes it.

Optional: [answer permission requests and questions from HandsUp](#answering-from-handsup).

## Use

- **Arrow in the corner:** tuck the window into a strip of heads.
- **Arrow on an agent, or a project's name:** fold it. It comes back when its state changes.
- **Right-click an agent:** rename it, change its colour or its project's character, snooze it, or end its session (its process is stopped; it asks first if the agent has not finished).
- **Moon at the bottom:** pause pop-ups for 30 minutes, an hour, two hours, until the next 9:00, until a time you type (such as 14h30), or until you resume; the moon shows how long is left. Pop-ups that arrived during the pause come back when it ends.
- **Right-click an agent or a project's name:** snooze it for a while. A snoozed agent stays in the list with a moon, but no longer opens the window or reminds you until the snooze ends.
- **Right-click the hand in the menu bar:** fold finished agents, pause pop-ups, let the Mac sleep.
- **While you are away:** the Mac stays awake as long as an agent works, and you are reminded every five minutes of one that waits for you.
- **Characters:** they type while working or waiting for background tasks, wave when they need you, and briefly celebrate when they finish. They stay still when macOS Reduce Motion is enabled or the agent is snoozed.
- **Wheel at the bottom:** how much of your Claude plan is used.

## Answering from HandsUp

Off until you turn it on, after building the app:

```sh
scripts/approve-from-handsup.sh install
```

An agent that asks for a permission then gets **Allow** and **Deny**; one that asks a question gets **Answer…**. A click unfolds the command or the question. VS Code or the terminal keeps asking too, and the first answer wins. Free-text answers, plans and background subagents are answered in VS Code. Open a new conversation for it to apply.

**Installing it is your approval of a hook.** It adds a `PermissionRequest` hook to your own Claude Code settings (`~/.claude/settings.json`, copied first): a program of HandsUp that runs every time Claude Code asks you something, in **all your projects**, and that can answer in your place. Know what that means before you install it:

- **Allow is a real approval.** The command runs, or the file changes, with your rights. It may not be reversible.
- **You can allow without reading.** The buttons work while the command is folded. Unfold it first if in doubt.
- **The program must stay trustworthy.** The hook runs what is in `build/HandsUp.app`. Whoever can write there, an agent working in this folder included, could make it approve anything.
- **It is no shield.** The hook only takes the answer of the HandsUp app next to it, but a malicious program already running under your account can change your Claude Code settings anyway.
- **What is asked passes through HandsUp**, to be shown. It is not saved or sent anywhere.
- **It may break.** That VS Code keeps its own dialog while the hook waits was observed, not promised.

With HandsUp closed, the hook does nothing. To turn it off, run `scripts/approve-from-handsup.sh uninstall`; do it too before you move or delete this folder.

## Good to know

- Made for Claude Code in VS Code. Agents in macOS's Terminal work too: states, answers and End Session were tried there. A click selects the agent's tab; this part is new and has not been tried by hand yet. The first time, macOS asks whether HandsUp may control Terminal; if you refuse, a click only brings Terminal forward.
- In VS Code's own terminal, a click brings the window of the agent's folder forward, not the terminal tab. Other terminals are only brought forward, and have not been tried. Under tmux or screen, a click does nothing.
- Everything stays on your Mac. Prompts and answers are never read; with approval from HandsUp installed, what an agent asks to do is shown, and never saved. For the wheel, HandsUp asks Claude Code (`claude -p /usage`), which fetches your limits from Anthropic.
- It relies on undocumented parts of Claude Code and VS Code, so an update can break it.
- To uninstall, run the `uninstall` of the scripts you installed, quit HandsUp, then delete the app and `~/Library/Application Support/HandsUp`.

## More

- [Internals](docs/internals.md): how it works and what to check when it breaks. Run the tests with `scripts/test.sh`.
- [State format](docs/state-format.md): plug in another agent without changing the app.

HandsUp is an independent project, not made or endorsed by Anthropic or Microsoft. [MIT license](LICENSE).
