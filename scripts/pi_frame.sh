#!/usr/bin/env bash
#
# pi_frame.sh — keep ONE global sidebar by running your tmux in a frame.
#
# Creates (or removes) a wrapper session: a full-height sidebar pane on the
# left, and on the right a nested tmux client attached to the session you
# came from. Every window you use lives in that inner client, so the
# sidebar stays put across tabs.
#
# Usage: pi_frame.sh [toggle|start|stop] [client]
#   client: #{client_name} from the key binding. start switches it into the
#           frame; stop switches the client showing the frame back out.
#
# The inner tmux owns the session, so the frame takes the OTHER common
# prefix (auto): one press of yours reaches the inner tmux, and the frame's
# own prefix still gets you to the outer commands (e.g. prefix + F to leave).
# The frame draws no status line: the inner client keeps its own.
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

FRAME="orbler-frame"

ACTION="${1:-toggle}"
CLIENT="${2:-}"

# The sidebar is the Go app; bin/install builds or downloads it.
SIDEBAR="$CURRENT_DIR/../sidebar/bin/orbler-sidebar"

# Ours only when the wrapped session is recorded: a session that merely
# reuses the name is left alone.
frame_exists() {
  tmux has-session -t "$FRAME" 2>/dev/null || return 1
  [ -n "$(tmux show-options -t "$FRAME" -v @pi_frame_inner 2>/dev/null)" ]
}

# The client currently showing the frame, if any.
frame_client() {
  tmux list-clients -t "$FRAME" -F '#{client_name}' 2>/dev/null | head -n1
}

start_frame() {
  tmux has-session -t "$FRAME" 2>/dev/null && return 0
  if [ ! -x "$SIDEBAR" ]; then
    tmux display-message "orbler: sidebar not built - run bin/install" 2>/dev/null || true
    return 0
  fi

  local width inner size w h pane sock my_prefix frame_prefix
  width=$(tmux_get @pi_sidebar_width "$ORBLER_DEFAULT_SIDEBAR_WIDTH")
  case "$width" in
    ''|*[!0-9]*|0) width="$ORBLER_DEFAULT_SIDEBAR_WIDTH" ;;
  esac

  # The inner client shows the session the triggering client is on.
  inner=$(tmux display-message ${CLIENT:+-c "$CLIENT"} -p '#{session_name}' 2>/dev/null || true)
  [ -n "$inner" ] || return 0

  # Same server, so the attach must be forced: tmux refuses to nest a client
  # inside its own server unless $TMUX is unset. The socket is passed
  # explicitly so custom -L/-S servers keep working. Safe here because the
  # frame session is not part of the session the inner client shows.
  sock="${TMUX%%,*}"
  if [ -z "$sock" ] || [ ! -S "$sock" ]; then
    sock=$(tmux display-message -p '#{socket_path}' 2>/dev/null || true)
  fi

  size=$(tmux display-message ${CLIENT:+-c "$CLIENT"} -p '#{client_width} #{client_height}' 2>/dev/null || true)
  w=${size%% *}
  h=${size##* }
  case "$w" in ''|*[!0-9]*) w=80 ;; esac
  case "$h" in ''|*[!0-9]*) h=24 ;; esac

  # Right pane = nested client on the wrapped session. It attaches before
  # the outer client leaves, so the session is never unattached.
  tmux new-session -d -s "$FRAME" -x "$w" -y "$h" \
    "unset TMUX; exec tmux -S $(printf '%q' "$sock") attach -t $(printf '%q' "$inner")"
  tmux set-option -t "$FRAME" @pi_frame_inner "$inner"
  # A prefix of its own, so the user's prefix passes straight through to the
  # inner tmux: auto picks the other of the two common ones.
  my_prefix=$(tmux show-options -gv prefix 2>/dev/null || true)
  frame_prefix=$(tmux_get @pi_frame_prefix "$ORBLER_DEFAULT_FRAME_PREFIX")
  case "$frame_prefix" in
    ''|auto)
      case "$my_prefix" in
        C-a) frame_prefix=C-b ;;
        C-b) frame_prefix=C-a ;;
        *)   frame_prefix=C-b ;;
      esac ;;
  esac
  tmux set-option -t "$FRAME" prefix "$frame_prefix" 2>/dev/null || true
  # One status line is enough: the inner client draws its own.
  tmux set-option -t "$FRAME" status off

  pane=$(tmux split-window -hbf -l "$width" -t "$FRAME:" -P -F '#{pane_id}' "$SIDEBAR")
  tmux set-option -p -t "$pane" @pi_sidebar 1

  if [ -n "$CLIENT" ]; then
    tmux switch-client -c "$CLIENT" -t "$FRAME" 2>/dev/null || true
  fi
}

stop_frame() {
  frame_exists || return 0
  local inner client
  inner=$(tmux show-options -t "$FRAME" -v @pi_frame_inner 2>/dev/null || true)
  client=$(frame_client || true)
  # Move the frame's client back before the frame (and the inner client
  # living in it) goes away.
  if [ -n "$inner" ] && [ -n "$client" ]; then
    tmux switch-client -c "$client" -t "$inner" 2>/dev/null || true
  fi
  tmux kill-session -t "$FRAME" 2>/dev/null || true
}

case "$ACTION" in
  start) start_frame ;;
  stop) stop_frame ;;
  *)
    if frame_exists; then
      stop_frame
    else
      start_frame
    fi
    ;;
esac
