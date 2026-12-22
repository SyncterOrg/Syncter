package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"sort"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var callListFlag bool

var callCmd = &cobra.Command{
	Use:   "call <Method> [params]",
	Short: "Call an engine method directly",
	Long: "Call an engine method directly and print its reply. Methods that need the vault open it first. " +
		"Methods that only start work in the background are refused, because the work would stop with this command; " +
		"the message names what to use instead. A restore or copy out of a workspace backup needs --approval when the workspace asks for it.",
	Args: cobra.RangeArgs(0, 2),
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
		if instead := callRefusal(name); instead != "" {
			return fmt.Errorf("%s only starts work, which would stop when this command ends. %s", name, instead)
		}
		if err := configureEngine(); err != nil {
			return err
		}
		var s *repoSession
		if repoFlag != "" {
			if s, err = openRepo(repoFlag); err != nil {
				return err
			}
		} else if m, ok := methods[name]; ok && !m.secret && callNeedsVault(name) {
			// Without a vault file the engine answers for itself.
			if _, err := os.Stat(appdirs.VaultPath()); err == nil {
				if _, err := unlockVault(); err != nil {
					return err
				}
			}
		}
		if params, err = mergeRepoTarget(name, params, s); err != nil {
			return err
		}
		if backupID, scope := callRestoreScope(name, params); scope != "" {
			if err := checkRestoreApproval(approvals, backupID, scope, approvalRequest); err != nil {
				return err
			}
		}
		raw, err := dispatchMethod(name, params)
		if err != nil {
			return err
		}
		if name == "LocationsListStart" {
			raw = finishListing(raw)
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
	callCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
}

// callRefusal says what to use instead of a method whose work goes on after the
// call returns, or "" for every other method. Its work would end unfinished with
// this process, after a reply that says success.
func callRefusal(name string) string {
	switch name {
	case "SyncStart":
		return "Use: syncter pair run <pair>"
	case "FilesPin":
		return "Use: syncter files pin <connection-location>"
	case "AccountBrowserSignInStart":
		return "Use: syncter account sign-in --with <provider>"
	case "TransfersList":
		return ""
	case "WebDAVStart", "DriveStart", "DriveMount", "DriveStop",
		"AccountPasskeyRegisterBegin", "AccountPasskeyUnlockBegin", "AccountSignInPasskeyBegin":
		return "Use the Syncter app."
	}
	if strings.HasPrefix(name, "Transfers") {
		return "The transfer list runs in the Syncter app; change it there."
	}
	return ""
}

// callNeedsVault reports whether a method reads keys, logins or the account.
func callNeedsVault(name string) bool {
	switch name {
	case "AccountOpenVault": // opens the vault itself
		return false
	case "RcloneRegisterRemoteByLogin":
		return true
	}
	for _, prefix := range []string{"KeyStore", "Account", "Files", "Locations", "Transfers", "Drive", "VaultFinish", "VaultConfirm"} {
		if strings.HasPrefix(name, prefix) {
			return true
		}
	}
	return strings.Contains(name, "ByBackup") || strings.HasSuffix(name, "ForBackup")
}

// callRestoreScope names the backup a method takes files out of and the approval
// scope the restore commands and the app ask for, or "" when it takes none out.
func callRestoreScope(name, params string) (backupID, scope string) {
	var list []string
	var in struct {
		BackupID       string   `json:"backupId"`
		SourceBackupID string   `json:"sourceBackupId"`
		DryRun         bool     `json:"dry_run"`
		IncludePaths   []string `json:"include_paths"`
	}
	// Parameters that do not parse are refused by dispatchMethod.
	_ = json.Unmarshal([]byte(params), &list)
	_ = json.Unmarshal([]byte(params), &in)
	switch name {
	case "RcloneRestoreAdvancedByBackup":
		if in.DryRun {
			return "", ""
		}
		if strings.TrimSpace(strings.Join(in.IncludePaths, "")) != "" {
			return in.BackupID, scopeItems
		}
		return in.BackupID, scopeWholeBackup
	case "RcloneRestoreByBackup":
		if len(list) == 3 {
			return list[2], scopeWholeBackup
		}
	case "RcloneExtractFileByBackup":
		if len(list) == 3 {
			return list[2], scopeCopyOut
		}
	case "RcloneExtractFileWithProgressByBackup", "RcloneExtractSelectionByBackup":
		return in.BackupID, scopeCopyOut
	case "RcloneExportSnapshotArchiveByBackup":
		return in.BackupID, scopeBulkDownload
	case "ResticCopyByBackups":
		return in.SourceBackupID, scopeCopyOut
	}
	return "", ""
}

// finishListing reads a started listing to its end, because a later call could
// not go on with it. It returns one reply with every item.
func finishListing(raw string) string {
	data, err := parseEnvelope(raw)
	if err != nil {
		return raw
	}
	var started map[string]any
	if err := json.Unmarshal(data, &started); err != nil {
		return raw
	}
	id, _ := started["listing_id"].(string)
	items := []json.RawMessage{}
	for {
		next := engine.LocationsListNext(id)
		data, err := parseEnvelope(next)
		if err != nil {
			return next
		}
		var batch struct {
			Items []json.RawMessage `json:"items"`
			Done  bool              `json:"done"`
		}
		if err := json.Unmarshal(data, &batch); err != nil {
			return next
		}
		items = append(items, batch.Items...)
		if batch.Done {
			delete(started, "listing_id")
			started["items"], started["done"] = items, true
			return mustJSON(map[string]any{"success": true, "data": started})
		}
	}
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
