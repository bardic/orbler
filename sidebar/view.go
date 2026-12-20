package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
	"github.com/charmbracelet/x/ansi"
)

// Layout: a header row, a rule, a gap, a footer row, and per agent a block
// (name, path, one line per subagent) plus a blank separator.
const (
	headerHeight = 1
	ruleHeight   = 1
	listGap      = 1 // breathing room under the rule
	footerHeight = 1
	blockHeight  = 3 // the smallest block: name, path, separator
)

// Sizes and text shared by the model and the renderer.
const (
	defaultWidth  = 80
	defaultHeight = 24

	prompt   = "/"  // filter prompt
	indent   = "  " // under the agent's name
	ellipsis = "…"
	hintSep  = " · "
)

var (
	titleStyle  = lipgloss.NewStyle().Bold(true)
	dimStyle    = lipgloss.NewStyle().Faint(true)
	selStyle    = lipgloss.NewStyle().Reverse(true)
	mirrorStyle = lipgloss.NewStyle().Underline(true)
	errStyle    = lipgloss.NewStyle().Foreground(lipgloss.Color("1"))
	okStyle     = lipgloss.NewStyle().Foreground(lipgloss.Color("2"))

	// ANSI colour indices, so the states follow the tmux theme.
	stateStyles = map[string]lipgloss.Style{
		stateError:      lipgloss.NewStyle().Foreground(lipgloss.Color("1")).Bold(true),
		stateIdle:       lipgloss.NewStyle().Foreground(lipgloss.Color("2")).Bold(true),
		stateBackground: lipgloss.NewStyle().Foreground(lipgloss.Color("4")).Bold(true),
		stateWorking:    lipgloss.NewStyle().Foreground(lipgloss.Color("3")).Bold(true),
		stateThinking:   lipgloss.NewStyle().Foreground(lipgloss.Color("5")).Bold(true),
	}
)

// stateStyle is the name style for a state, bold for unknown ones.
func stateStyle(state string) lipgloss.Style {
	if s, ok := stateStyles[state]; ok {
		return s
	}
	return titleStyle
}

// View declares the whole UI state: Bubble Tea brings the renderer, the
// alternate screen and the synchronized updates; the cursor, focus reports
// and mouse mode ride along with it.
func (m model) View() tea.View {
	v := tea.NewView(m.render())
	v.AltScreen = true
	v.ReportFocus = true
	v.MouseMode = tea.MouseModeCellMotion
	if m.editing {
		_, x := m.inputLayout()
		c := tea.NewCursor(x, 0)
		c.Shape = tea.CursorBar
		v.Cursor = c
	}
	return v
}

// render fills the pane exactly: header, rule, list padded to the bottom,
// footer.
func (m model) render() string {
	w, h := m.viewWidth(), m.viewHeight()
	lines := []string{m.header(w), m.rule(w)}
	for i := 0; i < listGap; i++ {
		lines = append(lines, "")
	}

	agents := m.visible()
	if len(agents) == 0 {
		e := m.empty(w)
		for i := 0; i < max((m.listHeight()-len(e))/2, 0); i++ {
			lines = append(lines, "")
		}
		lines = append(lines, e...)
	} else {
		used := 0
		for i := m.offset; i < len(agents); i++ {
			n := blockLines(agents[i])
			if used > 0 && used+n > m.listHeight() {
				break
			}
			lines = append(lines, m.block(agents[i], i == m.cursor, w)...)
			used += n
		}
	}

	// The footer stays on the last row; anything that does not fit is cut.
	body := max(h-footerHeight, 0)
	if len(lines) > body {
		lines = lines[:body]
	}
	for len(lines) < body {
		lines = append(lines, "")
	}
	return strings.Join(append(lines, m.footer(w)), "\n")
}

// header is the title row: the agent count (or the filter) with a summary,
// and the selected position on the right.
func (m model) header(w int) string {
	right := m.position()
	rw := ansi.StringWidth(right)
	avail := w
	if right != "" && rw+1 < w {
		avail = w - rw - 1
	}

	var left string
	switch {
	case m.editing:
		shown, _ := m.inputLayout()
		left = titleStyle.Render(prompt + shown)
	case m.filter != "":
		left = titleStyle.Render(truncate(prompt+m.filter, avail))
	default:
		left = titleStyle.Render(fmt.Sprintf("AGENTS %d", len(m.agents)))
		room := avail - ansi.StringWidth(left) - ansi.StringWidth(hintSep)
		if extra := m.headerExtra(room); extra != "" {
			left += dimStyle.Render(hintSep) + extra
		}
	}

	lw := ansi.StringWidth(left)
	if right == "" || lw+rw+1 > w {
		return truncate(left, w)
	}
	return left + strings.Repeat(" ", w-lw-rw) + dimStyle.Render(right)
}

// headerExtra summarizes the list within room cells: how many failed or are
// waiting on you, hidden agents, and the order when it is not urgency.
// Segments that do not fit are dropped whole.
func (m model) headerExtra(room int) string {
	var out string
	add := func(s string) {
		sep := 0
		if out != "" {
			sep = ansi.StringWidth(hintSep)
		}
		if ansi.StringWidth(out)+sep+ansi.StringWidth(s) > room {
			return
		}
		if out != "" {
			out += dimStyle.Render(hintSep)
		}
		out += s
	}
	if n := m.stateCount(stateError); n > 0 {
		add(errStyle.Render(fmt.Sprintf("!%d", n)))
	}
	if n := m.stateCount(stateIdle); n > 0 {
		add(okStyle.Render(fmt.Sprintf("●%d", n)))
	}
	if n := m.hiddenCount(); n > 0 {
		add(dimStyle.Render(fmt.Sprintf("%d hidden", n)))
	}
	if m.sort != sortUrgency {
		add(dimStyle.Render(m.sort.String()))
	}
	return out
}

// rule is the dim line under the header.
func (m model) rule(w int) string {
	return dimStyle.Render(strings.Repeat("─", max(w, 0)))
}

// position is the selected agent's place in the list.
func (m model) position() string {
	if n := len(m.visible()); n > 0 {
		return fmt.Sprintf("%d/%d", m.cursor+1, n)
	}
	return ""
}

// blockLines is how many lines one agent takes: name, path, one per
// running subagent, and the blank separator.
func blockLines(a agent) int {
	return len(a.Subagents) + 3
}

// listTop is the row where the list starts.
func (m model) listTop() int {
	return headerHeight + ruleHeight + listGap
}

// listHeight is the lines between the rule and the footer.
func (m model) listHeight() int {
	return max(m.viewHeight()-m.listTop()-footerHeight, 0)
}

// block renders one agent: orb, name and detail; its working directory
// with the token badge; one line per running subagent; and a blank
// separator. The cursor is reversed while the sidebar is focused, and
// underlined when it merely mirrors the active tab.
func (m model) block(a agent, current bool, w int) []string {
	sym := a.Symbol
	if sym == "" {
		sym = defaultSymbol(a.State)
	}
	detail := detailSuffix(a.Detail)

	body := []string{
		sym + " " + a.Name + detail,
		pathLine(shortenHome(a.Cwd), tokenLabel(a.Tokens), w),
	}
	for i, sub := range a.Subagents {
		conn := "├"
		if i == len(a.Subagents)-1 {
			conn = "└"
		}
		body = append(body, indent+conn+" "+sub)
	}

	lines := make([]string, 0, len(body)+1)
	switch {
	case current && m.focused:
		// Plain text under one style: nested styles reset the reverse.
		for _, l := range body {
			lines = append(lines, selStyle.Width(w).Render(truncate(l, w)))
		}
	case current:
		// Blurred: this is the active tab, not our selection.
		lines = append(lines, mirrorStyle.Render(truncate(body[0], w)))
		for _, l := range body[1:] {
			lines = append(lines, dimStyle.Render(truncate(l, w)))
		}
	default:
		head := truncate(sym+" "+stateStyle(a.State).Render(a.Name), w)
		if detail != "" {
			head = truncate(sym+" "+stateStyle(a.State).Render(a.Name)+dimStyle.Render(detail), w)
		}
		lines = append(lines, head)
		for _, l := range body[1:] {
			lines = append(lines, dimStyle.Render(truncate(l, w)))
		}
	}
	return append(lines, "")
}

// pathLine is the indented path with the token badge on the right; the path
// keeps its end when space runs short.
func pathLine(path, tokens string, w int) string {
	pathW := w
	if tokens != "" {
		pathW = max(w-ansi.StringWidth(tokens)-1, 1)
	}
	line := fitPath(path, pathW)
	if tokens == "" {
		return line
	}
	pad := w - ansi.StringWidth(line) - ansi.StringWidth(tokens)
	if pad < 1 {
		return line
	}
	return line + strings.Repeat(" ", pad) + tokens
}

// tokenLabel shortens a token count for the badge: 950, 12.3k, 1.2M.
func tokenLabel(n string) string {
	v, err := strconv.Atoi(n)
	if err != nil || v <= 0 {
		return ""
	}
	f := float64(v)
	unit := ""
	switch {
	case v >= 1_000_000:
		f, unit = f/1e6, "M"
	case v >= 1_000:
		f, unit = f/1e3, "k"
	}
	if unit == "" {
		return strconv.Itoa(v)
	}
	return strings.TrimSuffix(fmt.Sprintf("%.1f", f), ".0") + unit
}

// fitPath indents a path and keeps its end when it does not fit: the tail of
// a path says more than its root.
func fitPath(path string, w int) string {
	if w <= 0 {
		return ""
	}
	if w <= len(indent) {
		return indent[:w]
	}
	return indent + truncateLeft(path, w-len(indent))
}

// empty is the message shown when there is nothing to list.
func (m model) empty(w int) []string {
	msg, hint := "no agents", "open an agent pane"
	switch {
	case m.query() != "" && m.editing:
		msg, hint = "no matches", "esc cancels"
	case m.query() != "":
		msg, hint = "no matches", "esc clears the filter"
	case m.hiddenCount() > 0:
		msg, hint = "all hidden", "H shows them again"
	}
	return []string{
		dimStyle.Render(truncate(indent+msg, w)),
		dimStyle.Render(truncate(indent+hint, w)),
	}
}

// footer is the help line, or the last error.
func (m model) footer(w int) string {
	switch {
	case m.err != nil:
		return errStyle.Render(truncate("! "+m.err.Error(), w))
	case m.editing:
		return hints(w, "enter", "apply", "esc", "cancel", "←→", "move", "ctrl+u", "clear")
	case !m.focused:
		return dimStyle.Render(truncate("following the active tab", w))
	case m.filter != "":
		return hints(w, "esc", "clear filter", "enter", "jump", "q", "quit")
	default:
		return hints(w, "j/k", "move", "enter", "jump", prompt, "filter", "q", "quit")
	}
}

// hints renders as many key/label pairs as fit, keys bold and labels faint.
func hints(w int, pairs ...string) string {
	var out strings.Builder
	used := 0
	for i := 0; i+1 < len(pairs); i += 2 {
		need := ansi.StringWidth(pairs[i] + " " + pairs[i+1])
		if used > 0 {
			need += ansi.StringWidth(hintSep)
		}
		if used+need > w {
			break
		}
		if used > 0 {
			out.WriteString(dimStyle.Render(hintSep))
		}
		out.WriteString(titleStyle.Render(pairs[i]))
		out.WriteString(" " + dimStyle.Render(pairs[i+1]))
		used += need
	}
	if used == 0 && len(pairs) >= 2 {
		return titleStyle.Render(truncate(pairs[0], w))
	}
	return out.String()
}

// inputLayout is the filter input as displayed and where the real cursor
// goes: a long input scrolls so its end stays visible.
func (m model) inputLayout() (shown string, cursorX int) {
	s := string(m.input)
	total := ansi.StringWidth(s)
	pre := ansi.StringWidth(string(m.input[:m.inputPos]))
	avail := m.inputAvail()

	shown = s
	cursorX = len(prompt) + pre
	if total > avail {
		shown = ansi.TruncateLeft(s, total-avail+1, ellipsis)
		cursorX = len(prompt) + pre - (total - (avail - 1))
	}
	return shown, min(max(cursorX, 0), m.viewWidth()-1)
}

// inputAvail is the cells the filter input may use: the pane minus the
// prompt and the right-aligned position.
func (m model) inputAvail() int {
	avail := m.viewWidth() - len(prompt)
	if r := ansi.StringWidth(m.position()); r > 0 {
		avail -= r + 1
	}
	return max(avail, 1)
}

func (m model) viewWidth() int {
	if m.width > 0 {
		return m.width
	}
	return defaultWidth
}

func (m model) viewHeight() int {
	if m.height > 0 {
		return m.height
	}
	return defaultHeight
}

// truncate cuts s to at most w terminal columns, ellipsizing. ansi knows
// about wide characters, which plain len() does not.
func truncate(s string, w int) string {
	if w <= 0 {
		return ""
	}
	return ansi.Truncate(s, w, ellipsis)
}

// truncateLeft cuts s to at most w columns from the left, keeping its end.
func truncateLeft(s string, w int) string {
	if w <= 0 {
		return ""
	}
	if ansi.StringWidth(s) <= w {
		return s
	}
	return ansi.TruncateLeft(s, ansi.StringWidth(s)-w+1, ellipsis)
}

// oneLine keeps pasted text on the filter's single line.
func oneLine(s string) string {
	return strings.Map(func(r rune) rune {
		if r == '\n' || r == '\r' || r == '\t' {
			return ' '
		}
		return r
	}, s)
}

func detailSuffix(detail string) string {
	if detail == "" {
		return ""
	}
	return " " + detail
}

// shortenHome abbreviates the user's home directory to "~".
func shortenHome(path string) string {
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		return path
	}
	if path == home {
		return "~"
	}
	if strings.HasPrefix(path, home+string(os.PathSeparator)) {
		return "~" + path[len(home):]
	}
	return path
}

// defaultSymbol mirrors @pi_orb_symbol_<state> in scripts/lib.sh, for a pane
// whose watcher-written symbol is missing.
func defaultSymbol(state string) string {
	switch state {
	case stateThinking:
		return "🔴"
	case stateWorking:
		return "🟡"
	case stateBackground:
		return "🔵"
	case stateIdle:
		return "🟢"
	case stateError:
		return "⚠️"
	default:
		return "⚪"
	}
}
