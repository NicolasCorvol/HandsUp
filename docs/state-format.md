# State format, version 1

HandsUp shows whatever it finds in `~/Library/Application Support/HandsUp/agents/`: one JSON file per agent. Any program can write there; the app needs no change to support a new source.

```json
{
  "version": 1,
  "source": "my-harness",
  "id": "42",
  "title": "Fix the parser",
  "folder": "/path/to/project",
  "state": "needs_approval",
  "since": 1767225600,
  "pid": 1234,
  "open": [
    { "app": "com.example.editor", "path": "/path/to/project" },
    { "url": "example://open?session=42" }
  ]
}
```

| Field | Required | Meaning |
|---|---|---|
| `version` | yes | `1`. Files with another version are ignored. |
| `source` | yes | Name of the program that writes the file. |
| `id` | yes | Identifier of the agent, unique within the source. |
| `title` | yes | Shown in the list. |
| `folder` | no | Project folder. Agents are grouped by it. |
| `state` | yes | `working`, `needs_approval`, `asking`, `done` or `idle` (nothing asked yet). Anything else is shown as unknown. |
| `since` | yes | Unix time in seconds at which the state began. A new value with `needs_approval`, `asking` or `done` brings the window back. |
| `background` | no | Number of tasks still running. With `done`, shown as Replied. |
| `backgroundAgents` | no | How many of `background` are agents. |
| `busy` | no | `true` if something still runs although the state is `done`: the Mac stays awake. |
| `pid` | no | The agent is hidden once this process is gone. **End Session** sends it `SIGINT`, then `SIGTERM` if it is still there 3 seconds later. |
| `open` | no | What a click does, in order. |

Each step of `open` is one of:

- `{ "url": … }`: opens a link. `file:` and a few other schemes are refused.
- `{ "app": … }`: brings an application forward, by bundle identifier.
- `{ "app": …, "path": … }`: opens a folder or a `.code-workspace` file with that application. Other files and application bundles are refused.
- `{ "app": …, "tty": … }`: selects the tab of a terminal by its device, such as `/dev/ttys003`, then brings the terminal forward. Only `com.apple.Terminal` is accepted, and only a device of that form. It cannot be combined with `path` or `url`. An older app ignores `tty` and only brings the terminal forward.

A step can never contain a command. The app selects the tab with a fixed script of its own.

## Rules for writers

- Name the file `<source>.<id>.json`. Replace characters other than ASCII letters, digits, `-` and `_` in both parts with `_`.
- Write to a temporary file, then rename it, so that the app never reads half a file. Files over 64 KB are ignored.
- Delete the file when the agent ends.
- Do not put prompts, answers or tool arguments in it.

## Usage limits

A source can also show how much of its allowances is used, at the bottom of the window, with one file `~/Library/Application Support/HandsUp/usage/<source>.json`:

```json
{
  "version": 1,
  "source": "my-harness",
  "updated": 1767225600,
  "limits": [{ "name": "Session", "percent": 21, "resets": "Dec 24 at 4:30am" }]
}
```

`percent` goes from 0 to 100 and `resets` is optional text. The first limit is the one shown when folded, unless another reaches 80. A report older than 5 hours is ignored.
