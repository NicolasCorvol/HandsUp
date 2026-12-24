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

## Use

- **Arrow in the corner:** tuck the window into a strip of heads.
- **Arrow on an agent, or a project's name:** fold it. It comes back when its state changes.
- **Right-click an agent:** rename it, change its colour or its project's character.
- **Moon at the bottom:** pause pop-ups.
- **Right-click the hand in the menu bar:** fold finished agents, let the Mac sleep.
- **While you are away:** the Mac stays awake as long as an agent works, and you are reminded every five minutes of one that waits for you.
- **Wheel at the bottom:** how much of your Claude plan is used.

## Good to know

- Made for Claude Code in VS Code. Agents in a terminal should show up, but this is not tested.
- Everything stays on your Mac. Prompts and answers are never read. For the wheel, HandsUp asks Claude Code (`claude -p /usage`), which fetches your limits from Anthropic.
- It relies on undocumented parts of Claude Code and VS Code, so an update can break it.
- To uninstall, quit HandsUp, then delete the app and `~/Library/Application Support/HandsUp`.

## More

- [Internals](docs/internals.md): how it works and what to check when it breaks. Run the tests with `scripts/test.sh`.
- [State format](docs/state-format.md): plug in another agent without changing the app.

HandsUp is an independent project, not made or endorsed by Anthropic or Microsoft. [MIT license](LICENSE).
