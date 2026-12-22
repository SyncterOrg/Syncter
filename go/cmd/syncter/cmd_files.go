package main

import (
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var filesCmd = &cobra.Command{
	Use:   "files",
	Short: "Backup versions, files kept on this device, and the name index",
	Long: `Backup versions, files kept on this device and the opt-in name index of
the Files browser. Locations are the IDs the app uses: a connection path is
conn:<token>/<path>, a backup item is snap:<repo>/<snapshot>/<path>.`,
}

var filesVersionsCmd = &cobra.Command{
	Use:   "versions <snap-location>",
	Short: "List every backup snapshot in which an item exists, newest first",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		body, _ := json.Marshal(map[string]string{"id": args[0]})
		data, err := parseEnvelope(engine.FilesVersions(string(body)))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var out struct {
			Versions []struct {
				Snapshot string `json:"snapshot"`
				Time     string `json:"time"`
				IsFolder bool   `json:"is_folder"`
				Size     int64  `json:"size"`
				ID       string `json:"id"`
			} `json:"versions"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid version list: " + err.Error()}
		}
		rows := make([][]string, 0, len(out.Versions))
		for _, v := range out.Versions {
			kind, size := "file", humanBytes(uint64(v.Size))
			if v.IsFolder {
				kind, size = "folder", ""
			}
			rows = append(rows, []string{v.Time, shortID(v.Snapshot), kind, size, v.ID})
		}
		printTable([]string{"TIME", "SNAPSHOT", "TYPE", "SIZE", "ID"}, rows)
		return nil
	},
}

var filesPinCmd = &cobra.Command{
	Use:   "pin <connection-location>",
	Short: "Keep a connection file or folder on this device",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		body, _ := json.Marshal(map[string]string{"id": args[0]})
		data, err := parseEnvelope(engine.FilesPin(string(body)))
		if err != nil {
			return err
		}
		return printJSON(data)
	},
}

var filesUnpinCmd = &cobra.Command{
	Use:   "unpin <connection-location>",
	Short: "Stop keeping a file or folder on this device and remove the copy",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		body, _ := json.Marshal(map[string]string{"id": args[0]})
		_, err := parseEnvelope(engine.FilesUnpin(string(body)))
		if err != nil {
			return err
		}
		fmt.Println("unpinned")
		return nil
	},
}

var filesPinsCmd = &cobra.Command{
	Use:   "pins",
	Short: "List the files and folders kept on this device",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := parseEnvelope(engine.FilesPins())
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var out struct {
			Pins []struct {
				Location string `json:"location"`
				Kind     string `json:"kind"`
				State    string `json:"state"`
				EstBytes int64  `json:"est_bytes"`
			} `json:"pins"`
			UsedBytes  int64 `json:"used_bytes"`
			LimitBytes int64 `json:"limit_bytes"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid pin list: " + err.Error()}
		}
		rows := make([][]string, 0, len(out.Pins))
		for _, p := range out.Pins {
			rows = append(rows, []string{p.State, p.Kind, humanBytes(uint64(p.EstBytes)), p.Location})
		}
		printTable([]string{"STATE", "KIND", "SIZE", "LOCATION"}, rows)
		return nil
	},
}

var filesSearchCmd = &cobra.Command{
	Use:   "search <name>",
	Short: "Find names in the places that have the name index on",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		body, _ := json.Marshal(map[string]any{"query": args[0]})
		data, err := parseEnvelope(engine.FilesSearch(string(body)))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var out struct {
			Results []struct {
				ID       string `json:"id"`
				Name     string `json:"name"`
				IsFolder bool   `json:"is_folder"`
			} `json:"results"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid search result: " + err.Error()}
		}
		rows := make([][]string, 0, len(out.Results))
		for _, r := range out.Results {
			kind := "file"
			if r.IsFolder {
				kind = "folder"
			}
			rows = append(rows, []string{kind, r.Name, r.ID})
		}
		printTable([]string{"TYPE", "NAME", "ID"}, rows)
		return nil
	},
}

var filesIndexCmd = &cobra.Command{
	Use:   "index",
	Short: "Turn the name index on or off for a connection or backup repository, or rebuild it",
}

var filesIndexOnCmd = &cobra.Command{
	Use:   "on <place>",
	Short: "Turn the name index on and build it",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return runFilesIndex(engine.FilesIndexOn, args[0])
	},
}

var filesIndexOffCmd = &cobra.Command{
	Use:   "off <place>",
	Short: "Turn the name index off and remove its names",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return runFilesIndex(engine.FilesIndexOff, args[0])
	},
}

var filesIndexRebuildCmd = &cobra.Command{
	Use:   "rebuild <place>",
	Short: "Build the name index again",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return runFilesIndex(engine.FilesIndexRebuild, args[0])
	},
}

// runFilesIndex sends a place to one index export and prints its answer.
func runFilesIndex(fn func(string) string, place string) error {
	body, _ := json.Marshal(map[string]string{"id": place})
	data, err := parseEnvelope(fn(string(body)))
	if err != nil {
		return err
	}
	return printJSON(data)
}

func init() {
	filesIndexCmd.AddCommand(filesIndexOnCmd, filesIndexOffCmd, filesIndexRebuildCmd)
	filesCmd.AddCommand(filesVersionsCmd, filesPinCmd, filesUnpinCmd, filesPinsCmd, filesSearchCmd, filesIndexCmd)
}
