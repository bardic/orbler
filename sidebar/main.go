// Command orbler-sidebar is the interactive agent sidebar for orbler.
//
// It reads the pane options the orbler watcher maintains and lets you move
// through the agents, filter them, and jump to one. Run it in a narrow
// full-height pane; scripts/pi_sidebar_toggle.sh opens it.
package main

import (
	"fmt"
	"os"

	tea "charm.land/bubbletea/v2"
)

func main() {
	m := newModel(refreshInterval())
	final, err := tea.NewProgram(m).Run()
	// Run returns the last model: take the tab marker back off on the way
	// out, however the program ended.
	if fm, ok := final.(model); ok {
		fm.clearTint()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "orbler-sidebar:", err)
		os.Exit(1)
	}
}
