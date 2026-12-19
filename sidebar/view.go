package main

import (
	"fmt"
	"os"
	"strings"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
	"github.com/charmbracelet/x/ansi"
)

// Layout: one header row, one footer row, and per agent a 2-line block plus
// a blank separator.
const (
	headerHeight = 1
	footerHeight = 1
	blockHeight  = 3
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
)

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

// render fills the pane exactly: header, list padded to the bottom, footer.
func (m model) render() string {
	w, h := m.viewWidth(), m.viewHeight()
	lines := []string{m.header(w)}

	agents := m.visible()
	if len(agents) == 0 {
		lines = append(lines, m.empty(w)...)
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

// header is the title row: the agent count, or the filter being typed or
// applied, with the selected position on the right.
func (m model) header(w int) string {
	var left string
	switch {
	case m.editing:
		shown, _ := m.inputLayout()
		left = prompt + shown
	case m.filter != "":
		left = prompt + m.filter
	default:
		left = fmt.Sprintf("AGENTS %d", len(m.agents))
	}

	right := m.position()
	lw, rw := ansi.StringWidth(left), ansi.StringWidth(right)
	if gap := w - lw - rw; right == "" || gap < 1 {
		return titleStyle.Render(truncate(left, w))
	}
	return titleStyle.Render(left) + strings.Repeat(" ", w-lw-rw) + dimStyle.Render(right)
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

// listHeight is the lines between header and footer.
func (m model) listHeight() int {
	return max(m.viewHeight()-headerHeight-footerHeight, 0)
}

// block renders one agent: orb, name and detail; its working directory;
// one line per running subagent; and a blank separator. The cursor is
// reversed while the sidebar is focused, and underlined when it merely
// mirrors the active tab.
func (m model) block(a agent, current bool, w int) []string {
	sym := a.Symbol
	if sym == "" {
		sym = defaultSymbol(a.State)
	}
	name := sym + " " + a.Name
	detail := detailSuffix(a.Detail)

	body := []string{name + detail, fitPath(shortenHome(a.Cwd), w)}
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
		lines = append(lines,
			mirrorStyle.Render(truncate(body[0], w)),
			dimStyle.Render(body[1]))
		for _, l := range body[2:] {
			lines = append(lines, dimStyle.Render(l))
		}
	default:
		head := truncate(titleStyle.Render(name), w)
		if detail != "" {
			head = truncate(titleStyle.Render(name)+dimStyle.Render(detail), w)
		}
		lines = append(lines, head, dimStyle.Render(body[1]))
		for _, l := range body[2:] {
			lines = append(lines, dimStyle.Render(l))
		}
	}
	return append(lines, "")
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

// empty fills the list area when there is nothing to show.
func (m model) empty(w int) []string {
	msg, hint := "no agents", "open an agent pane"
	if m.query() != "" {
		msg, hint = "no matches", "esc clears the filter"
		if m.editing {
			hint = "esc cancels"
		}
	}
	return []string{
		"",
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
