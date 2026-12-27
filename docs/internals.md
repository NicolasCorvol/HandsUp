# How HandsUp works, and where it can break

For whoever has to fix HandsUp after an update of Claude Code, VS Code or macOS. Each feature says how it is made, what it relies on, how to check that this still holds, and what to change.

Observed with Claude Code 2.1.354 on macOS, December 2026.

## Where to look first

| Symptom | Section |
|---|---|
| No agent in the list, or a missing one | [List of agents](#list-of-agents) |
| Wrong state, or "Unknown state" | [States](#states) |
| A click does nothing, or opens the wrong window or conversation | [Click to open](#click-to-open) |
| Wheel missing or wrong figures | [Usage wheel](#usage-wheel) |
| No Allow and Deny under an agent | [Approval](#approval) |
| A short-lived "probe" agent appears | [Usage wheel](#usage-wheel) |

## The three parts

| Part | Role | Knows about Claude Code |
|---|---|---|
| `Sources/ClaudeAdapterCore` | reads Claude Code and writes files | yes |
| `Sources/EditorSupport`, `Sources/handsup-adapter` | VS Code windows and processes; the program that runs the adapter | |
| `Sources/HandsUpCore` | the file formats ([state format](state-format.md)) | no |
| `Sources/HandsUp` | the app, which displays the files | no |

**Almost every fragility is in the adapter.** An API change should not require touching the app.

The app starts the adapter and restarts it 5 seconds after it stops (`AdapterProcess.swift`). The adapter stops by itself when the app is gone. Everything it writes is under `~/Library/Application Support/HandsUp/`:

| Folder | Content |
|---|---|
| `agents/` | one file per agent |
| `usage/` | one file per source, with its limits |
| `background/` | the numbers of running tasks and agents of a session, from the Stop hook |
| `probe/` | empty; the folder from which the limits are asked |

To see what the adapter produces:

```sh
cat ~/Library/Application\ Support/HandsUp/agents/*.json
cat ~/Library/Application\ Support/HandsUp/usage/*.json
```

## List of agents

**How.** Every 500 ms, `ClaudeAdapter.refresh()` reads `~/.claude/sessions/*.json` (or `$CLAUDE_CONFIG_DIR/sessions`). It keeps a session if its process is alive, its `kind` is `interactive` or absent, and its folder is not `probe/`. The app reads `agents/` twice a second (`AgentStore.swift`).

**Relies on** (undocumented): one JSON file per process, with these fields, decoded in `ClaudeSession.swift`.

| Field | Used for | If it disappears |
|---|---|---|
| `pid`, `sessionId` | identity | the session is not shown |
| `cwd` | project and grouping | grouped under "Other" |
| `name` | title | the folder name is shown |
| `kind` | hiding non-interactive sessions | every session is shown |
| `entrypoint` | `claude-vscode` gets the exact-conversation link; `cli` is a terminal | a click only brings the window or the tab forward |
| `status`, `waitingFor`, `promptedAt`, `statusUpdatedAt`, `startedAt` | [state](#states) and its date | see below |

**Check.** `cat ~/.claude/sessions/*.json` while an agent runs.

**Fix.** `ClaudeSession.swift` for renamed fields, `ClaudeAdapter.sessions()` for the filter or the location.

## Codex, tried and removed

HandsUp listed Codex in VS Code for a short time (commit `e6bfd18`). Removed in December 2026, after trying it with extension 26.1218 on macOS:

- **Approvals.** The `PermissionRequest` hook runs, and its `allow` counts, but Codex shows its own request only once the hook has returned. Waiting for HandsUp would block the answer in VS Code. Without the hook, a request looks like work.
- **Questions.** `request_user_input_async` is written in the session file, but no hook can answer it.
- **Closed conversations.** Nothing tells which conversation is on screen, and the extension keeps one loaded for up to 3 hours after you leave it.

Worth another look if Codex lets a hook answer while its own request is shown ([openai/codex#39447](https://github.com/openai/codex/issues/39447)).

## States

**How.** `ClaudeSession.agentStatus`:

| `status` | Also | State |
|---|---|---|
| `busy` | | Working |
| `waiting` | `waitingFor` is `permission prompt`, `sandbox request` or `worker request` | Needs approval |
| `waiting` | any other `waitingFor` | Has a question |
| `idle` | `promptedAt` present | Done |
| `idle` | no `promptedAt` | Ready |
| anything else | | Unknown state |

**Relies on** these exact strings (undocumented).

**Tasks still running.** `scripts/track-background-tasks.sh install` adds `Stop` and `UserPromptSubmit` hooks which run `handsup-stop-hook`, shipped in the app. It writes the length of `background_tasks` (documented hook input, seen with 2.1.358) and how many of them have an agent's `type` (`BackgroundTasks.agentTypes`) to `background/<source>.<session>.json`, two bare numbers, and removes the file at zero. The adapter adds it to a Done agent, shown as Replied. While a background subagent runs, the session stays `busy`: a report written during that busy period also makes it Replied, and `UserPromptSubmit`, which fires when a task wakes the agent, removes it. The number only changes when the agent finishes answering: a task stopped without waking the agent stays counted until the next answer. Crons are not counted.

**Known limits.** An interrupted agent is shown as Done. A new kind of approval in `waitingFor` would be shown as a question.

**Check.** Put an agent in each situation and read its session file.

**Fix.** The `switch` in `ClaudeSession.swift`, and the cases of `mapsClaudeStatus` in the tests.

## Click to open

**How.** The adapter writes the steps of a click in the agent's file; `AgentStore.open` follows them 0.4 s apart.

1. Find the application: walk up the parents of the session's process until one is inside an `.app` (`ProcessInspector.owningApp`).
2. In VS Code, bring forward the window that holds the session's folder. The list of open windows comes from `~/Library/Application Support/Code/User/globalStorage/storage.json` (`EditorWindows.swift`).
3. Open `vscode://anthropic.claude-code/open?session=<id>&windowId=<n>`.

`<n>` is found from the log file that the window's extension host keeps open, `…/logs/<date>/window<N>/…` (`ProcessInspector.windowNumber`).

For an agent in a terminal (`entrypoint` is `cli`):

| Terminal | A click | Tried by hand |
|---|---|---|
| Terminal | selects the tab that has the session's device (`ProcessInspector.tty`), then brings Terminal forward | not yet; states, approval, questions and End Session were |
| VS Code's own | step 2 only: the link would open the conversation a second time | not yet |
| any other | step 1 only | no |
| under tmux or screen | nothing: their server has no application among its parents | no |

The parents are read with `PROC_PIDT_SHORTBSDINFO`: Terminal starts each tab through `login`, which runs as root, and macOS refuses the full `PROC_PIDTBSDINFO` for it.

The tab is selected by `TerminalTabs.swift`, which runs `osascript` with a fixed script and the device as its argument. macOS asks once whether HandsUp may control Terminal. On a refusal (error -1743), the click only brings Terminal forward and HandsUp says so once. The app is signed without a certificate, so macOS may ask again after a rebuild. To be asked again: `tccutil reset AppleEvents local.handsup.HandsUp`.

**Relies on**, none of it documented as a stable interface:

| What | If it changes |
|---|---|
| the link of the Claude Code extension and its `session` and `windowId` parameters | the conversation is not selected |
| `windowsState` in `storage.json` | the right window is not brought forward |
| the `logs/<date>/window<N>/` path | the link may act in the wrong window |
| the bundle identifiers of VS Code | treated as an unknown application |
| `tty`, `selected` and `frontmost` in Terminal's scripting dictionary | Terminal comes forward without the right tab |

**Check.**

```sh
open "vscode://anthropic.claude-code/open?session=<sessionId>"
plutil -extract windowsState json -o - ~/Library/Application\ Support/Code/User/globalStorage/storage.json
lsof -p <pid of the session's parent> | grep /logs/
```

**Fix.** `ClaudeAdapter.link` for the link, `EditorWindows.swift` for the window list, `ProcessInspector.windowNumber` for the number. To support another VS Code build, add a line to `Editor.known`.

**Safety.** The app follows only what `OpenStepValidator` accepts: links except a few schemes such as `file:`, applications by identifier, folders and `.code-workspace` files, and the device of a Terminal tab. A step can never be a command. Keep it that way.

## Usage wheel

**How.** While an agent is working, every 3 minutes and once when the work stops, `UsageProbe` runs:

```sh
claude -p /usage --safe-mode --strict-mcp-config --no-session-persistence --no-chrome
```

No model is called and no tokens are used. It keeps the lines of this form and writes them to `usage/claude-code.json`:

```
Current session: 21% used · 1h 43m of 5h · resets Dec 24 at 4:30am (Europe/Paris)
Current week (all models): 4% used · day 7 of 7 · resets Dec 24 at 4pm (Europe/Paris)
```

`claude` is looked for in `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin` and `/usr/local/bin`, else taken from a running session. The call is stopped after 30 seconds.

The app shows the first limit (the session), or the fullest one once it reaches 80 %. The wheel turns orange at 80 and red at 95 (`UsageFooter.swift`). A report older than 5 hours is ignored. Reaching 80 % brings the window back once per period (`PanelController.newLowAllowance`).

**Relies on:**

| What | If it changes |
|---|---|
| the English text of `/usage`, meant for people and not for programs | the wheel disappears |
| `/usage` working with `-p` | the wheel disappears |
| the options above | the call fails and the wheel disappears after 5 hours |
| the location of `claude` | no wheel unless a session is running |
| the asking process being listed with `cwd` equal to `probe/` | a "probe" agent flashes in the list every 3 minutes |

An account billed by the token has no limits, so no wheel: that is expected.

**Check.** Run the command above and compare with the expected lines.

**Fix.** `UsageProbe.parse` and the test `readsTheLimitsThatClaudeCodePrints` for the text (paste the new output into it), `UsageProbe.ask` for the options, `refreshIfDue` for the locations and the frequency.

## Characters, colours and names

**How.** A character is a 14 × 14 grid written as text (`Creature.swift`); `Face.swift` adds the arms, eyes and mouth of each state. There is one character per project and one colour per conversation. Both are picked from the folder or conversation identifier, so they usually stay the same from one launch to the next. Titles, colours and characters chosen by right-click are saved in the app's preferences (`AgentPreferences.swift`); the conversation itself is not modified.

**Relies on** nothing outside the app.

**Limits.** With more projects than characters (5), or more conversations in a project than colours (6), some are reused.

**Fix.** To add a character, follow the comment at the top of `Creature.swift`; the test `creaturesFitTheGrid` checks it. To see them all: `HANDSUP_SHEET=/tmp/sheet.png scripts/test.sh`.

## Approval

**How.** `scripts/approve-from-handsup.sh install` adds a `PermissionRequest` hook which runs `handsup-approval-hook`, shipped in the app. The hook connects to the app's socket, `approval.sock`, sends what is asked and waits. The app shows it under the agent, folded (`ApprovalBox.swift`), and sends back `allow`, `deny` or the chosen options of a question, which the hook prints for Claude Code. An answer to a question is an `allow` with the tool's input and an `answers` field. With no output (app closed, hook not able to answer), only Claude Code's own dialog remains.

The hook checks that the program listening is the `HandsUp` next to it. This does not protect against a malicious program already running under your account, which can change your Claude Code settings.

Ignored by the hook: `ExitPlanMode`, subagents (`agent_id`), and requests over 32 KB. A long content scrolls.

An answer given in VS Code is not reported to the hook. The app removes the buttons when the agent no longer waits for you (`Approvals.swift`), or when the hook goes away. When it removes them, it closes the connection, so the hook stops waiting.

**Relies on:**

| What | If it changes |
|---|---|
| the `PermissionRequest` hook, its input and its output (documented) | no buttons, or a click without effect |
| VS Code and the terminal keeping their dialog while the hook runs (observed, not documented) | the request would only show in HandsUp |
| a late answer of the hook being ignored | a click in HandsUp could matter after you answered in VS Code |
| `AskUserQuestion` answered through `updatedInput.answers` | a question cannot be answered from HandsUp |
| `agent_id` in the input of subagents | a background subagent's dialog would wait for the hook |

**Check.** Install, ask an agent for a command that needs approval, and answer it once in each place.

**Fix.** `ApprovalHook.swift`. Run the install again if the app's folder moves.

## Floating window

**How.** A borderless panel that stays on top and does not take the keyboard, except to type a title (`PanelController.swift`). It unfolds when an agent finishes, asks or needs an approval. Folded, it is a strip of heads against the nearest screen edge (`ScreenEdge.swift`).

Pop-ups can be paused for a while, until a typed time, or until resumed, and an agent or a project snoozed, from the moon at the bottom or by right-click (`Quiet.swift`). A typed time is read in 24-hour form (`14:30`, `14h30`, `1430`), today if still to come, otherwise tomorrow, in a small dialog (`PauseUntilDialog.swift`). A paused or snoozed agent no longer unfolds the window, blinks or reminds; what happened meanwhile is shown when the pause or the snooze ends. Timed pauses and snoozes are kept across launches.

**Relies on** public macOS interfaces only (macOS 14 or later).

**Watch out.** The window's size is computed by hand, in `AgentList.size` and `UsageFooter.height`. Anything added to the window must be counted there, or it gets cut off.

## After changing something

```sh
scripts/test.sh
scripts/build-app.sh
```

Then quit HandsUp with its cross and run `open build/HandsUp.app`.

The tests use made-up data: they pass even if Claude Code has changed its formats. Only the checks above tell.
