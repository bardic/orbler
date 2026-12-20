package main

import (
	"os"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
)

// fieldSep separates the fields of one pane. A unit separator, not a tab:
// tabs are IFS whitespace in shell consumers, and empty @pi_* options would
// collapse there. Go's strings.Split keeps empty fields either way.
const fieldSep = "\x1f"

// recordSep separates the entries of one field (the running subagents in
// @pi_subagents).
const recordSep = "\x1e"

// Agent states, as scripts/lib.sh writes them to @pi_state.
const (
	stateNone       = "none"
	stateThinking   = "thinking"
	stateWorking    = "working"
	stateBackground = "background"
	stateIdle       = "idle"
	stateError      = "error"
)

// pane is one row of the list-panes snapshot: every pane, agent or not (the
// sidebar's own pane is in there too, which is how focus is detected).
type pane struct {
	ID           string
	State        string
	Symbol       string
	Agent        string
	Detail       string
	Target       string
	Cwd          string
	WindowID     string
	Subagents    string
	Tokens       string
	Active       bool // the active pane of its window
	WindowActive bool // its window is the session's current one
}

// agent is one pane running a coding agent, from orbler's pane options.
type agent struct {
	PaneID       string
	State        string
	Symbol       string
	Name         string
	Detail       string
	Target       string
	Cwd          string
	WindowID     string
	Subagents    []string // one label per running subagent
	Tokens       string   // context token count, as the agent reports it
	Active       bool
	WindowActive bool
}

// urgency orders the list, matching urgency_score in scripts/lib.sh:
// higher = needs you more.
var urgency = map[string]int{
	stateError:      5,
	stateIdle:       4,
	stateBackground: 3,
	stateWorking:    2,
	stateThinking:   1,
}

// paneFormat mirrors the bash sidebar: one list-panes call for everything.
// The leading @pi_state is the global "none" fallback for panes that run no
// agent, so an empty or "none" state means "not an agent pane".
const paneFormat = "#{pane_id}" + fieldSep +
	"#{@pi_state}" + fieldSep +
	"#{@pi_state_symbol}" + fieldSep +
	"#{@pi_agent}" + fieldSep +
	"#{@pi_detail}" + fieldSep +
	"#{session_name}:#{window_index}.#{pane_index}" + fieldSep +
	"#{pane_current_path}" + fieldSep +
	"#{window_id}" + fieldSep +
	"#{pane_active}" + fieldSep +
	"#{window_active}" + fieldSep +
	"#{@pi_subagents}" + fieldSep +
	"#{@pi_tokens}"

// listPanes reads every pane's orbler options and focus flags in ONE tmux
// call.
func listPanes() ([]pane, error) {
	out, err := exec.Command("tmux", "list-panes", "-a", "-F", paneFormat).Output()
	if err != nil {
		return nil, err
	}
	return parsePanes(string(out)), nil
}

// parsePanes turns list-panes output into panes. Pure, so the field
// handling is unit-testable without tmux.
func parsePanes(out string) []pane {
	var panes []pane
	for _, line := range strings.Split(out, "\n") {
		if line == "" {
			continue
		}
		f := strings.Split(line, fieldSep)
		// Short lines (an older tmux without a format variable) read as "".
		at := func(i int) string {
			if i < len(f) {
				return f[i]
			}
			return ""
		}
		panes = append(panes, pane{
			ID:           at(0),
			State:        at(1),
			Symbol:       at(2),
			Agent:        at(3),
			Detail:       at(4),
			Target:       at(5),
			Cwd:          at(6),
			WindowID:     at(7),
			Active:       at(8) == "1",
			WindowActive: at(9) == "1",
			Subagents:    at(10),
			Tokens:       at(11),
		})
	}
	return panes
}

// agentsFrom keeps the panes that run an agent, most urgent first.
func agentsFrom(panes []pane) []agent {
	var agents []agent
	for _, p := range panes {
		if p.State == "" || p.State == stateNone {
			continue
		}
		agents = append(agents, agent{
			PaneID:       p.ID,
			State:        p.State,
			Symbol:       p.Symbol,
			Name:         p.Agent,
			Detail:       p.Detail,
			Target:       p.Target,
			Cwd:          p.Cwd,
			WindowID:     p.WindowID,
			Subagents:    records(p.Subagents),
			Tokens:       p.Tokens,
			Active:       p.Active,
			WindowActive: p.WindowActive,
		})
	}
	sort.SliceStable(agents, func(i, j int) bool {
		return urgency[agents[i].State] > urgency[agents[j].State]
	})
	return agents
}

// records splits a \x1e-joined option into its non-empty entries.
func records(s string) []string {
	var out []string
	for _, r := range strings.Split(s, recordSep) {
		if r != "" {
			out = append(out, r)
		}
	}
	return out
}

// focusedPane reports whether the sidebar's own pane is the active one of
// its session's current window. A pane missing from the snapshot (running
// outside tmux) counts as focused, so tinting keeps working.
func focusedPane(panes []pane, self string) bool {
	if self == "" {
		return true
	}
	for _, p := range panes {
		if p.ID == self {
			return p.Active && p.WindowActive
		}
	}
	return true
}

// tmuxOption is a global tmux option, or def when unset.
func tmuxOption(name, def string) string {
	out, err := exec.Command("tmux", "show-options", "-gqv", name).Output()
	v := strings.TrimSpace(string(out))
	if err != nil || v == "" {
		return def
	}
	return v
}

// refreshInterval is @pi_sidebar_interval in seconds (scripts/lib.sh
// seeds it; the fallback covers running outside the plugin).
func refreshInterval() time.Duration {
	n, err := strconv.Atoi(tmuxOption("@pi_sidebar_interval", "2"))
	if err != nil || n <= 0 {
		n = 2
	}
	return time.Duration(n) * time.Second
}

// selfPane identifies this sidebar instance in @pi_sidebar_sel. tmux sets
// TMUX_PANE in every pane; the fallback covers running outside one.
func selfPane() string {
	if p := os.Getenv("TMUX_PANE"); p != "" {
		return p
	}
	return "sidebar"
}

// runTmux runs one tmux command line. Failures are silent: the target
// window or client may simply be gone.
func runTmux(args ...string) {
	_ = exec.Command("tmux", args...).Run()
}

// tabSelection marks win as the window the sidebar selected, moving the
// marker off old in ONE tmux call. window-status-format can tint on it:
//
//	#{?@pi_sidebar_sel,#[bg=...],...}
//
// The marker lives apart from @pi_window_bg so the watcher's own tints
// never fight the selection.
func tabSelection(old, win string) {
	var args []string
	if old != "" {
		args = append(args, "set-option", "-wqu", "-t", old, "@pi_sidebar_sel")
	}
	if win != "" {
		if len(args) > 0 {
			args = append(args, ";")
		}
		args = append(args, "set-option", "-wq", "-t", win, "@pi_sidebar_sel", selfPane())
	}
	if len(args) > 0 {
		runTmux(args...)
	}
}

// jumpTo focuses the agent's pane inside the client showing its session.
// In a nested frame that is the inner client: switching the outer one would
// tear the frame down.
func jumpTo(a agent) tea.Cmd {
	return func() tea.Msg {
		args := []string{
			"select-window", "-t", a.PaneID, ";",
			"select-pane", "-t", a.PaneID, ";",
		}
		if client := clientForSession(sessionOf(a.Target)); client != "" {
			args = append(args, "switch-client", "-c", client, "-t", a.PaneID)
		} else {
			args = append(args, "switch-client", "-t", a.PaneID)
		}
		runTmux(args...)
		return nil
	}
}

// sessionOf is the session part of "session:window.pane".
func sessionOf(target string) string {
	if i := strings.IndexByte(target, ':'); i >= 0 {
		return target[:i]
	}
	return target
}

// clientForSession picks a client attached to session, so a command can
// target the one actually displaying it instead of tmux's current client.
func clientForSession(session string) string {
	out, err := exec.Command("tmux", "list-clients", "-F",
		"#{client_name}"+fieldSep+"#{session_name}").Output()
	if err != nil {
		return ""
	}
	for _, line := range strings.Split(string(out), "\n") {
		f := strings.SplitN(line, fieldSep, 2)
		if len(f) == 2 && f[1] == session {
			return f[0]
		}
	}
	return ""
}
