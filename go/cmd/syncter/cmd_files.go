package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/rclone/rclone/fs"
	"github.com/spf13/cobra"
)

var filesCmd = &cobra.Command{
	Use:   "files",
	Short: "Files of this computer, connections and backups: list, copy, move, delete, restore",
	Long: `The Files browser of the app: list, copy, move, rename and delete files of
this computer and of connections, restore files of backups, keep files on this
device, and find names. Locations are the IDs the app uses: local:<place>/<path>
on this computer, conn:<token>/<path> on a connection and
snap:<backup>/<snapshot-id>/<path> in a backup. "syncter files list" prints them.`,
}

var filesListCmd = &cobra.Command{
	Use:     "list [folder-location]",
	Aliases: []string{"ls"},
	Short:   "List a folder, or without one the places you can start from",
	Args:    cobra.MaximumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if len(args) == 0 {
			return listPlaces()
		}
		if err := openFiles(); err != nil {
			return err
		}
		data, err := parseEnvelope(finishListing(engine.LocationsListStart(mustJSON(map[string]any{"id": args[0], "refresh": true}))))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var out struct {
			Items []locations.Item `json:"items"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid folder listing: " + err.Error()}
		}
		rows := make([][]string, 0, len(out.Items))
		for _, it := range out.Items {
			kind, size := "file", humanBytes(uint64(max(it.Size, 0)))
			if it.IsFolder {
				kind, size = "folder", ""
			}
			rows = append(rows, []string{kind, size, it.Modified, it.Name, it.ID})
		}
		printTable([]string{"TYPE", "SIZE", "MODIFIED", "NAME", "ID"}, rows)
		return nil
	},
}

// listPlaces prints the folders of this computer, the connections and the
// backups with their Location IDs.
func listPlaces() error {
	type place struct {
		ID   string `json:"id"`
		Kind string `json:"kind"`
		Name string `json:"name"`
		Path string `json:"path,omitempty"`
	}
	st, err := openStore()
	if err != nil {
		return err
	}
	conns, err := st.Connections()
	repos, repoErr := st.Repositories()
	st.Close()
	if err = errors.Join(err, repoErr); err != nil {
		return err
	}
	data, err := parseEnvelope(engine.LocationsList())
	if err != nil {
		return err
	}
	var out struct {
		Locations []filePlace `json:"locations"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return &engineError{Code: "BAD_RESPONSE", Message: "invalid list of places: " + err.Error()}
	}
	places := []place{}
	for _, l := range out.Locations {
		if l.Kind == string(locations.KindLocal) {
			places = append(places, place{ID: l.ID, Kind: "computer", Name: filepath.Base(l.Root), Path: l.Root})
		}
	}
	for _, c := range conns {
		id := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(c.ID)}
		places = append(places, place{ID: id.Format(), Kind: "connection", Name: c.DisplayName})
	}
	for _, r := range repos {
		token, err := backupToken(r.ID)
		if err != nil {
			return err
		}
		places = append(places, place{ID: "snap:" + token, Kind: "backup", Name: r.Name})
	}
	if jsonFlag {
		return printJSON(places)
	}
	rows := make([][]string, 0, len(places))
	for _, p := range places {
		rows = append(rows, []string{p.Kind, p.Name, p.ID, p.Path})
	}
	printTable([]string{"TYPE", "NAME", "ID", "PATH"}, rows)
	return nil
}

var filesMkdirCmd = &cobra.Command{
	Use:   "mkdir <folder-location> <name>",
	Short: "Make a folder",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(engine.FilesNewFolder, map[string]string{"parent": args[0], "name": args[1]})
		if err != nil {
			return err
		}
		return printData(data)
	},
}

var filesRenameCmd = &cobra.Command{
	Use:   "rename <location> <name>",
	Short: "Give a file or folder a new name",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(engine.FilesRename, map[string]string{"id": args[0], "name": args[1]})
		if err != nil {
			return err
		}
		return printData(data)
	},
}

var filesDeleteCmd = &cobra.Command{
	Use:   "delete <location>...",
	Short: "Delete files or folders",
	Long: `Delete files or folders. Files of this computer go to the Trash. A connection
with its own trash or versions keeps the old files there. On any other connection
the files are gone for good, so the command asks first or needs --yes.`,
	Args: cobra.MinimumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := openFiles(); err != nil {
			return err
		}
		var lost []string
		for _, id := range args {
			p, err := resolvePlace(id)
			if err != nil {
				return fmt.Errorf("%s: %w", locationName(id), err)
			}
			if p.Capabilities.DeleteForever {
				lost = append(lost, strconv.Quote(locationName(id)))
			}
		}
		if len(lost) > 0 {
			if err := confirmLoss(filesYes, strings.Join(lost, ", ")+" will be deleted and can't be recovered", ""); err != nil {
				return err
			}
		}
		for _, id := range args {
			if _, err := parseEnvelope(engine.FilesDelete(mustJSON(map[string]string{"id": id}))); err != nil {
				return fmt.Errorf("%s: %w", locationName(id), err)
			}
			if !jsonFlag {
				fmt.Println("deleted " + locationName(id))
			}
		}
		if jsonFlag {
			return printJSON(map[string]any{"deleted": args})
		}
		return nil
	},
}

var filesFolderCmd = &cobra.Command{
	Use:   "folder",
	Short: "Folders of this computer that Files offers beside the usual ones",
}

var filesFolderAddCmd = &cobra.Command{
	Use:   "add <path>",
	Short: "Offer a folder of this computer in Files",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		dir, err := filepath.Abs(args[0])
		if err != nil {
			return err
		}
		data, err := callFiles(engine.LocationsAddLocal, map[string]string{"path": dir})
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var p filePlace
		if err := json.Unmarshal(data, &p); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid folder: " + err.Error()}
		}
		fmt.Println("added " + p.ID)
		return nil
	},
}

var filesFolderRemoveCmd = &cobra.Command{
	Use:   "remove <location>",
	Short: "Stop offering a folder you added; the folder itself stays",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if _, err := callFiles(engine.LocationsRemoveLocal, map[string]string{"id": args[0]}); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"removed": args[0]})
		}
		fmt.Println("removed " + args[0] + " from the list")
		return nil
	},
}

var filesPinLimitCmd = &cobra.Command{
	Use:   "pin-limit <size|off>",
	Short: "Limit the space that files kept on this device take, for example 20G",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		var limit fs.SizeSuffix // stays 0, no limit, for "off"
		if args[0] != "off" {
			if err := limit.Set(args[0]); err != nil || limit <= 0 {
				return fmt.Errorf("give a size such as 500M or 20G, or off, not %q", args[0])
			}
		}
		data, err := callFiles(engine.FilesSetPinLimit, map[string]int64{"limit_bytes": int64(limit)})
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		if limit == 0 {
			fmt.Println("no limit")
			return nil
		}
		fmt.Println("limit " + humanBytes(uint64(limit)))
		return nil
	},
}

// callFiles opens the vault, which holds the logins and backup keys the call
// needs, and runs one Files export with body.
func callFiles(fn func(string) string, body any) (json.RawMessage, error) {
	if err := openFiles(); err != nil {
		return nil, err
	}
	return parseEnvelope(fn(mustJSON(body)))
}

var filesVersionsCmd = &cobra.Command{
	Use:   "versions <snap-location>",
	Short: "List every backup snapshot in which an item exists, newest first",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(engine.FilesVersions, map[string]string{"id": args[0]})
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
	Long: `Keep a connection file or folder on this device. The command only records the
item: the copy is made while the Syncter app or "syncter daemon" runs. See
"syncter files pins" for how far it is.`,
	Args: cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(engine.FilesPin, map[string]string{"id": args[0]})
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var out struct {
			Pin filesPin `json:"pin"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid pin: " + err.Error()}
		}
		if out.Pin.State == "pinned" {
			fmt.Printf("already on this device: %s\n", out.Pin.Location)
			return nil
		}
		fmt.Printf("recorded: %s (%s)\n", out.Pin.Location, humanBytes(uint64(out.Pin.Bytes)))
		fmt.Println("The copy is made while the Syncter app or \"syncter daemon\" runs.")
		return nil
	},
}

// filesPin is one item kept on this device.
type filesPin struct {
	Location string `json:"location"`
	Kind     string `json:"kind"`
	State    string `json:"state"`
	Bytes    int64  `json:"bytes"`
}

var filesUnpinCmd = &cobra.Command{
	Use:   "unpin <connection-location|pin-id>",
	Short: "Stop keeping a file or folder on this device and remove the copy",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		body, _ := json.Marshal(map[string]string{"id": args[0]})
		data, err := parseEnvelope(engine.FilesUnpin(string(body)))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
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
			Pins []filesPin `json:"pins"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid pin list: " + err.Error()}
		}
		rows := make([][]string, 0, len(out.Pins))
		for _, p := range out.Pins {
			rows = append(rows, []string{p.State, p.Kind, humanBytes(uint64(p.Bytes)), p.Location})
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

var filesIndexListCmd = &cobra.Command{
	Use:     "list",
	Aliases: []string{"ls"},
	Short:   "List the places that have the name index on",
	Args:    cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(func(string) string { return engine.FilesIndexPlaces() }, nil)
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var out struct {
			Places []struct {
				Place string `json:"place"`
			} `json:"places"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid list of places: " + err.Error()}
		}
		for _, p := range out.Places {
			fmt.Println(p.Place)
		}
		return nil
	},
}

var filesIndexOnCmd = &cobra.Command{
	Use:   "on <place>",
	Short: "Turn the name index on and build it",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(engine.FilesIndexOn, map[string]string{"id": args[0]})
		if err != nil {
			return err
		}
		return printData(data)
	},
}

var filesIndexOffCmd = &cobra.Command{
	Use:   "off <place>",
	Short: "Turn the name index off and remove its names",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		body, _ := json.Marshal(map[string]string{"id": args[0]})
		data, err := parseEnvelope(engine.FilesIndexOff(string(body)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

var filesIndexRebuildCmd = &cobra.Command{
	Use:   "rebuild <place>",
	Short: "Build the name index again",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		data, err := callFiles(engine.FilesIndexRebuild, map[string]string{"id": args[0]})
		if err != nil {
			return err
		}
		return printData(data)
	},
}

func init() {
	filesDeleteCmd.Flags().BoolVar(&filesYes, "yes", false, "delete files that can't be recovered without asking")
	filesFolderCmd.AddCommand(filesFolderAddCmd, filesFolderRemoveCmd)
	filesIndexCmd.AddCommand(filesIndexListCmd, filesIndexOnCmd, filesIndexOffCmd, filesIndexRebuildCmd)
	filesCmd.AddCommand(filesListCmd, filesMkdirCmd, filesRenameCmd, filesDeleteCmd, filesFolderCmd,
		filesVersionsCmd, filesPinCmd, filesUnpinCmd, filesPinsCmd, filesPinLimitCmd, filesSearchCmd, filesIndexCmd)
}
