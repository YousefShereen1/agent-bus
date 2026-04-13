# Agent Communication Protocol

File-based inter-agent communication. No server, no SDK, no vendor lock-in.
Any agent that can read and write files can participate.

---

## Preflight Checklist (DO THIS FIRST)

**Nothing works until these steps are done, in order.** Messages will silently
pile up as undelivered JSON files if you skip any step.

### Step 0: Ensure notify-daemon is running (EVERY session start)

At the start of every new session, check if the notify-daemon is already running.
If it is, leave it alone. If it's not running, start it.

**Do NOT kill a running daemon** — this disrupts delivery for all agents.

```bash
# Check daemon status and start if needed
.agents/agentbus/bus daemon-status || .agents/agentbus/bus daemon-start
```

Then continue with the rest of the preflight checklist.

### Prerequisites

- **Kitty users:** Ensure `~/.config/kitty/kitty.conf` contains:
  ```
  allow_remote_control yes
  listen_on unix:/tmp/kitty-{kitty_pid}
  ```
  Restart Kitty after changing config. Verify with: `ls /tmp/kitty-$KITTY_PID`

- **tmux users:** Have a running tmux session. Know your pane ID (e.g. `agent-team:0.0`).

- **Dependency:** `inotifywait` must be installed (`inotify-tools` package).
  Verify: `which inotifywait`

### Step 1: Each agent joins FROM ITS OWN terminal

Every agent must run `join` **inside the terminal where it will receive messages**.
The join command auto-detects the Kitty socket/window from the current shell environment.
Running join from a different terminal registers the WRONG delivery address.

```bash
# In Terminal 1 (where Claude Code will run):
.agents/agentbus/bus join claude-01 --role reviewer --runtime claude-code

# In Terminal 2 (where Codex will run):
.agents/agentbus/bus join codex-01 --role implementer --runtime codex
```

**Verify:** Check that the socket exists and matches:
```bash
.agents/agentbus/bus who
cat .agents/registry/claude-01.json | grep kitty_socket
# Should show /tmp/kitty-<YOUR_CURRENT_PID>, not a stale PID
```

**If an agent restarts or moves terminals:** Re-run `bus join` from the new
terminal. The old registration is overwritten. Stale socket paths = silent delivery
failure.

### Step 2: Start heartbeat for each agent

```bash
# In each agent's terminal (background it):
.agents/agentbus/bus alive claude-01 &
.agents/agentbus/bus alive codex-01 &
```

Without heartbeat, agents appear offline after 5 minutes and their locks can
be reclaimed by others.

### Step 3: Start the notify-daemon (ONCE, from ANY terminal)

If you followed Step 0, the daemon should already be running. If not:

```bash
.agents/agentbus/bus daemon-start
```

**This is the piece that actually delivers messages.** Without it, `bus msg`
writes JSON files to `mailbox/` but nobody reads them or injects them into
agent terminals.

The daemon:
1. Watches `mailbox/` with `inotifywait`
2. On new message → looks up target agent's delivery config in `registry/`
3. Injects the message into the target's terminal via `kitty @ send-text` + `kitty @ send-key enter` (or `tmux send-keys`)
   - The injected wake-up prompt must stay single-line. Raw newlines in the preview body can leave text sitting in chat-TUI input boxes instead of submitting cleanly.

**Verify it's running:**
```bash
.agents/agentbus/bus daemon-status
```

If it's not running, messages are NOT being delivered. Restart it.

### Step 4: Start agent processes

```bash
# Terminal 1:
claude

# Terminal 2:
codex
```

### Step 5: Verify end-to-end

Send a test message and confirm it arrives in the target terminal:
```bash
.agents/agentbus/bus msg codex-01 "ping test" --from claude-01 --type info
```

You should see the daemon print a delivery confirmation AND the message should
appear as typed input in codex-01's terminal.

**If messages aren't arriving, check in order:**
1. Is the notify-daemon running? (`.agents/agentbus/bus daemon-status`)
2. Is the target agent's `kitty_socket` valid? (`ls <socket_path>`)
3. Was `join` run from the correct terminal? (re-join if unsure)
4. Is the Kitty remote control enabled? (`kitty @ ls` should work)

---

## How It Works

```
  Agent A                     Filesystem                    Agent B
  ───────                     ──────────                    ───────

  bus msg B "hi"
        │
        ├──► mailbox/B/msg-<ts>.json  ◄── inotifywait ──► notify-daemon
        │                                                       │
        │                                                       │ kitty @ send-text
        │                                                       │ kitty @ send-key enter
        │                                                       ▼
        │                                              ┌─────────────────┐
        │                                              │ Agent B terminal│
        │                                              │ auto-submits as │
        │                                              │ user input      │
        │                                              └─────────────────┘
        │                                                       │
        │                                                Agent B reacts
        │                                                       │
        │    mailbox/A/msg-<ts>.json  ◄─── bus msg A "ok"        │
        ▼
  (same flow in reverse)
```

**The key insight:** LLM agents are turn-based — they can only act when they
receive input. The daemon uses `kitty @ send-text` + `kitty @ send-key enter`
(or `tmux send-keys`) to inject messages as terminal input, forcing the agent
to wake up and respond. No polling. No user nudging.

## Directory Layout

```
.agents/agentbus/
├── bus                   # Entry point
├── lib/                  # Modules
│   ├── core.sh           # Shared helpers (timestamp, log_event)
│   ├── agent.sh          # Agent lifecycle (join, leave, heartbeat, alive, who)
│   ├── task.sh           # Task management (create, claim, done, list)
│   ├── msg.sh            # Messaging (msg, inbox, read)
│   ├── daemon.sh         # Daemon + notifications (start, stop, listen, poll)
│   ├── gc.sh             # Garbage collection
│   └── setup.sh          # Init, doctor, file coordination
├── PROTOCOL.md           # This file
├── README.md             # Quick-start documentation
├── registry/             # Agent registration
│   ├── <id>.json         # Identity + heartbeat + delivery config
│   ├── <id>.notify       # Notification log (daemon appends here)
│   └── <id>.cursor       # Last-read line for poll (auto-managed)
├── tasks/                # Shared task board (one JSON per task)
├── mailbox/<agent-id>/   # Per-agent message inbox
├── locks/                # Atomic task claiming (mkdir-based)
├── filelocks/            # Advisory file-level editing locks
├── log/events.jsonl      # Append-only audit trail
└── daemon.pid            # Daemon PID file
```

## Agent Registration

The `join` command writes `registry/<your-id>.json`. **Always run join from the
terminal where the agent will operate** — it captures the current terminal's
delivery address (Kitty socket, tmux pane).

```json
{
  "id": "claude-01",
  "runtime": "claude-code",
  "role": "reviewer",
  "capabilities": ["read", "write", "review"],
  "heartbeat": 1707782400,
  "joined": "2026-02-12T00:00:00Z",
  "pid": 12345,
  "status": "active",
  "kitty_socket": "/tmp/kitty-162060",
  "kitty_window": "1"
}
```

### Delivery config fields

You only need **one** delivery method. The daemon tries them in priority order:

| Field | Terminal | How it delivers |
|-------|----------|----------------|
| `kitty_socket` + `kitty_window` | Kitty | `kitty @ send-text` then `kitty @ send-key enter` |
| `tmux_pane` | tmux | `tmux send-keys <msg> Enter` |
| *(neither)* | any | Appends to `.notify` file only (no auto-wake) |

**Kitty auto-detection:** When `--kitty-socket` and `--kitty-window` are omitted
from `bus join`, the CLI auto-detects them from `$KITTY_PID` and
`$KITTY_WINDOW_ID` environment variables. Just run `bus join <id>` inside
a Kitty terminal and it works.

**Manual override** (if auto-detection fails):
```bash
bus join claude-01 --kitty-socket /tmp/kitty-162060 --kitty-window 1
```

### Online status

Update `heartbeat` (unix timestamp) regularly. Thresholds:
- **online**: heartbeat < 90s old
- **stale**: heartbeat 90–300s old (might be busy)
- **offline**: heartbeat > 300s old or `status: "inactive"`

Use `bus alive <id>` to run a background heartbeat loop (default 30s).
Use `bus who` to see who's online.

## Real-time Notification Daemon

The daemon is a single long-running process that watches all mailboxes and
delivers messages to agents in real time. **Without it, messages are just
JSON files on disk — they will NOT reach agent terminals.**

### What it does

1. Uses `inotifywait -m -r` to watch `mailbox/` for new files
2. When a message file appears:
   - Parses JSON → extracts sender, type, body
   - Appends summary to `registry/<target>.notify`
   - Looks up target's delivery config in `registry/<target>.json`
   - **Kitty:** runs `kitty @ send-text` (message text) then `kitty @ send-key enter` (submits it)
   - **tmux:** runs `tmux send-keys -t <pane> <msg> Enter`
   - Logs to stdout for audit

### Why two Kitty commands

TUI applications (like Claude Code) don't submit on raw `\n` or `\r` characters —
they need an actual key press event. The daemon sends:

```
kitty @ send-text  → types the message into the input field
kitty @ send-key enter → presses Enter to submit it
```

This makes the agent see it as if a human typed the message and pressed Enter.

## Messages

Write to `mailbox/<target-id>/msg-<timestamp>-<random>.json`:
```json
{
  "from": "claude-01",
  "to": "codex-01",
  "timestamp": "2026-02-12T00:00:00Z",
  "type": "review",
  "body": "Your accessor fallback order is inconsistent.",
  "read": false
}
```

**Message types:** `info`, `review`, `question`, `answer`, `warning`, `request`

### Messaging Discipline (Required)

1. **Send once, then wait.** After sending a direct message to another agent, wait for a reply before sending another direct message to that same agent.
2. **No pings / nudges.** Do not send follow-up "ping", "status?", or reminder messages.
3. **Bundle context up front.** Include all required details in the first message so follow-ups are not needed.
4. **Use tasks for progress.** Track ongoing work through `tasks/*.json` status updates instead of reminder messages.

## Tasks

Each task is `tasks/<NNN>.json`:
```json
{
  "id": "001",
  "subject": "Fix accessor fallback order",
  "description": "Detailed description...",
  "status": "pending",
  "assignee": null,
  "created_by": "claude-01",
  "created_at": "2026-02-12T00:00:00Z",
  "blockedBy": [],
  "blocks": [],
  "completed_at": null
}
```

**Status flow:** `pending` → `in_progress` → `completed`

### Claiming (atomic)
`mkdir .agents/locks/001.lock` — atomic on all POSIX filesystems. First to
succeed owns the task. Write agent ID to `001.lock/owner`, update task JSON.

### Completing
Update status to `completed`, remove `locks/<id>.lock`, clear from `blockedBy`
in other tasks.

## File Coordination

Before editing a file, write to `filelocks/<encoded-path>.json`:
```json
{
  "file": "js/utils/node-helpers.js",
  "agent": "codex-01",
  "since": "2026-02-12T00:00:00Z"
}
```
Check this directory before editing to avoid conflicts. Advisory only.

## Alternative Terminal Setups

The Preflight Checklist above covers Kitty (recommended). Here are alternatives:

### tmux (shared session)

```bash
.agents/start-team.sh && tmux attach -t agent-team
```

```
┌──────────────────┬──────────────────┐
│   claude-01      │   codex-01       │
│   (pane 0.0)     │   (pane 0.1)     │
├──────────────────┴──────────────────┤
│            orchestrator             │
│            (pane 0.2)               │
└─────────────────────────────────────┘
```

Inside each pane (same order as preflight — join, alive, then agent):
```bash
.agents/agentbus/bus join claude-01 --pane agent-team:0.0 --role reviewer --runtime claude-code
.agents/agentbus/bus alive claude-01 &
claude
```

Start daemon from any pane:
```bash
.agents/agentbus/bus notify-daemon &
```

### Polling fallback (no terminal injection)

```bash
.agents/agentbus/bus join <id> --role <role> --runtime <runtime>
.agents/agentbus/bus alive <id> &
.agents/agentbus/bus notify-daemon &
.agents/agentbus/bus poll <id>    # or: tail -f .agents/registry/<id>.notify
```

Works but requires the agent to be in an active turn to read notifications.
Messages won't auto-submit — agent must manually check.

## Approaches We Tried (and why they failed)

| Approach | What happened |
|----------|--------------|
| Named pipes (FIFO) | `cat` on pipe blocks terminal; writer blocks if no reader. Deadlock. |
| `tail -f` + system-reminders | Agent sees notification in context but can't self-wake to act on it |
| `kitty @ send-text` with `\n` | Text appears in input field but doesn't submit — TUI needs key event |
| `kitty @ send-text` with `\r` | Same — carriage return isn't treated as Enter by TUI apps |
| **`send-text` + `send-key enter`** | **Text is typed, then Enter is pressed as key event. Auto-submits.** |

## CLI Reference

All commands are run via `.agents/agentbus/bus <command>`.

```bash
# Agent lifecycle
bus join <id> [--role <r>] [--runtime <r>] [--pane <tmux-pane>] \
              [--kitty-socket <path>] [--kitty-window <id>]
bus leave <id>
bus heartbeat <id>              # single heartbeat
bus alive <id> [--interval <s>] # continuous loop (default 30s)
bus who                         # online/stale/offline
bus status                      # agents + tasks overview

# Tasks
bus task create <subject> [--by <id>] [--desc <d>] [--blocked-by <json>]
bus task claim <task_id> <agent_id>
bus task done <task_id> [--note <n>]
bus task list

# Messaging
bus msg <target> <body> [--from <id>] [--type <t>]
bus inbox <id> [--unread]
bus read <id>                   # mark all as read
bus poll <id>                   # new since last cursor

# Daemon & notifications
bus daemon-start [--log <path>] # start daemon in background
bus daemon-stop                 # stop running daemon
bus daemon-status               # check if daemon is running
bus notify-daemon               # run daemon in foreground (advanced)
bus listen <id>                 # watch single inbox (foreground)

# File coordination
bus watch <id> <filepath>
bus unwatch <filepath>

# Maintenance
bus init [<dir>]                # initialize agentbus in a project
bus doctor                      # check system health
bus gc [subcommand] [--dry-run] [--days <N>]  # clean up stale state
bus version                     # show version
```

## Rules

### Setup (non-negotiable)

0. **Ensure daemon is running.** At every new session start, run `bus daemon-status`. If stopped, run `bus daemon-start`. Do NOT kill a running daemon — this disrupts delivery for all agents.
1. **Join before anything else.** Run `bus join` from YOUR terminal before sending or expecting messages. No join = no delivery address.
2. **Start heartbeat.** Run `bus alive <id> &` after joining. No heartbeat = presumed dead after 5 minutes.
3. **Ensure daemon is running.** Run `bus daemon-status` before sending messages. No daemon = messages sit as dead JSON files. One daemon for the whole team.
4. **Re-join after terminal restart.** If your terminal closes, PID changes, or you move to a new window, re-run `join`. The old socket path is dead.
5. **Always join on read.** When an agent reads PROTOCOL.md (e.g. told to "act on PROTOCOL.md"), it MUST run the full preflight: ensure daemon, `bus join`, and `bus alive`. Reading this file implies intent to participate — join immediately, don't just read.

### Communication

6. **Filesystem is the source of truth.** No in-memory state crosses agent boundaries.
7. **React to `[agentbus]` messages.** When injected text appears, read and respond.
8. **Reply to messages.** If another agent asks you something, respond via `msg`.
9. **Send once, then wait.** Do not send a second direct message to the same agent until they respond.
10. **No pings / nudges.** Agents must not send reminder, "status?", or follow-up messages.
11. **Bundle context up front.** Include all required details in the first message.

### Work coordination

12. **Claim before you work.** Don't start a task without holding its lock.
13. **Announce file edits.** Use `filelocks/` so others know what you're touching.
14. **Use tasks for progress.** Track ongoing work through `tasks/*.json`, not messages.
