# core.sh — shared helpers

timestamp() { date +%s; }
iso_timestamp() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

check_deps() {
  local cmd="$1"
  case "$cmd" in
    notify-daemon|listen|daemon-start)
      if ! command -v inotifywait >/dev/null 2>&1; then
        echo "Missing: inotifywait (required for real-time notifications)" >&2
        echo "  Install: sudo pacman -S inotify-tools  # or: sudo apt install inotify-tools" >&2
        exit 1
      fi
      ;;
  esac
  case "$cmd" in
    help|--help|-h|version|--version|-V|init) ;;
    *)
      if ! command -v python3 >/dev/null 2>&1; then
        echo "Missing: python3 (required for JSON operations)" >&2
        exit 1
      fi
      ;;
  esac
}

log_event() {
  local event_type="$1"; shift
  printf '{"time":"%s","event":"%s","data":{%s}}\n' "$(iso_timestamp)" "$event_type" "$*" >> "$LOG_FILE"
}

next_task_id() {
  local max=0
  for f in "$TASKS_DIR"/*.json; do
    [ -f "$f" ] || continue
    local num
    num=$(basename "$f" .json)
    num=$(echo "$num" | sed 's/^0*//')
    num=${num:-0}
    if [ "$num" -gt "$max" ] 2>/dev/null; then
      max="$num"
    fi
  done
  printf "%03d" $((max + 1))
}
