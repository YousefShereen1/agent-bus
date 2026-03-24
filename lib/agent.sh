# agent.sh — agent lifecycle commands

cmd_join() {
  local agent_id="${1:?Usage: agentbus join <id> [--role <role>] [--runtime <runtime>] [--pane <tmux>] [--kitty-socket <path> --kitty-window <id>]}"
  shift
  local role="worker"
  local runtime="unknown"
  local capabilities="[]"
  local pane=""
  local kitty_socket=""
  local kitty_window=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --role) role="$2"; shift 2 ;;
      --runtime) runtime="$2"; shift 2 ;;
      --capabilities) capabilities="$2"; shift 2 ;;
      --pane) pane="$2"; shift 2 ;;
      --kitty-socket) kitty_socket="$2"; shift 2 ;;
      --kitty-window) kitty_window="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  # Auto-detect Kitty socket if inside Kitty and not explicitly set
  if [ -z "$kitty_socket" ] && [ -n "$KITTY_PID" ]; then
    local auto_sock="/tmp/kitty-$KITTY_PID"
    if [ -S "$auto_sock" ]; then
      kitty_socket="$auto_sock"
    fi
  fi
  # Auto-detect Kitty window ID
  if [ -z "$kitty_window" ] && [ -n "$KITTY_WINDOW_ID" ]; then
    kitty_window="$KITTY_WINDOW_ID"
  fi

  mkdir -p "$MAILBOX_DIR/$agent_id"
  touch "$REGISTRY_DIR/$agent_id.notify"

  python3 -c "
import json, sys
data = {
    'id': sys.argv[1],
    'runtime': sys.argv[2],
    'role': sys.argv[3],
    'capabilities': json.loads(sys.argv[4]),
    'heartbeat': int(sys.argv[5]),
    'joined': sys.argv[6],
    'pid': int(sys.argv[7]),
    'status': 'active',
    'tmux_pane': sys.argv[8] or None,
    'kitty_socket': sys.argv[9] or None,
    'kitty_window': sys.argv[10] or None
}
print(json.dumps(data, indent=2))
" "$agent_id" "$runtime" "$role" "$capabilities" "$(timestamp)" "$(iso_timestamp)" "$$" \
    "$pane" "$kitty_socket" "$kitty_window" \
    > "$REGISTRY_DIR/$agent_id.json"

  log_event "agent_joined" "\"id\":\"$agent_id\",\"role\":\"$role\",\"runtime\":\"$runtime\""
  echo "Agent '$agent_id' joined as $role ($runtime)"
  [ -n "$pane" ] && echo "  tmux pane: $pane"
  [ -n "$kitty_socket" ] && echo "  kitty socket: $kitty_socket"
  [ -n "$kitty_window" ] && echo "  kitty window: $kitty_window"
}

cmd_leave() {
  local agent_id="${1:?Usage: agentbus leave <id>}"
  if [ ! -f "$REGISTRY_DIR/$agent_id.json" ]; then
    echo "Agent '$agent_id' not found" >&2; return 1
  fi
  python3 -c "
import json, sys
path = sys.argv[1]
ts = sys.argv[2]
with open(path) as f:
    d = json.load(f)
d['status'] = 'inactive'
d['left'] = ts
with open(path, 'w') as f:
    json.dump(d, f, indent=2)
" "$REGISTRY_DIR/$agent_id.json" "$(iso_timestamp)"
  log_event "agent_left" "\"id\":\"$agent_id\""
  echo "Agent '$agent_id' left"
}

cmd_heartbeat() {
  local agent_id="${1:?Usage: agentbus heartbeat <id>}"
  if [ ! -f "$REGISTRY_DIR/$agent_id.json" ]; then
    echo "Agent '$agent_id' not registered" >&2; return 1
  fi
  python3 -c "
import json, sys
path = sys.argv[1]
ts = int(sys.argv[2])
with open(path) as f:
    d = json.load(f)
if 'left' in d:
    print(f'Agent has left. Re-join instead of heartbeat.', file=sys.stderr)
    sys.exit(1)
d['heartbeat'] = ts
d['status'] = 'active'
with open(path, 'w') as f:
    json.dump(d, f, indent=2)
" "$REGISTRY_DIR/$agent_id.json" "$(timestamp)"
}

cmd_alive() {
  local agent_id="${1:?Usage: agentbus alive <agent_id> [--interval <secs>]}"
  shift
  local interval=30

  while [ $# -gt 0 ]; do
    case "$1" in
      --interval) interval="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  if [ ! -f "$REGISTRY_DIR/$agent_id.json" ]; then
    echo "Agent '$agent_id' not registered. Run 'agentbus join' first." >&2; return 1
  fi

  echo "Heartbeat loop for $agent_id (every ${interval}s). Ctrl+C to stop."
  while true; do
    # Stop if agent has left
    local should_stop
    should_stop=$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
print('yes' if 'left' in d else 'no')
" "$REGISTRY_DIR/$agent_id.json" 2>/dev/null || echo "yes")

    if [ "$should_stop" = "yes" ]; then
      echo "Agent '$agent_id' has left. Stopping heartbeat."
      break
    fi

    python3 -c "
import json, sys
path = sys.argv[1]
ts = int(sys.argv[2])
with open(path) as f:
    d = json.load(f)
d['heartbeat'] = ts
d['status'] = 'active'
with open(path, 'w') as f:
    json.dump(d, f, indent=2)
" "$REGISTRY_DIR/$agent_id.json" "$(timestamp)"
    sleep "$interval"
  done
}

cmd_who() {
  local now
  now=$(timestamp)
  local stale_threshold=90
  local dead_threshold=300

  python3 -c "
import json, sys, glob, os
now = int(sys.argv[1])
stale = int(sys.argv[2])
dead = int(sys.argv[3])
reg_dir = sys.argv[4]

agents = []
for path in sorted(glob.glob(os.path.join(reg_dir, '*.json'))):
    with open(path) as f:
        d = json.load(f)
    agents.append(d)

if not agents:
    print('No agents registered.')
    sys.exit(0)

for a in agents:
    hb = a.get('heartbeat', 0)
    age = now - hb
    stored = a.get('status', 'unknown')
    if stored == 'inactive':
        status = 'offline'
        icon = ' '
    elif age > dead:
        status = 'offline'
        icon = ' '
    elif age > stale:
        status = 'stale'
        icon = '~'
    else:
        status = 'online'
        icon = '*'

    if age < 60:
        ago = f'{age}s ago'
    elif age < 3600:
        ago = f'{age // 60}m ago'
    else:
        ago = f'{age // 3600}h ago'

    print(f'  {icon} {a[\"id\"]:20s} {status:8s} [{a.get(\"runtime\",\"?\")}] {a.get(\"role\",\"?\")}  (heartbeat {ago})')
" "$now" "$stale_threshold" "$dead_threshold" "$REGISTRY_DIR"
}

cmd_status() {
  echo "=== Agent Registry ==="
  local now
  now=$(timestamp)
  local found=0
  for f in "$REGISTRY_DIR"/*.json; do
    [ -f "$f" ] || continue
    found=1
    python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
now = int(sys.argv[2])
stale = (now - d.get('heartbeat', 0)) > 120
status = 'stale' if stale and d['status'] == 'active' else d['status']
icons = {'active': '*', 'stale': '~', 'inactive': '-'}
icon = icons.get(status, '?')
print(f'  {icon} {d[\"id\"]} [{d[\"runtime\"]}] role={d[\"role\"]} status={status}')
" "$f" "$now"
  done
  if [ "$found" -eq 0 ]; then
    echo "  (no agents)"
  fi
  echo ""
  cmd_task_list
}
