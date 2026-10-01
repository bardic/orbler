#!/usr/bin/env bash
#
# pi_grid_popup.sh — open a tmux popup showing a live grid of all agent panes
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/lib.sh"

gather_panes() {
  local pane_id agents
  while read -r pane_id; do
    [ -z "$pane_id" ] && continue
    agents=$("$CURRENT_DIR/detect_agents.sh" "$pane_id" 2>/dev/null || true)
    [ -z "$agents" ] && continue
    echo "$pane_id"
  done < <(tmux list-panes -a -F '#{pane_id}')
}

panes=$(gather_panes)
if [ -z "$panes" ]; then
  tmux display-message "No agents found"
  exit 0
fi

tmpdir=$(mktemp -d -t orbler-grid-XXXXXX)
pane_list_file="$tmpdir/panes"
echo "$panes" > "$pane_list_file"

# A tiny generated runner, not a templated one — avoids the sed -i /
# placeholder-replace pitfall that broke this same pattern once already
# (GNU vs BSD sed disagree on -i syntax).
runner="$tmpdir/run"
{
  printf '#!/bin/bash\n'
  printf '"%s" "%s"\n' "$CURRENT_DIR/pi_grid_render.sh" "$pane_list_file"
  printf 'rm -rf %q\n' "$tmpdir"
} > "$runner"
chmod +x "$runner"

tmux display-popup -E -w 95% -h 90% -T "Orbler Live Grid (q to close)" "$runner"
