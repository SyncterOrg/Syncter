package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"sort"
	"strings"

	"github.com/spf13/cobra"
)

var callListFlag bool

var callCmd = &cobra.Command{
	Use:   "call <Method> [params]",
	Short: "Call an engine method directly",
	Args:  cobra.RangeArgs(0, 2),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		if callListFlag {
			names := make([]string, 0, len(methods))
			for name := range methods {
				names = append(names, name)
			}
			sort.Strings(names)
			for _, name := range names {
				fmt.Println(name)
			}
			return nil
		}
		if len(args) == 0 {
			return fmt.Errorf("method name required (see: syncter call --list)")
		}
		name := args[0]
		rawParams := ""
		if len(args) == 2 {
			rawParams = args[1]
		}
		params, err := readCallParams(rawParams)
		if err != nil {
			return err
		}
		if err := configureEngine(); err != nil {
			return err
		}
		var s *repoSession
		if repoFlag != "" {
			if s, err = openRepo(repoFlag); err != nil {
				return err
			}
		}
		if params, err = mergeRepoTarget(name, params, s); err != nil {
			return err
		}
		raw, err := dispatchMethod(name, params)
		if err != nil {
			return err
		}
		printEnvelope(raw)
		// RcloneGetSyncProgress returns a bare object: only an explicit failure is an error.
		var status struct {
			Success *bool `json:"success"`
		}
		if json.Unmarshal([]byte(raw), &status) == nil && status.Success != nil && !*status.Success {
			_, err := parseEnvelope(raw)
			return err
		}
		return nil
	},
}

func init() {
	callCmd.Flags().BoolVar(&callListFlag, "list", false, "print all method names and exit")
}

// readCallParams resolves the params argument: "" stays empty, "-" reads
// stdin, "@file" reads the file, anything else is the JSON itself.
func readCallParams(raw string) (string, error) {
	switch {
	case raw == "":
		return "", nil
	case raw == "-":
		b, err := io.ReadAll(os.Stdin)
		if err != nil {
			return "", fmt.Errorf("read params from stdin: %w", err)
		}
		return string(b), nil
	case strings.HasPrefix(raw, "@"):
		b, err := os.ReadFile(raw[1:])
		if err != nil {
			return "", fmt.Errorf("read params file: %w", err)
		}
		return string(b), nil
	default:
		return raw, nil
	}
}

// printEnvelope writes the raw engine envelope to stdout, pretty-printed on
// a terminal.
func printEnvelope(raw string) {
	if stdoutIsTTY() {
		var buf bytes.Buffer
		if err := json.Indent(&buf, []byte(raw), "", "  "); err == nil {
			fmt.Println(buf.String())
			return
		}
	}
	fmt.Println(raw)
}
