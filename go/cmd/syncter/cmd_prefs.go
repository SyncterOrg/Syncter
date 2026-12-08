package main

import (
	"fmt"
	"sort"

	"charm.land/lipgloss/v2"
	"github.com/spf13/cobra"
)

// prefsValueWidth is the longest value a prefs list row shows before it is
// truncated.
const prefsValueWidth = 60

var prefsCmd = &cobra.Command{
	Use:   "prefs",
	Short: "Read and change app preferences",
}

var prefsListCmd = &cobra.Command{
	Use:   "list",
	Short: "List all preferences",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		all, err := st.Preferences()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(all)
		}
		keys := make([]string, 0, len(all))
		for key := range all {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		rows := make([][]string, 0, len(keys))
		for _, key := range keys {
			rows = append(rows, []string{key, truncateRunes(all[key], prefsValueWidth)})
		}
		printTable([]string{"KEY", "VALUE"}, rows)
		return nil
	},
}

var prefsGetCmd = &cobra.Command{
	Use:   "get <key>",
	Short: "Print one preference",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		value, err := st.Preference(args[0])
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"key": args[0], "value": value})
		}
		fmt.Println(value)
		return nil
	},
}

var prefsSetCmd = &cobra.Command{
	Use:   "set <key> <value>",
	Short: "Set a preference",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := requireAppClosed(); err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		if err := st.SetPreference(args[0], args[1]); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"key": args[0], "value": args[1]})
		}
		lipgloss.Println(okStyle.Render("set " + args[0]))
		return nil
	},
}

var prefsUnsetCmd = &cobra.Command{
	Use:   "unset <key>",
	Short: "Remove a preference",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := requireAppClosed(); err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		if err := st.DeletePreference(args[0]); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"key": args[0]})
		}
		lipgloss.Println(okStyle.Render("unset " + args[0]))
		return nil
	},
}

// truncateRunes shortens s to max runes, appending an ellipsis.
func truncateRunes(s string, max int) string {
	runes := []rune(s)
	if len(runes) <= max {
		return s
	}
	return string(runes[:max-1]) + "…"
}

func init() {
	prefsCmd.AddCommand(prefsListCmd, prefsGetCmd, prefsSetCmd, prefsUnsetCmd)
}
