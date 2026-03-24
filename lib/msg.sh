# msg.sh — messaging commands

cmd_msg() {
  local target="${1:?Usage: agentbus msg <target_agent_id> <message> [--from <agent_id>] [--type <type>]}"
  local body="${2:?Usage: agentbus msg <target_agent_id> <message>}"
  shift 2
  local from_agent="system"
  local msg_type="info"

  while [ $# -gt 0 ]; do
    case "$1" in
      --from) from_agent="$2"; shift 2 ;;
      --type) msg_type="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  # Warn if daemon is not running
  if [ ! -f "$PID_FILE" ] || ! kill -0 "$(cat "$PID_FILE" 2>/dev/null)" 2>/dev/null; then
    echo "WARNING: notify-daemon is not running. Message saved but will NOT be delivered in real-time." >&2
    echo "  Run: agentbus daemon-start" >&2
  fi

  mkdir -p "$MAILBOX_DIR/$target"
  local msg_file="$MAILBOX_DIR/$target/msg-$(timestamp)-$RANDOM.json"

  python3 -c "
import json, sys
data = {
    'from': sys.argv[1],
    'to': sys.argv[2],
    'timestamp': sys.argv[3],
    'type': sys.argv[4],
    'body': sys.argv[5],
    'read': False
}
print(json.dumps(data, indent=2))
" "$from_agent" "$target" "$(iso_timestamp)" "$msg_type" "$body" > "$msg_file"

  log_event "message_sent" "\"from\":\"$from_agent\",\"to\":\"$target\",\"type\":\"$msg_type\""
  echo "Message sent to $target"
}

cmd_inbox() {
  local agent_id="${1:?Usage: agentbus inbox <agent_id> [--unread]}"
  local unread_only="${2:-}"
  local inbox_dir="$MAILBOX_DIR/$agent_id"

  if [ ! -d "$inbox_dir" ]; then
    echo "No mailbox for '$agent_id'"; return
  fi

  echo "=== Inbox: $agent_id ==="
  local count=0
  for f in "$inbox_dir"/msg-*.json; do
    [ -f "$f" ] || continue
    python3 -c "
import json, sys
with open(sys.argv[1]) as fh:
    d = json.load(fh)
unread_filter = sys.argv[2] == '--unread'
if unread_filter and d.get('read'):
    sys.exit(0)
marker = '* ' if not d.get('read') else '  '
print(f'{marker}[{d[\"timestamp\"]}] {d[\"from\"]} ({d[\"type\"]}): {d[\"body\"]}')
" "$f" "$unread_only"
    count=$((count + 1))
  done
  if [ "$count" -eq 0 ]; then
    echo "  (empty)"
  fi
}

cmd_read_msgs() {
  local agent_id="${1:?Usage: agentbus read <agent_id>}"
  local inbox_dir="$MAILBOX_DIR/$agent_id"
  [ -d "$inbox_dir" ] || return 0

  for f in "$inbox_dir"/msg-*.json; do
    [ -f "$f" ] || continue
    python3 -c "
import json, sys
path = sys.argv[1]
with open(path) as fh:
    d = json.load(fh)
if not d.get('read'):
    d['read'] = True
    with open(path, 'w') as fh:
        json.dump(d, fh, indent=2)
" "$f"
  done
  echo "All messages marked as read for $agent_id"
}
