# gc.sh — garbage collection commands

gc_agents() {
  local dry_run="$1" days="$2"
  echo "=== GC: Agents ==="
  python3 -c "
import json, sys, glob, os, shutil, time

dry = sys.argv[1] == 'true'
days = int(sys.argv[2])
reg_dir = sys.argv[3]
mail_dir = sys.argv[4]
threshold = int(time.time()) - days * 86400
now = int(time.time())

removed = 0
for path in sorted(glob.glob(os.path.join(reg_dir, '*.json'))):
    with open(path) as f:
        d = json.load(f)
    agent_id = d['id']
    hb = d.get('heartbeat', 0)
    has_left = 'left' in d
    is_inactive = d.get('status') == 'inactive'
    is_stale = hb < threshold

    if has_left or is_inactive or is_stale:
        age_days = (now - hb) // 86400
        reason = 'left' if has_left else ('inactive' if is_inactive else f'stale ({age_days}d)')
        action = 'would remove' if dry else 'removing'
        print(f'  {action}: {agent_id} ({reason})')
        removed += 1
        if not dry:
            os.remove(path)
            for ext in ['.notify', '.cursor']:
                p = os.path.join(reg_dir, agent_id + ext)
                if os.path.exists(p): os.remove(p)
            mbox = os.path.join(mail_dir, agent_id)
            if os.path.isdir(mbox): shutil.rmtree(mbox)

if removed == 0:
    print('  (no stale agents)')
else:
    word = 'would be ' if dry else ''
    print(f'  {removed} agent(s) {word}cleaned up')
" "$dry_run" "$days" "$REGISTRY_DIR" "$MAILBOX_DIR"
}

gc_messages() {
  local dry_run="$1" days="$2"
  echo "=== GC: Messages ==="
  python3 -c "
import json, sys, glob, os, time

dry = sys.argv[1] == 'true'
days = int(sys.argv[2])
mail_dir = sys.argv[3]
cutoff = time.time() - days * 86400
removed = 0

for agent_dir in sorted(glob.glob(os.path.join(mail_dir, '*'))):
    if not os.path.isdir(agent_dir): continue
    agent = os.path.basename(agent_dir)
    agent_removed = 0
    for msg_path in sorted(glob.glob(os.path.join(agent_dir, 'msg-*.json'))):
        try:
            fname = os.path.basename(msg_path)
            parts = fname.replace('msg-', '').replace('.json', '').split('-')
            msg_ts = int(parts[0])
        except (ValueError, IndexError):
            msg_ts = int(os.path.getmtime(msg_path))
        if msg_ts < cutoff:
            try:
                with open(msg_path) as f:
                    d = json.load(f)
                is_read = d.get('read', False)
            except Exception:
                is_read = True
            if is_read:
                agent_removed += 1
                if not dry: os.remove(msg_path)
    if agent_removed > 0:
        action = 'would remove' if dry else 'removed'
        print(f'  {action}: {agent_removed} read messages from {agent}')
        removed += agent_removed

if removed == 0:
    print('  (no old read messages)')
else:
    word = 'would be ' if dry else ''
    print(f'  {removed} message(s) {word}cleaned up')
" "$dry_run" "$days" "$MAILBOX_DIR"
}

gc_tasks() {
  local dry_run="$1" days="$2"
  echo "=== GC: Tasks ==="
  local archive_dir="$TASKS_DIR/archive"
  python3 -c "
import json, sys, glob, os, shutil, time
from datetime import datetime

dry = sys.argv[1] == 'true'
days = int(sys.argv[2])
tasks_dir = sys.argv[3]
archive_dir = sys.argv[4]
cutoff = time.time() - days * 86400
archived = 0

for path in sorted(glob.glob(os.path.join(tasks_dir, '*.json'))):
    with open(path) as f:
        d = json.load(f)
    if d.get('status') != 'completed': continue
    completed_at = d.get('completed_at', '')
    try:
        dt = datetime.fromisoformat(completed_at.replace('Z', '+00:00'))
        ts = dt.timestamp()
    except Exception:
        ts = os.path.getmtime(path)
    if ts < cutoff:
        action = 'would archive' if dry else 'archiving'
        print(f'  {action}: {d[\"id\"]} -- {d[\"subject\"]}')
        archived += 1
        if not dry:
            os.makedirs(archive_dir, exist_ok=True)
            shutil.move(path, os.path.join(archive_dir, os.path.basename(path)))

if archived == 0:
    print('  (no old completed tasks)')
else:
    word = 'would be ' if dry else ''
    print(f'  {archived} task(s) {word}archived')
" "$dry_run" "$days" "$TASKS_DIR" "$archive_dir"
}

gc_locks() {
  local dry_run="$1" days="$2"
  echo "=== GC: Locks ==="
  local now
  now=$(timestamp)
  local removed=0

  for lock_dir in "$LOCKS_DIR"/*.lock; do
    [ -d "$lock_dir" ] || continue
    local owner="unknown"
    [ -f "$lock_dir/owner" ] && owner=$(cat "$lock_dir/owner")
    local claimed_at=0
    [ -f "$lock_dir/claimed_at" ] && claimed_at=$(cat "$lock_dir/claimed_at")
    local age_days=$(( (now - claimed_at) / 86400 ))

    local owner_active=false
    if [ -f "$REGISTRY_DIR/$owner.json" ]; then
      local hb
      hb=$(python3 -c "
import json, sys
with open(sys.argv[1]) as f: d = json.load(f)
print(d.get('heartbeat', 0))
" "$REGISTRY_DIR/$owner.json")
      if [ $((now - hb)) -lt 300 ]; then
        owner_active=true
      fi
    fi

    if [ "$owner_active" = "false" ] || [ "$age_days" -ge "$days" ]; then
      local task_id
      task_id=$(basename "$lock_dir" .lock)
      if [ "$dry_run" = "true" ]; then
        echo "  would remove: lock on task $task_id (owner: $owner, age: ${age_days}d)"
      else
        rm -rf "$lock_dir"
        echo "  removed: lock on task $task_id (owner: $owner, age: ${age_days}d)"
      fi
      removed=$((removed + 1))
    fi
  done

  if [ "$removed" -eq 0 ]; then
    echo "  (no stale locks)"
  fi
}

gc_notify() {
  local dry_run="$1"
  echo "=== GC: Notify Files ==="
  local max_lines=1000
  local truncated=0

  for nf in "$REGISTRY_DIR"/*.notify; do
    [ -f "$nf" ] || continue
    local lines
    lines=$(wc -l < "$nf")
    local size
    size=$(du -h "$nf" | cut -f1)
    local agent
    agent=$(basename "$nf" .notify)

    if [ "$lines" -gt "$max_lines" ]; then
      if [ "$dry_run" = "true" ]; then
        echo "  would truncate: $agent ($lines lines, $size) -> keep last $max_lines"
      else
        local tmp="${nf}.tmp"
        tail -n "$max_lines" "$nf" > "$tmp"
        mv "$tmp" "$nf"
        echo "$max_lines" > "$REGISTRY_DIR/$agent.cursor"
        echo "  truncated: $agent ($lines -> $max_lines lines)"
      fi
      truncated=$((truncated + 1))
    fi
  done

  if [ "$truncated" -eq 0 ]; then
    echo "  (all notify files within limits)"
  fi
}

gc_log() {
  local dry_run="$1"
  echo "=== GC: Event Log ==="
  local max_lines=50000

  if [ ! -f "$LOG_FILE" ]; then
    echo "  (no log file)"
    return
  fi

  local lines
  lines=$(wc -l < "$LOG_FILE")

  if [ "$lines" -gt "$max_lines" ]; then
    if [ "$dry_run" = "true" ]; then
      echo "  would rotate: events.jsonl ($lines lines)"
    else
      local archive="$AGENTS_DIR/log/events-$(date +%Y%m%d-%H%M%S).jsonl"
      mv "$LOG_FILE" "$archive"
      touch "$LOG_FILE"
      echo "  rotated: events.jsonl ($lines lines) -> $(basename "$archive")"
    fi
  else
    echo "  ok ($lines lines)"
  fi
}

cmd_gc() {
  local subcmd="all"
  local dry_run=false
  local days=7
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) dry_run=true; shift ;;
      --days) days="$2"; shift 2 ;;
      agents|messages|tasks|locks|notify|log|all) subcmd="$1"; shift ;;
      *) shift ;;
    esac
  done

  case "$subcmd" in
    agents)   gc_agents "$dry_run" "$days" ;;
    messages) gc_messages "$dry_run" "$days" ;;
    tasks)    gc_tasks "$dry_run" "$days" ;;
    locks)    gc_locks "$dry_run" "$days" ;;
    notify)   gc_notify "$dry_run" ;;
    log)      gc_log "$dry_run" ;;
    all)
      gc_agents "$dry_run" "$days"
      gc_messages "$dry_run" "$days"
      gc_tasks "$dry_run" "$days"
      gc_locks "$dry_run" "$days"
      gc_notify "$dry_run"
      gc_log "$dry_run"
      ;;
    *) echo "Usage: agentbus gc [agents|messages|tasks|locks|notify|log|all] [--dry-run] [--days <N>]" >&2; return 1 ;;
  esac
}
