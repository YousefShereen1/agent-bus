# task.sh — task management commands

cmd_task_create() {
  local subject="${1:?Usage: agentbus task create <subject> [--by <agent_id>] [--desc <description>]}"
  shift
  local created_by=""
  local description=""
  local blocked_by="[]"

  while [ $# -gt 0 ]; do
    case "$1" in
      --by) created_by="$2"; shift 2 ;;
      --desc) description="$2"; shift 2 ;;
      --blocked-by) blocked_by="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  local task_id
  task_id=$(next_task_id)

  python3 -c "
import json, sys
data = {
    'id': sys.argv[1],
    'subject': sys.argv[2],
    'description': sys.argv[3],
    'status': 'pending',
    'assignee': None,
    'created_by': sys.argv[4] or None,
    'created_at': sys.argv[5],
    'blockedBy': json.loads(sys.argv[6]),
    'blocks': [],
    'completed_at': None
}
print(json.dumps(data, indent=2))
" "$task_id" "$subject" "$description" "$created_by" "$(iso_timestamp)" "$blocked_by" \
    > "$TASKS_DIR/$task_id.json"

  log_event "task_created" "\"id\":\"$task_id\",\"subject\":\"$subject\",\"by\":\"$created_by\""
  echo "Task $task_id created: $subject"
}

cmd_task_claim() {
  local task_id="${1:?Usage: agentbus task claim <task_id> <agent_id>}"
  local agent_id="${2:?Usage: agentbus task claim <task_id> <agent_id>}"
  local lock_dir="$LOCKS_DIR/$task_id.lock"

  if mkdir "$lock_dir" 2>/dev/null; then
    echo "$agent_id" > "$lock_dir/owner"
    echo "$(timestamp)" > "$lock_dir/claimed_at"

    python3 -c "
import json, sys
path = sys.argv[1]
agent = sys.argv[2]
with open(path) as f:
    d = json.load(f)
d['status'] = 'in_progress'
d['assignee'] = agent
with open(path, 'w') as f:
    json.dump(d, f, indent=2)
" "$TASKS_DIR/$task_id.json" "$agent_id"

    log_event "task_claimed" "\"id\":\"$task_id\",\"by\":\"$agent_id\""
    echo "Task $task_id claimed by $agent_id"
  else
    local owner="unknown"
    [ -f "$lock_dir/owner" ] && owner=$(cat "$lock_dir/owner")
    echo "Task $task_id already claimed by $owner" >&2
    return 1
  fi
}

cmd_task_done() {
  local task_id="${1:?Usage: agentbus task done <task_id> [--note <note>]}"
  shift
  local note=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --note) note="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  python3 -c "
import json, sys, glob, os
task_path = sys.argv[1]
task_id = sys.argv[2]
note = sys.argv[3]
ts = sys.argv[4]
tasks_dir = sys.argv[5]

with open(task_path) as f:
    d = json.load(f)
d['status'] = 'completed'
d['completed_at'] = ts
if note:
    d['completion_note'] = note
with open(task_path, 'w') as f:
    json.dump(d, f, indent=2)

# Unblock downstream tasks
for p in glob.glob(os.path.join(tasks_dir, '*.json')):
    with open(p) as f:
        t = json.load(f)
    if task_id in t.get('blockedBy', []):
        t['blockedBy'].remove(task_id)
        with open(p, 'w') as f:
            json.dump(t, f, indent=2)
        print('Unblocked: ' + t['id'])
" "$TASKS_DIR/$task_id.json" "$task_id" "$note" "$(iso_timestamp)" "$TASKS_DIR"

  rm -rf "$LOCKS_DIR/$task_id.lock"
  log_event "task_completed" "\"id\":\"$task_id\""
  echo "Task $task_id completed"
}

cmd_task_list() {
  echo "=== Tasks ==="
  local found=0
  for f in "$TASKS_DIR"/*.json; do
    [ -f "$f" ] || continue
    found=1
    python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
icons = {'pending': 'o', 'in_progress': '>', 'completed': 'x'}
icon = icons.get(d['status'], '?')
assignee = d.get('assignee') or 'unassigned'
blocked = ''
if d.get('blockedBy'):
    blocked = ' [blocked by: ' + ','.join(d['blockedBy']) + ']'
print(f'  {icon} {d[\"id\"]} [{d[\"status\"]}] {d[\"subject\"]} ({assignee}){blocked}')
" "$f"
  done
  if [ "$found" -eq 0 ]; then
    echo "  (no tasks)"
  fi
}
