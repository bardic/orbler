package main

import (
	"sort"
	"strings"
	"time"
	"unicode"

	tea "charm.land/bubbletea/v2"
)

// tickMsg asks for a fresh pane snapshot and schedules the next tick.
type tickMsg struct{}

// agentsMsg carries one snapshot from refresh.
type agentsMsg struct {
	agents    []agent
	unfocused bool // the sidebar's pane is not tmux's active one
	err       error
}

// sortMode is how the list is ordered.
type sortMode int

const (
	sortUrgency sortMode = iota // the watcher's order: most urgent first
	sortName
	sortPath
)

func (s sortMode) String() string {
	switch s {
	case sortName:
		return "name"
	case sortPath:
		return "path"
	default:
		return "urgency"
	}
}

// next cycles urgency → name → path.
func (s sortMode) next() sortMode {
	switch s {
	case sortUrgency:
		return sortName
	case sortName:
		return sortPath
	default:
		return sortUrgency
	}
}

type model struct {
	agents   []agent
	cursor   int             // index into visible()
	offset   int             // first visible block
	filter   string          // applied filter
	input    []rune          // filter being edited, previewed live
	inputPos int             // cursor in input, in runes
	editing  bool            // typing a filter
	sort     sortMode        // list order
	hidden   map[string]bool // pane ids hidden from the list
	width    int
	height   int
	interval time.Duration
	focused  bool   // the sidebar's pane is tmux's active one
	tinted   string // window carrying this sidebar's @pi_sidebar_sel
	err      error
}

func newModel(interval time.Duration) model {
	return model{
		interval: interval,
		width:    defaultWidth,
		height:   defaultHeight,
		focused:  true,
		hidden:   map[string]bool{},
	}
}

// Init starts the data flow: one immediate snapshot plus the refresh tick.
func (m model) Init() tea.Cmd {
	return tea.Batch(refresh, tick(m.interval))
}

// refresh re-reads every pane's orbler options and where tmux's focus is.
func refresh() tea.Msg {
	panes, err := listPanes()
	if err != nil {
		return agentsMsg{err: err}
	}
	return agentsMsg{
		agents:    agentsFrom(panes),
		unfocused: !focusedPane(panes, selfPane()),
	}
}

// tick schedules the next refresh.
func tick(d time.Duration) tea.Cmd {
	return tea.Tick(d, func(time.Time) tea.Msg { return tickMsg{} })
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	m, cmd := m.handle(msg)
	m.syncTint()
	return m, cmd
}

// handle is Update without the tab tint; Update reconciles the tint after
// every message so it always follows the selection.
func (m model) handle(msg tea.Msg) (model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
		m.clamp()
	case tea.FocusMsg:
		m.focused = true
		return m, refresh
	case tea.BlurMsg:
		// Drop the tab marker now; the refresh brings fresh pane focus and
		// lets the list follow the active tab.
		m.focused = false
		return m, refresh
	case agentsMsg:
		m.applyAgents(msg)
	case tickMsg:
		return m, tea.Batch(refresh, tick(m.interval))
	case tea.PasteMsg:
		if m.editing {
			m.insert([]rune(oneLine(msg.Content)))
			m.clamp()
		}
	case tea.MouseWheelMsg:
		switch msg.Mouse().Button {
		case tea.MouseWheelUp:
			m.cursor--
		case tea.MouseWheelDown:
			m.cursor++
		}
		m.clamp()
	case tea.MouseClickMsg:
		if msg.Mouse().Button == tea.MouseLeft {
			if i, ok := m.rowAt(msg.Mouse().Y); ok {
				m.cursor = i
				m.clamp()
			}
		}
	case tea.KeyPressMsg:
		return m.updateKey(msg)
	}
	return m, nil
}

// applyAgents swaps in a snapshot. A focused sidebar keeps its selected
// agent selected (a state change reorders the list, but the cursor should
// follow the agent, not the index); a blurred one follows the active tab.
// A failed read keeps the last good list and shows the error.
func (m *model) applyAgents(msg agentsMsg) {
	if msg.err != nil {
		m.err = msg.err
		return
	}
	m.err = nil
	sel := ""
	if a, ok := m.selected(); ok {
		sel = a.PaneID
	}
	m.agents = msg.agents
	m.focused = !msg.unfocused
	if m.focused {
		m.follow(sel)
	} else {
		m.mirror()
	}
	m.clamp()
}

// follow re-points the cursor at the agent that was selected, wherever the
// refresh moved it.
func (m *model) follow(paneID string) {
	if paneID == "" {
		return
	}
	for i, a := range m.visible() {
		if a.PaneID == paneID {
			m.cursor = i
			return
		}
	}
}

// mirror points the list at the agent in tmux's active pane, so a blurred
// sidebar shows where you actually are.
func (m *model) mirror() {
	for i, a := range m.visible() {
		if a.Active && a.WindowActive {
			m.cursor = i
			return
		}
	}
}

// toggleHide hides the selected agent (or brings it back); H clears them
// all. Hidden is by pane id, so it survives refreshes and reorders.
func (m *model) toggleHide() {
	a, ok := m.selected()
	if !ok {
		return
	}
	if m.hidden == nil {
		m.hidden = map[string]bool{}
	}
	if m.hidden[a.PaneID] {
		delete(m.hidden, a.PaneID)
	} else {
		m.hidden[a.PaneID] = true
	}
}

func (m model) hiddenCount() int {
	return len(m.hidden)
}

// stateCount is how many listed agents are in state.
func (m model) stateCount(state string) int {
	n := 0
	for _, a := range m.visible() {
		if a.State == state {
			n++
		}
	}
	return n
}

// syncTint mirrors the selection onto the tmux tab of its window, so
// window-status-format can tint it (@pi_sidebar_sel). Only a focused sidebar
// tints: once you leave it, the marker is dropped and the list follows the
// active tab. One tmux call happens per window change.
func (m *model) syncTint() {
	win := ""
	if m.focused {
		if a, ok := m.selected(); ok {
			win = a.WindowID
		}
	}
	if win == m.tinted {
		return
	}
	old := m.tinted
	m.tinted = win
	tabSelection(old, win)
}

// clearTint removes this sidebar's tab marker on exit.
func (m model) clearTint() {
	if m.tinted != "" {
		tabSelection(m.tinted, "")
	}
}

func (m model) updateKey(msg tea.KeyPressMsg) (model, tea.Cmd) {
	key := msg.String()
	if key == "ctrl+c" {
		return m, tea.Quit
	}
	if m.editing {
		m.editKey(key, msg.Text)
		m.clamp()
		return m, nil
	}
	switch key {
	case "q":
		return m, tea.Quit
	case "j", "down":
		m.cursor++
	case "k", "up":
		m.cursor--
	case "g", "home":
		m.cursor = 0
	case "G", "end":
		m.cursor = len(m.visible()) - 1
	case "ctrl+d":
		m.cursor += max(1, m.pageSize()/2)
	case "ctrl+u":
		m.cursor -= max(1, m.pageSize()/2)
	case "pgdown":
		m.cursor += m.pageSize()
	case "pgup":
		m.cursor -= m.pageSize()
	case "/":
		m.input = []rune(m.filter)
		m.inputPos = len(m.input)
		m.editing = true
	case "s":
		sel := ""
		if a, ok := m.selected(); ok {
			sel = a.PaneID
		}
		m.sort = m.sort.next()
		m.follow(sel)
	case "x":
		m.toggleHide()
	case "H":
		m.hidden = map[string]bool{}
	case "esc":
		m.filter = ""
		m.cursor, m.offset = 0, 0
	case "r":
		return m, refresh
	case "enter":
		if a, ok := m.selected(); ok {
			return m, jumpTo(a)
		}
	}
	m.clamp()
	return m, nil
}

// editKey handles one key in the filter input: text is inserted at the
// cursor, control keys move or delete. The filter previews live, so the
// list narrows as you type; esc drops the edit and restores the applied one.
func (m *model) editKey(key, text string) {
	switch key {
	case "enter":
		m.filter = string(m.input)
		m.editing = false
	case "esc":
		m.editing = false
	case "left":
		m.inputPos = max(0, m.inputPos-1)
	case "right":
		m.inputPos = min(len(m.input), m.inputPos+1)
	case "home", "ctrl+a":
		m.inputPos = 0
	case "end", "ctrl+e":
		m.inputPos = len(m.input)
	case "backspace":
		if m.inputPos > 0 {
			m.cut(m.inputPos-1, m.inputPos)
		}
	case "delete":
		m.cut(m.inputPos, m.inputPos+1)
	case "ctrl+u":
		m.cut(0, m.inputPos)
	case "ctrl+w":
		m.deleteWord()
	default:
		// Text is the printed characters; empty for control keys.
		if text != "" {
			m.insert([]rune(text))
		}
	}
}

// insert puts rs at the cursor.
func (m *model) insert(rs []rune) {
	if len(rs) == 0 {
		return
	}
	next := make([]rune, 0, len(m.input)+len(rs))
	next = append(next, m.input[:m.inputPos]...)
	next = append(next, rs...)
	next = append(next, m.input[m.inputPos:]...)
	m.input = next
	m.inputPos += len(rs)
}

// cut removes input[i:j] and leaves the cursor at i.
func (m *model) cut(i, j int) {
	i, j = max(i, 0), min(j, len(m.input))
	if i >= j {
		return
	}
	m.input = append(m.input[:i], m.input[j:]...)
	m.inputPos = i
}

// deleteWord removes the word before the cursor, like ctrl+w in a shell.
func (m *model) deleteWord() {
	i := m.inputPos
	for i > 0 && unicode.IsSpace(m.input[i-1]) {
		i--
	}
	for i > 0 && !unicode.IsSpace(m.input[i-1]) {
		i--
	}
	m.cut(i, m.inputPos)
}

// query is what the list is filtered by: the live input while editing,
// otherwise the applied filter.
func (m model) query() string {
	if m.editing {
		return string(m.input)
	}
	return m.filter
}

// visible is agents after hiding and filtering (case-insensitively, on
// anything shown for an agent), in the chosen order.
func (m model) visible() []agent {
	q := strings.ToLower(m.query())
	out := make([]agent, 0, len(m.agents))
	for _, a := range m.agents {
		if m.hidden[a.PaneID] {
			continue
		}
		if q != "" && !strings.Contains(a.search(), q) {
			continue
		}
		out = append(out, a)
	}
	switch m.sort {
	case sortName:
		sort.SliceStable(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	case sortPath:
		sort.SliceStable(out, func(i, j int) bool { return out[i].Cwd < out[j].Cwd })
	}
	return out
}

// search is everything shown for an agent, lowercased for the filter.
func (a agent) search() string {
	return strings.ToLower(strings.Join(
		[]string{a.Name, a.State, a.Detail, a.Target, a.Cwd,
			strings.Join(a.Subagents, " ")}, " "))
}

func (m model) selected() (agent, bool) {
	v := m.visible()
	if m.cursor < 0 || m.cursor >= len(v) {
		return agent{}, false
	}
	return v[m.cursor], true
}

// rowAt maps a mouse row to the agent block drawn there.
func (m model) rowAt(y int) (int, bool) {
	y -= headerHeight + ruleHeight
	if y < 0 || y >= m.listHeight() {
		return 0, false
	}
	v := m.visible()
	used := 0
	for i := m.offset; i < len(v); i++ {
		used += blockLines(v[i])
		if y < used {
			return i, true
		}
	}
	return 0, false
}

// pageSize is roughly a screen of blocks, for page moves.
func (m model) pageSize() int {
	return max(1, m.listHeight()/blockHeight)
}

// clamp keeps the cursor on a visible agent and scrolled into view.
func (m *model) clamp() {
	n := len(m.visible())
	m.cursor = min(max(m.cursor, 0), max(n-1, 0))
	m.offset = min(max(m.offset, 0), max(n-1, 0))
	if n == 0 {
		m.offset = 0
		return
	}
	v := m.visible()
	if m.cursor < m.offset {
		m.offset = m.cursor
	}
	// Drop blocks off the top until the cursor's block fits.
	used := 0
	for i := m.offset; i <= m.cursor; i++ {
		used += blockLines(v[i])
	}
	for m.offset < m.cursor && used > m.listHeight() {
		used -= blockLines(v[m.offset])
		m.offset++
	}
}
