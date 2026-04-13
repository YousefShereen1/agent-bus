# daemon.sh — daemon lifecycle and notification commands

_agentbus_daemon_pids() {
  python3 - "$BUS_SCRIPT" <<'PY'
import subprocess, sys
needle = sys.argv[1] + " notify-daemon"
out = subprocess.run(["ps", "-eo", "pid=,args="], capture_output=True, text=True, check=True).stdout.splitlines()
for line in out:
    line = line.strip()
    if not line:
        continue
    pid, _, args = line.partition(' ')
    args = args.strip()
    if needle in args and 'pgrep -af' not in args and 'python3 - ' not in args:
        print(pid)
PY
}

_agentbus_inotify_pids() {
  python3 - "$MAILBOX_DIR" <<'PY'
import subprocess, sys
needle = f"inotifywait -m -r -e create -e moved_to --format %w%f {sys.argv[1]}"
out = subprocess.run(["ps", "-eo", "pid=,args="], capture_output=True, text=True, check=True).stdout.splitlines()
for line in out:
    line = line.strip()
    if not line:
        continue
    pid, _, args = line.partition(' ')
    args = args.strip()
    if needle in args and 'pgrep -af' not in args and 'python3 - ' not in args:
        print(pid)
PY
}

cmd_daemon_status() {
  local pids
  pids=$(_agentbus_daemon_pids)
  if [ -n "$pids" ]; then
    local first_pid
    first_pid=$(printf '%s\n' "$pids" | head -n 1)
    printf '%s\n' "$first_pid" > "$PID_FILE"
    local count
    count=$(printf '%s\n' "$pids" | sed '/^$/d' | wc -l)
    if [ "$count" -gt 1 ]; then
      echo "running ($count daemons: $(printf '%s' "$pids" | tr '\n' ' ' | sed 's/ $//'))"
    else
      echo "running (PID $first_pid)"
    fi
    return 0
  fi
  if [ -f "$PID_FILE" ]; then
    local pid
    pid=$(cat "$PID_FILE")
    echo "dead (stale PID file for process $pid)"
    return 2
  fi
  echo "stopped (no PID file)"
  return 1
}

cmd_daemon_start() {
  local log_file="/tmp/agentbus-daemon.log"
  while [ $# -gt 0 ]; do
    case "$1" in
      --log) log_file="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  local existing_pids
  existing_pids=$(_agentbus_daemon_pids)
  if [ -n "$existing_pids" ]; then
    local first_pid
    first_pid=$(printf '%s\n' "$existing_pids" | head -n 1)
    printf '%s\n' "$first_pid" > "$PID_FILE"
    echo "Daemon already running (PID $first_pid)"
    return 0
  fi

  if [ -f "$PID_FILE" ]; then
    local existing_pid
    existing_pid=$(cat "$PID_FILE")
    if kill -0 "$existing_pid" 2>/dev/null; then
      echo "Daemon already running (PID $existing_pid)"
      return 0
    fi
    rm -f "$PID_FILE"
  fi

  nohup "$BUS_SCRIPT" notify-daemon > "$log_file" 2>&1 &
  local new_pid=$!
  sleep 1
  if kill -0 "$new_pid" 2>/dev/null; then
    echo "Daemon started (PID $new_pid), log: $log_file"
  else
    echo "Daemon failed to start. Check $log_file" >&2
    return 1
  fi
}

cmd_daemon_stop() {
  local pids
  pids=$(_agentbus_daemon_pids)
  local inotify_pids
  inotify_pids=$(_agentbus_inotify_pids)

  if [ -z "$pids" ] && [ -z "$inotify_pids" ]; then
    rm -f "$PID_FILE"
    echo "No daemon processes found"
    return 1
  fi

  if [ -n "$pids" ]; then
    printf '%s\n' "$pids" | xargs -r kill 2>/dev/null || true
    sleep 1
    printf '%s\n' "$pids" | xargs -r kill -9 2>/dev/null || true
  fi
  if [ -n "$inotify_pids" ]; then
    printf '%s\n' "$inotify_pids" | xargs -r kill 2>/dev/null || true
    sleep 1
    printf '%s\n' "$inotify_pids" | xargs -r kill -9 2>/dev/null || true
  fi
  rm -f "$PID_FILE"
  echo "Daemon stopped ($(printf '%s %s' "${pids:-}" "${inotify_pids:-}" | xargs))"
}

cmd_notify_daemon() {
  # Guard against double-start
  if [ -f "$PID_FILE" ]; then
    local existing_pid
    existing_pid=$(cat "$PID_FILE")
    if kill -0 "$existing_pid" 2>/dev/null; then
      echo "Daemon already running (PID $existing_pid). Use 'agentbus daemon-stop' first." >&2
      exit 1
    else
      echo "Removing stale PID file (PID $existing_pid no longer exists)"
      rm -f "$PID_FILE"
    fi
  fi

  echo "$$" > "$PID_FILE"
  trap 'rm -f "$PID_FILE"; exit' INT TERM EXIT

  echo "Notification daemon started. Watching all mailboxes..."
  echo "PID: $$"

  inotifywait -m -r -e create -e moved_to --format '%w%f' "$MAILBOX_DIR" 2>/dev/null | while read -r filepath; do
    [ -f "$filepath" ] || continue
    sleep 0.1

    python3 -c "
import json, sys, os, subprocess

def normalize_prompt_text(value):
    if value is None:
        return ''
    # Terminal chat UIs are much more reliable when the injected wake-up prompt
    # is a single line. Raw newlines can leave the text sitting in the input box
    # instead of being submitted by the follow-up Enter key.
    return ' '.join(str(value).replace('\r', ' ').replace('\n', ' ').split())

filepath = sys.argv[1]
reg_dir = sys.argv[2]

parts = filepath.split('/')
agent_id = None
for i, p in enumerate(parts):
    if p == 'mailbox' and i + 1 < len(parts):
        agent_id = parts[i + 1]
        break
if not agent_id:
    sys.exit(0)

try:
    with open(filepath) as fh:
        d = json.load(fh)
    sender = d.get('from', '?')
    msg_type = d.get('type', 'info')
    body = d.get('body', '')
    summary = f'[{d[\"timestamp\"]}] {sender} -> {agent_id} ({msg_type}): {body}'
except Exception:
    sender = '?'
    body = ''
    summary = f'new message in {filepath}'

# Print to daemon stdout
print(summary, flush=True)

# Append to agent's .notify file
notify_path = os.path.join(reg_dir, agent_id + '.notify')
with open(notify_path, 'a') as nf:
    nf.write(summary + '\n')

# Look up agent's delivery method
reg_path = os.path.join(reg_dir, agent_id + '.json')
if not os.path.exists(reg_path):
    sys.exit(0)

try:
    with open(reg_path) as rf:
        reg = json.load(rf)

    prompt_body = normalize_prompt_text(body)
    short_body = prompt_body[:200] + '...' if len(prompt_body) > 200 else prompt_body
    prompt = f'[agentbus] New message from {sender} ({msg_type}): {short_body}'

    kitty_socket = reg.get('kitty_socket')
    kitty_window = reg.get('kitty_window')
    tmux_pane = reg.get('tmux_pane')

    if kitty_socket and os.path.exists(kitty_socket):
        import shutil, time
        kitty_bin = shutil.which('kitty') or 'kitty'
        sock_arg = f'unix:{kitty_socket}'
        match_arg = f'id:{kitty_window}'
        r1 = subprocess.run([kitty_bin, '@', '--to', sock_arg, 'send-text',
                            '--match', match_arg, '--stdin'],
                           input=prompt, timeout=5, capture_output=True, text=True)
        time.sleep(0.3)
        r2 = subprocess.run([kitty_bin, '@', '--to', sock_arg, 'send-key',
                            '--match', match_arg, 'enter'],
                           timeout=5, capture_output=True, text=True)
        status = 'ok' if r1.returncode == 0 and r2.returncode == 0 else f'text={r1.returncode}/{r1.stderr.strip()} key={r2.returncode}/{r2.stderr.strip()}'
        print(f'  -> poked {agent_id} via kitty (window {kitty_window}) [{status}]', flush=True)
    elif tmux_pane:
        subprocess.run(
            ['tmux', 'send-keys', '-t', tmux_pane, prompt, 'Enter'],
            timeout=5, capture_output=True)
        print(f'  -> poked {agent_id} via tmux (pane {tmux_pane})', flush=True)
    else:
        print(f'  -> no delivery method for {agent_id} (notify file only)', flush=True)
except Exception as e:
    print(f'  -> failed to poke {agent_id}: {e}', flush=True)
" "$filepath" "$REGISTRY_DIR" 2>/dev/null || true
  done
}

cmd_listen() {
  local agent_id="${1:?Usage: agentbus listen <agent_id>}"
  local inbox_dir="$MAILBOX_DIR/$agent_id"
  local notify_file="$AGENTS_DIR/registry/$agent_id.notify"
  mkdir -p "$inbox_dir"

  echo "Listening for messages to $agent_id (Ctrl+C to stop)..."
  echo "Notifications written to: $notify_file"

  for f in "$inbox_dir"/msg-*.json; do
    [ -f "$f" ] || continue
    python3 -c "
import json, sys
with open(sys.argv[1]) as fh:
    d = json.load(fh)
if not d.get('read'):
    print(f'[{d[\"timestamp\"]}] {d[\"from\"]} ({d[\"type\"]}): {d[\"body\"]}')
" "$f"
  done

  inotifywait -m -e create -e moved_to --format '%f' "$inbox_dir" 2>/dev/null | while read -r filename; do
    local filepath="$inbox_dir/$filename"
    [ -f "$filepath" ] || continue
    sleep 0.1
    local summary
    summary=$(python3 -c "
import json, sys
with open(sys.argv[1]) as fh:
    d = json.load(fh)
print(f'[{d[\"timestamp\"]}] {d[\"from\"]} ({d[\"type\"]}): {d[\"body\"]}')
" "$filepath" 2>/dev/null || echo "new message: $filename")
    echo "$summary"
    echo "$summary" >> "$notify_file"
  done
}

cmd_poll() {
  local agent_id="${1:?Usage: agentbus poll <agent_id>}"
  local notify_file="$REGISTRY_DIR/$agent_id.notify"
  local cursor_file="$REGISTRY_DIR/$agent_id.cursor"

  if [ ! -f "$notify_file" ]; then
    return 0
  fi

  local total_lines
  total_lines=$(wc -l < "$notify_file")
  local last_seen=0
  if [ -f "$cursor_file" ]; then
    last_seen=$(cat "$cursor_file")
  fi

  if [ "$total_lines" -gt "$last_seen" ]; then
    local new_count=$((total_lines - last_seen))
    tail -n "$new_count" "$notify_file"
    echo "$total_lines" > "$cursor_file"
  fi
}
