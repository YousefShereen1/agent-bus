# setup.sh — init, doctor, and file coordination

cmd_init() {
  local target_dir="${1:-.agents}"
  mkdir -p "$target_dir"/{registry,tasks,mailbox,locks,filelocks,log}

  cat > "$target_dir/.gitignore" << 'GITEOF'
# Transient state (not tracked)
registry/*.json
registry/*.notify
registry/*.cursor
mailbox/
locks/
filelocks/
log/
daemon.pid

# Keep directory structure
!*/.gitkeep

# Track tasks (shared board)
!tasks/*.json
GITEOF

  for d in registry tasks mailbox locks filelocks log; do
    touch "$target_dir/$d/.gitkeep"
  done

  echo "Initialized agentbus at $target_dir/"
  echo "Next steps:"
  echo "  1. Copy 'bus' script into $target_dir/"
  echo "  2. Run: $target_dir/bus daemon-start"
  echo "  3. Run: $target_dir/bus join <your-id> --role <role> --runtime <runtime>"
}

cmd_doctor() {
  echo "=== agentbus doctor ==="
  local issues=0

  if command -v python3 >/dev/null 2>&1; then
    echo "  [ok] python3 found"
  else
    echo "  [FAIL] python3 not found"
    issues=$((issues + 1))
  fi

  if command -v inotifywait >/dev/null 2>&1; then
    echo "  [ok] inotifywait found"
  else
    echo "  [WARN] inotifywait not found (needed for daemon)"
    issues=$((issues + 1))
  fi

  if [ -f "$PID_FILE" ]; then
    local pid
    pid=$(cat "$PID_FILE")
    if kill -0 "$pid" 2>/dev/null; then
      echo "  [ok] daemon running (PID $pid)"
    else
      echo "  [FAIL] daemon PID file exists but process $pid is dead"
      issues=$((issues + 1))
    fi
  else
    echo "  [WARN] daemon not running"
    issues=$((issues + 1))
  fi

  local stale_count=0
  local now
  now=$(timestamp)
  for f in "$REGISTRY_DIR"/*.json; do
    [ -f "$f" ] || continue
    local is_stale
    is_stale=$(python3 -c "
import json, sys
with open(sys.argv[1]) as f: d = json.load(f)
has_left = 'left' in d
hb = d.get('heartbeat', 0)
print('yes' if has_left or (int(sys.argv[2]) - hb > 604800) else 'no')
" "$f" "$now")
    if [ "$is_stale" = "yes" ]; then
      stale_count=$((stale_count + 1))
    fi
  done
  if [ "$stale_count" -gt 0 ]; then
    echo "  [WARN] $stale_count stale agent(s) -- run: agentbus gc agents --dry-run"
    issues=$((issues + 1))
  else
    echo "  [ok] no stale agents"
  fi

  local stale_locks=0
  for lock_dir in "$LOCKS_DIR"/*.lock; do
    [ -d "$lock_dir" ] || continue
    stale_locks=$((stale_locks + 1))
  done
  if [ "$stale_locks" -gt 0 ]; then
    echo "  [WARN] $stale_locks lock(s) found -- run: agentbus gc locks --dry-run"
    issues=$((issues + 1))
  else
    echo "  [ok] no stale locks"
  fi

  local big_notify=0
  for nf in "$REGISTRY_DIR"/*.notify; do
    [ -f "$nf" ] || continue
    local lines
    lines=$(wc -l < "$nf")
    if [ "$lines" -gt 5000 ]; then
      big_notify=$((big_notify + 1))
    fi
  done
  if [ "$big_notify" -gt 0 ]; then
    echo "  [WARN] $big_notify oversized notify file(s) -- run: agentbus gc notify --dry-run"
    issues=$((issues + 1))
  else
    echo "  [ok] notify files within limits"
  fi

  if [ -f "$LOG_FILE" ]; then
    local log_lines
    log_lines=$(wc -l < "$LOG_FILE")
    if [ "$log_lines" -gt 50000 ]; then
      echo "  [WARN] event log has $log_lines lines -- run: agentbus gc log --dry-run"
      issues=$((issues + 1))
    else
      echo "  [ok] event log ($log_lines lines)"
    fi
  fi

  echo ""
  if [ "$issues" -eq 0 ]; then
    echo "  All checks passed."
  else
    echo "  $issues issue(s) found."
  fi
}

cmd_watch_file() {
  local agent_id="${1:?Usage: agentbus watch <agent_id> <filepath>}"
  local filepath="${2:?Usage: agentbus watch <agent_id> <filepath>}"
  mkdir -p "$AGENTS_DIR/filelocks"
  local lockname
  lockname=$(echo "$filepath" | sed 's/[\/.]/_/g')

  python3 -c "
import json, sys
data = {'file': sys.argv[1], 'agent': sys.argv[2], 'since': sys.argv[3]}
print(json.dumps(data, indent=2))
" "$filepath" "$agent_id" "$(iso_timestamp)" > "$AGENTS_DIR/filelocks/$lockname.json"
  echo "File '$filepath' watched by $agent_id"
}

cmd_unwatch_file() {
  local filepath="${1:?Usage: agentbus unwatch <filepath>}"
  local lockname
  lockname=$(echo "$filepath" | sed 's/[\/.]/_/g')
  rm -f "$AGENTS_DIR/filelocks/$lockname.json"
  echo "File '$filepath' unwatched"
}
