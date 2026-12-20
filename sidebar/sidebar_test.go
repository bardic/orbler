package main

import (
	"errors"
	"strings"
	"testing"
	"time"

	tea "charm.land/bubbletea/v2"
)

// paneLine builds one list-panes snapshot line.
func paneLine(fields ...string) string {
	return strings.Join(fields, fieldSep)
}

func TestParseAgents(t *testing.T) {
	in := strings.Join([]string{
		paneLine("%1", "idle", "G", "claude", "+2 subagents", "main:1.0", "/home/me/src", "@10", "0", "1", "explore"+recordSep+"review"),
		paneLine("%2", "none", "", "", "", "main:2.0", "/tmp", "@11", "1", "1"),
		paneLine("%3", "error", "!", "omp", "", "main:3.0", "/tmp", "@12", "0", "1"),
		paneLine("%4", "working", "Y", "pi"), // short line
	}, "\n") + "\n"

	got := agentsFrom(parsePanes(in))
	if len(got) != 3 {
		t.Fatalf("got %d agents, want 3: %+v", len(got), got)
	}
	// Most urgent first: error (5) > idle (4) > working (2).
	if got[0].State != "error" || got[0].Name != "omp" || !got[0].WindowActive {
		t.Errorf("first agent = %+v, want error/omp with focus flags", got[0])
	}
	if got[1].State != "idle" || got[1].Detail != "+2 subagents" || got[1].WindowID != "@10" {
		t.Errorf("second agent = %+v, want idle with detail and window", got[1])
	}
	if len(got[1].Subagents) != 2 || got[1].Subagents[0] != "explore" {
		t.Errorf("subagents = %v, want two records from \\x1e", got[1].Subagents)
	}
	// Missing trailing fields read as empty, not shifted.
	if got[2].State != "working" || got[2].Target != "" || got[2].Cwd != "" || got[2].WindowID != "" {
		t.Errorf("short line = %+v, want working with empty tail", got[2])
	}
}

func TestFocusedPane(t *testing.T) {
	panes := parsePanes(strings.Join([]string{
		paneLine("%1", "idle", "", "", "", "s:1.0", "/a", "@1", "1", "1"),
		paneLine("%2", "idle", "", "", "", "s:1.1", "/b", "@1", "0", "1"),
	}, "\n"))

	if !focusedPane(panes, "%1") {
		t.Error("active pane should count as focused")
	}
	if focusedPane(panes, "%2") {
		t.Error("inactive pane should not count as focused")
	}
	if !focusedPane(panes, "") || !focusedPane(panes, "%9") {
		t.Error("unknown panes fail open")
	}
}

func TestVisibleFilters(t *testing.T) {
	m := model{agents: []agent{
		{Name: "claude", State: "idle", Target: "main:1.0"},
		{Name: "opencode", State: "working", Target: "dev:2.1", Cwd: "/home/me/orbler"},
	}}
	if got := m.visible(); len(got) != 2 {
		t.Fatalf("no filter: got %d agents", len(got))
	}
	m.filter = "ORBLER" // case-insensitive, matches cwd
	got := m.visible()
	if len(got) != 1 || got[0].Name != "opencode" {
		t.Fatalf("filter: got %+v", got)
	}
}

func TestTruncation(t *testing.T) {
	cases := []struct {
		name string
		fn   func(string, int) string
		in   string
		w    int
		want string
	}{
		{"truncate short", truncate, "abc", 10, "abc"},
		{"truncate cut", truncate, "abcdef", 4, "abc…"},
		{"truncate zero", truncate, "abc", 0, ""},
		{"left short", truncateLeft, "abc", 10, "abc"},
		{"left cut", truncateLeft, "abcdef", 4, "…def"},
		{"left zero", truncateLeft, "abc", 0, ""},
	}
	for _, c := range cases {
		if got := c.fn(c.in, c.w); got != c.want {
			t.Errorf("%s: got %q, want %q", c.name, got, c.want)
		}
	}
}

func TestSessionOf(t *testing.T) {
	if got := sessionOf("main:1.0"); got != "main" {
		t.Errorf("target: got %q", got)
	}
	if got := sessionOf("main"); got != "main" {
		t.Errorf("bare session: got %q", got)
	}
}

func TestFilterEdit(t *testing.T) {
	m := newModel(time.Second)
	m.agents = []agent{{PaneID: "%1", Name: "claude"}, {PaneID: "%2", Name: "pi"}}
	m.filter = "pi"

	var mm tea.Model = m
	// "/" starts from the applied filter; typing narrows the list live.
	mm, _ = mm.Update(tea.KeyPressMsg{Code: '/', Text: "/"})
	mm, _ = mm.Update(tea.KeyPressMsg{Code: 'c', Text: "c"})
	m = mm.(model)
	if !m.editing || m.query() != "pic" {
		t.Fatalf("editing=%v query=%q, want pic", m.editing, m.query())
	}
	// esc drops the edit and restores the applied filter.
	mm, _ = mm.Update(tea.KeyPressMsg{Code: tea.KeyEscape})
	m = mm.(model)
	if m.editing || m.query() != "pi" {
		t.Fatalf("after esc: editing=%v query=%q, want pi", m.editing, m.query())
	}
	// enter keeps the typed filter.
	mm, _ = mm.Update(tea.KeyPressMsg{Code: '/'})
	mm, _ = mm.Update(tea.KeyPressMsg{Code: 'x', Text: "x"})
	mm, _ = mm.Update(tea.KeyPressMsg{Code: tea.KeyEnter})
	m = mm.(model)
	if m.editing || m.filter != "pix" {
		t.Fatalf("after enter: editing=%v filter=%q, want pix", m.editing, m.filter)
	}
}

func TestSelectionFollowsPane(t *testing.T) {
	m := newModel(time.Second)
	m.agents = []agent{
		{PaneID: "%1", State: "error"},
		{PaneID: "%2", State: "idle"},
	}
	m.cursor = 1 // %2

	// %2 becomes the urgent one: the order flips, the selection follows.
	next := []agent{
		{PaneID: "%2", State: "error"},
		{PaneID: "%1", State: "idle"},
	}
	mm, _ := m.Update(agentsMsg{agents: next})
	m = mm.(model)
	if a, ok := m.selected(); !ok || a.PaneID != "%2" {
		t.Fatalf("selected = %+v, want %%2", a)
	}
}

func TestMirrorWhenUnfocused(t *testing.T) {
	m := newModel(time.Second)
	m.agents = []agent{
		{PaneID: "%1", WindowID: "@1"},
		{PaneID: "%2", WindowID: "@2"},
	}
	m.cursor = 0

	// Blurred snapshot: the cursor follows the active tab's agent.
	mm, _ := m.Update(agentsMsg{
		agents: []agent{
			{PaneID: "%1", WindowID: "@1"},
			{PaneID: "%2", WindowID: "@2", Active: true, WindowActive: true},
		},
		unfocused: true,
	})
	m = mm.(model)
	if a, ok := m.selected(); !ok || a.PaneID != "%2" {
		t.Fatalf("selected = %+v, want %%2", a)
	}
	if m.focused {
		t.Fatal("model should be unfocused")
	}
}

func TestAgentsErrorKeepsList(t *testing.T) {
	m := newModel(time.Second)
	m.agents = []agent{{PaneID: "%1"}}
	mm, _ := m.Update(agentsMsg{err: errors.New("tmux gone")})
	m = mm.(model)
	if len(m.agents) != 1 || m.err == nil {
		t.Fatalf("agents=%d err=%v, want the old list and the error", len(m.agents), m.err)
	}
}

func TestClampOffsets(t *testing.T) {
	m := newModel(time.Second)
	m.height = 10 // two blocks fit
	m.agents = []agent{{}, {}, {}, {}, {}}
	m.cursor = 4
	m.clamp()
	if m.offset != 3 {
		t.Fatalf("offset = %d, want 3", m.offset)
	}
	// A filter with no matches must not leave the list scrolled.
	m.filter = "zzz"
	m.clamp()
	if m.offset != 0 || m.cursor != 0 {
		t.Fatalf("after empty filter: offset=%d cursor=%d, want 0/0", m.offset, m.cursor)
	}
}

func TestRowAt(t *testing.T) {
	m := newModel(time.Second)
	m.agents = []agent{{}, {}, {}}
	m.offset = 1
	top := headerHeight + ruleHeight
	if i, ok := m.rowAt(top); !ok || i != 1 {
		t.Errorf("first row = %d/%v, want 1/true", i, ok)
	}
	if i, ok := m.rowAt(top + blockHeight); !ok || i != 2 {
		t.Errorf("second block = %d/%v, want 2/true", i, ok)
	}
	if _, ok := m.rowAt(0); ok {
		t.Error("header row should not map to an agent")
	}
	if _, ok := m.rowAt(top + 2*blockHeight); ok {
		t.Error("past the last agent should not map")
	}
}

func TestSubagentLines(t *testing.T) {
	m := newModel(time.Second)
	m.width, m.height = 30, 12
	m.agents = []agent{
		{PaneID: "%1", Name: "claude", Subagents: []string{"explore", "review"}},
		{PaneID: "%2", Name: "pi", Subagents: []string{"test"}},
	}

	out := m.render()
	if !strings.Contains(out, "├ explore") || !strings.Contains(out, "└ review") {
		t.Errorf("subagent lines missing: %q", out)
	}

	// The first block is 5 lines (name, path, 2 subagents, separator), so
	// the second starts right after it; the separator belongs to the first.
	top := headerHeight + ruleHeight
	if i, ok := m.rowAt(top + 5); !ok || i != 1 {
		t.Errorf("row after a tall block = %d/%v, want 1/true", i, ok)
	}
	if i, ok := m.rowAt(top + 4); !ok || i != 0 {
		t.Errorf("separator row = %d/%v, want 0/true", i, ok)
	}
}

func TestSortAndHide(t *testing.T) {
	m := newModel(time.Second)
	m.agents = []agent{
		{PaneID: "%1", Name: "zeta", Cwd: "/b"},
		{PaneID: "%2", Name: "alpha", Cwd: "/a"},
	}
	// Urgency keeps the watcher's order.
	if got := m.visible(); got[0].Name != "zeta" {
		t.Fatalf("urgency order = %v", got)
	}
	m.sort = sortName
	if got := m.visible(); got[0].Name != "alpha" {
		t.Errorf("name order = %v", got)
	}
	m.sort = sortPath
	if got := m.visible(); got[0].Name != "alpha" {
		t.Errorf("path order = %v", got)
	}

	m.hidden = map[string]bool{"%2": true}
	if got := m.visible(); len(got) != 1 || got[0].Name != "zeta" {
		t.Errorf("hidden filter = %v", got)
	}
}

func TestTokenLabel(t *testing.T) {
	cases := map[string]string{
		"":        "",
		"0":       "",
		"950":     "950",
		"12345":   "12.3k",
		"12000":   "12k",
		"1234567": "1.2M",
	}
	for in, want := range cases {
		if got := tokenLabel(in); got != want {
			t.Errorf("tokenLabel(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestRenderFillsPane(t *testing.T) {
	m := newModel(time.Second)
	m.width, m.height = 30, 12
	m.agents = []agent{
		{PaneID: "%1", State: "idle", Name: "claude", Detail: "+2 subagents", Target: "main:1.0", Cwd: "/home/me/src"},
		{PaneID: "%2", State: "working", Name: "pi", Target: "dev:2.1", Cwd: "/tmp/some/very/deep/project/tail"},
	}

	lines := strings.Split(m.render(), "\n")
	if len(lines) != m.height {
		t.Fatalf("got %d lines, want %d", len(lines), m.height)
	}
	if !strings.Contains(lines[0], "AGENTS 2") || !strings.Contains(lines[0], "1/2") {
		t.Errorf("header = %q", lines[0])
	}
	// The pane target is gone; the path keeps its end.
	out := m.render()
	if strings.Contains(out, "main:1.0") || strings.Contains(out, "dev:2.1") {
		t.Errorf("pane target still rendered: %q", out)
	}
	if !strings.Contains(out, "…some/very/deep/project/tail") || strings.Contains(out, "/tmp/some") {
		t.Errorf("path not cut from the left: %q", out)
	}
	// The footer is pinned to the last row, help from the second-to-last
	// block down is blank.
	if !strings.Contains(lines[m.height-1], "j/k") {
		t.Errorf("footer = %q", lines[m.height-1])
	}
	if strings.TrimSpace(lines[m.height-2]) != "" {
		t.Errorf("line above the footer = %q, want blank", lines[m.height-2])
	}

	// Blurred: no reverse selection; the active item is underlined instead.
	m.focused = false
	out = m.render()
	if strings.Contains(out, "\x1b[7m") || !strings.Contains(out, "\x1b[4m") {
		t.Errorf("blurred render = %q", out)
	}
	if !strings.Contains(out, "following the active tab") {
		t.Errorf("blurred footer = %q", out)
	}
	m.focused = true

	// No matches: the empty state explains the filter.
	m.filter = "zzz"
	out = m.render()
	if !strings.Contains(out, "no matches") {
		t.Errorf("empty filter render = %q", out)
	}
}
