package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"

	"charm.land/bubbles/v2/progress"
	"charm.land/lipgloss/v2"
	"charm.land/lipgloss/v2/table"
	"golang.org/x/term"
)

// Styles shared by every command. lipgloss adapts them to the terminal.
var (
	headerStyle = lipgloss.NewStyle().Bold(true).Foreground(lipgloss.Color("#7D56F4"))
	dimStyle    = lipgloss.NewStyle().Foreground(lipgloss.Color("#626262"))
	errorStyle  = lipgloss.NewStyle().Bold(true).Foreground(lipgloss.Color("#FF5F87"))
	okStyle     = lipgloss.NewStyle().Foreground(lipgloss.Color("#04B575"))
)

func stdoutIsTTY() bool { return term.IsTerminal(int(os.Stdout.Fd())) }
func stderrIsTTY() bool { return term.IsTerminal(int(os.Stderr.Fd())) }
func stdinIsTTY() bool  { return term.IsTerminal(int(os.Stdin.Fd())) }

// printJSON writes v to stdout as indented JSON.
func printJSON(v any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	return enc.Encode(v)
}

// printTable renders a table on stdout: a lipgloss table on a terminal, plain
// tab-separated lines otherwise so scripts can parse it.
func printTable(headers []string, rows [][]string) {
	if stdoutIsTTY() {
		t := table.New().
			Border(lipgloss.RoundedBorder()).
			BorderStyle(dimStyle).
			Headers(headers...).
			Rows(rows...).
			StyleFunc(func(row, col int) lipgloss.Style {
				if row == table.HeaderRow {
					return headerStyle
				}
				return lipgloss.Style{}
			})
		lipgloss.Println(t.Render())
		return
	}
	fmt.Println(strings.Join(headers, "\t"))
	for _, row := range rows {
		fmt.Println(strings.Join(row, "\t"))
	}
}

// printKV writes aligned "key  value" lines; keys are styled on a terminal.
func printKV(pairs [][2]string) {
	width := 0
	for _, p := range pairs {
		if w := len(p[0]); w > width {
			width = w
		}
	}
	tty := stdoutIsTTY()
	for _, p := range pairs {
		key := fmt.Sprintf("%-*s", width, p[0])
		if tty {
			key = headerStyle.Render(key)
		}
		fmt.Printf("%s  %s\n", key, p[1])
	}
}

// progressLine redraws one progress bar on stderr. It stays silent when
// stderr is not a terminal or --json asked for machine output only.
type progressLine struct {
	bar progress.Model
	on  bool
}

func newProgressLine() *progressLine {
	return &progressLine{
		bar: progress.New(progress.WithDefaultBlend(), progress.WithWidth(36)),
		on:  stderrIsTTY() && !jsonFlag,
	}
}

func (p *progressLine) Update(fraction float64, label string) {
	if !p.on {
		return
	}
	if fraction < 0 {
		fraction = 0
	}
	if fraction > 1 {
		fraction = 1
	}
	fmt.Fprintf(os.Stderr, "\r%s %s\x1b[K", p.bar.ViewAs(fraction), label)
}

func (p *progressLine) Done() {
	if !p.on {
		return
	}
	fmt.Fprint(os.Stderr, "\r\x1b[K")
}

// humanBytes formats n as B, KiB, MiB, GiB or TiB with one decimal.
func humanBytes(n uint64) string {
	const unit = 1024
	if n < unit {
		return fmt.Sprintf("%d B", n)
	}
	div, exp := uint64(unit), 0
	for m := n / unit; m >= unit; m /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %ciB", float64(n)/float64(div), "KMGTPE"[exp])
}

// shortID returns the first 8 characters of id, or the whole id when shorter.
func shortID(id string) string {
	if len(id) <= 8 {
		return id
	}
	return id[:8]
}

func yesNo(v bool) string {
	if v {
		return "yes"
	}
	return "no"
}
