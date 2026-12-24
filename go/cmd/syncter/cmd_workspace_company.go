package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

// runWorkspaceStorageAdd stores a storage login in a workspace. The login is a
// JSON object of text values on stdin (the rclone config of the remote), so a
// secret never goes in a flag or an argument. The login of another server or
// person under this name is replaced only with reconnect, after a question.
func runWorkspaceStorageAdd(workspaceID, remote string, reconnect, yes bool, stdin io.Reader, out io.Writer) error {
	if reconnect {
		saved, err := savedLogin(remote)
		if err != nil {
			return err
		}
		if saved != "" {
			if err := confirmLoss(yes, "the storage login "+remote+" is replaced for every member and every backup that uses it", ""); err != nil {
				return err
			}
		}
	}
	raw, err := io.ReadAll(io.LimitReader(stdin, 1<<20))
	if err != nil {
		return err
	}
	var cfg map[string]string
	if err := json.Unmarshal(raw, &cfg); err != nil || len(cfg) == 0 {
		return errors.New("the login must be a JSON object of text values on stdin")
	}
	data, err := parseEnvelope(engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName":  remote,
		"config":      cfg,
		"workspaceId": workspaceID,
		"reconnect":   reconnect,
	})))
	var ee *engineError
	if errors.As(err, &ee) && ee.Code == "LOGIN_EXISTS" {
		return fmt.Errorf("the storage login %s already signs in somewhere else; use another name, or --reconnect to replace it", remote)
	}
	if err != nil {
		return err
	}
	var res struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(data, &res); err != nil {
		return err
	}
	return writeRows(out, map[string]any{"token": res.Token}, []string{res.Token})
}

// runWorkspaceStorageList lists the storage connections the workspace's backups
// use. A login no backup uses is not listed.
func runWorkspaceStorageList(workspaceID string, out io.Writer) error {
	data, err := parseEnvelope(engine.KeyStoreBackupsList("{}"))
	if err != nil {
		return err
	}
	var res struct {
		Backups []struct {
			Name        string `json:"name"`
			Storage     string `json:"storage"`
			StorageType string `json:"storageType"`
			StorageName string `json:"storageName"`
			WorkspaceID string `json:"workspaceId"`
		} `json:"backups"`
	}
	if err := json.Unmarshal(data, &res); err != nil {
		return err
	}
	type connection struct {
		Token   string `json:"token"`
		Type    string `json:"type"`
		Name    string `json:"name"`
		Backups int    `json:"backups"`
	}
	var list []connection
	index := map[string]int{}
	for _, b := range res.Backups {
		if b.WorkspaceID != workspaceID || b.Storage == "" {
			continue
		}
		i, ok := index[b.Storage]
		if !ok {
			i = len(list)
			index[b.Storage] = i
			list = append(list, connection{Token: b.Storage, Type: b.StorageType, Name: b.StorageName})
		}
		list[i].Backups++
	}
	rows := make([]string, 0, len(list))
	for _, c := range list {
		rows = append(rows, fmt.Sprintf("%s  %-12s %-24s backups %d", c.Token, c.Type, c.Name, c.Backups))
	}
	return writeRows(out, map[string]any{"storage": list}, rows)
}

// runWorkspaceStorageRemove removes a storage login that no backup uses.
func runWorkspaceStorageRemove(token string, yes bool, out io.Writer) error {
	if err := confirmLoss(yes, "the storage login "+token+" is removed for every member", ""); err != nil {
		return err
	}
	if _, err := parseEnvelope(engine.KeyStoreForgetLogin(mustJSON(map[string]any{"token": token}))); err != nil {
		return err
	}
	return writeRows(out, map[string]any{"removed": token}, []string{"removed " + token})
}

// readSSOSecret reads the client secret on a terminal without echo, or the
// first line of stdin when stdin is not a terminal.
func readSSOSecret(stdin io.Reader) (string, error) {
	if stdinIsTTY() {
		return readTerminalSecret("Client secret: ")
	}
	line, err := bufio.NewReader(stdin).ReadString('\n')
	if err != nil && !errors.Is(err, io.EOF) {
		return "", err
	}
	secret := strings.TrimRight(line, "\r\n")
	if secret == "" {
		return "", errors.New("the client secret is empty; use --keep-secret to keep the stored one")
	}
	return secret, nil
}

// writeSSO prints a company sign-in set-up. The secret is never shown; only
// whether one is stored.
func writeSSO(out io.Writer, sso *account.WorkspaceSSO) error {
	if sso == nil {
		return writeRows(out, map[string]any{"sso": nil}, []string{"Company sign-in is not set up."})
	}
	rows := []string{
		"issuer          " + sso.Issuer,
		"client id       " + sso.ClientID,
		fmt.Sprintf("client secret   %s", map[bool]string{true: "stored", false: "not set"}[sso.ClientSecretSet]),
		fmt.Sprintf("require sign-in %t", sso.RequireSignIn),
		"redirect uri    " + sso.RedirectURI,
	}
	return writeRows(out, map[string]any{"sso": sso}, rows)
}

// writeDomain prints a claimed domain with the TXT record to publish.
func writeDomain(out io.Writer, d account.WorkspaceDomain) error {
	rows := []string{
		"domain     " + d.Domain,
		fmt.Sprintf("verified   %t", d.Verified),
		"TXT name   " + d.DNSName,
		"TXT value  " + d.DNSValue,
	}
	return writeRows(out, d, rows)
}

func runWorkspaceSSORemove(c workspaceClient, id string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, false, func(name string) (string, error) {
		return "members of " + name + " can no longer sign in with company sign-in", nil
	}); err != nil {
		return err
	}
	if err := c.WorkspaceSSODelete(id); err != nil {
		return err
	}
	return writeRows(out, map[string]bool{"success": true}, []string{"Company sign-in removed."})
}

func runWorkspaceDomainRemove(c workspaceClient, id, domain string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, false, func(name string) (string, error) {
		return name + " gives up " + domain + ", and people with that email domain can no longer use its company sign-in", nil
	}); err != nil {
		return err
	}
	if err := c.WorkspaceDomainRemove(id, domain); err != nil {
		return err
	}
	return writeRows(out, map[string]bool{"success": true}, []string{"Domain removed."})
}

func init() {
	var yesFlag, reconnectFlag bool
	storage := &cobra.Command{Use: "storage", Short: "Storage logins a workspace's backups use", Args: cobra.NoArgs}
	storageAdd := &cobra.Command{
		Use:   "add <id> <remote-name>",
		Short: "Add a storage login to a workspace from a JSON object on stdin",
		Long: `Reads the login as a JSON object of text values on stdin: the rclone config of
the remote, for example {"type":"s3","access_key_id":"...","secret_access_key":"..."}.
A secret is never read from a flag. The login goes to the workspace's bundle, for
every member's device. Needs the role's permission to create backups.
The type is s3, b2, drive, onedrive, dropbox, sftp, smb or webdav. A field that runs a
program or uses files or sign-ins of the device (such as ssh, bearer_token_command or
env_auth) is refused, because it would act on every member's device.
Write a password as you would type it, not in rclone's hidden form.
With --reconnect the login replaces the one that has this name. The backups
that use it then sign in with the new login, so give it the same storage.`,
		Args: cobra.ExactArgs(2),
		RunE: func(cmd *cobra.Command, a []string) error {
			if _, err := unlockVault(); err != nil {
				return err
			}
			return runWorkspaceStorageAdd(a[0], a[1], reconnectFlag, yesFlag, os.Stdin, os.Stdout)
		},
	}
	storageList := &cobra.Command{
		Use:   "list <id>",
		Short: "List the storage connections a workspace's backups use",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			if _, err := unlockVault(); err != nil {
				return err
			}
			return runWorkspaceStorageList(a[0], os.Stdout)
		},
	}
	storageRemove := &cobra.Command{
		Use:   "remove <token>",
		Short: "Remove a storage login that no backup uses",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			if _, err := unlockVault(); err != nil {
				return err
			}
			return runWorkspaceStorageRemove(a[0], yesFlag, os.Stdout)
		},
	}
	storageAdd.Flags().BoolVar(&reconnectFlag, "reconnect", false, "replace the login that has this name")
	storage.AddCommand(storageAdd, storageList, storageRemove)

	sso := &cobra.Command{Use: "sso", Short: "Company sign-in set-up of a workspace", Args: cobra.NoArgs}
	ssoShow := &cobra.Command{
		Use:   "show <id>",
		Short: "Show the company sign-in set-up",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				sso, err := c.WorkspaceSSOGet(a[0])
				if err != nil {
					return err
				}
				return writeSSO(os.Stdout, sso)
			})
		},
	}
	var issuer, clientID string
	var requireSignIn, keepSecret bool
	ssoSet := &cobra.Command{
		Use:   "set <id>",
		Short: "Save the company sign-in set-up",
		Long: `Saves the issuer and client id. The client secret is read from the terminal, or
from the first line of stdin when stdin is not a terminal. Use --keep-secret to
keep the stored secret when it did not change.`,
		Args: cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			secret := ""
			if !keepSecret {
				var err error
				if secret, err = readSSOSecret(os.Stdin); err != nil {
					return err
				}
			}
			return workspaceRun(func(c workspaceClient) error {
				saved, err := c.WorkspaceSSOSave(a[0], issuer, clientID, secret, requireSignIn)
				if err != nil {
					return err
				}
				return writeSSO(os.Stdout, &saved)
			})
		},
	}
	ssoSet.Flags().StringVar(&issuer, "issuer", "", "the provider's https issuer address")
	ssoSet.Flags().StringVar(&clientID, "client-id", "", "the client id the provider gave")
	ssoSet.Flags().BoolVar(&requireSignIn, "require-sign-in", false, "members on verified domains must sign in with company sign-in")
	ssoSet.Flags().BoolVar(&keepSecret, "keep-secret", false, "keep the stored client secret; do not read a new one")
	_ = ssoSet.MarkFlagRequired("issuer")
	_ = ssoSet.MarkFlagRequired("client-id")
	ssoRemove := &cobra.Command{
		Use:   "remove <id>",
		Short: "Turn company sign-in off for a workspace",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				return runWorkspaceSSORemove(c, a[0], yesFlag, os.Stdout)
			})
		},
	}
	sso.AddCommand(ssoShow, ssoSet, ssoRemove)

	domain := &cobra.Command{Use: "domain", Short: "Email domains a workspace claims for company sign-in", Args: cobra.NoArgs}
	domainAdd := &cobra.Command{
		Use:   "add <id> <domain>",
		Short: "Claim a domain and print the TXT record to publish",
		Args:  cobra.ExactArgs(2),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				d, err := c.WorkspaceDomainAdd(a[0], a[1])
				if err != nil {
					return err
				}
				return writeDomain(os.Stdout, d)
			})
		},
	}
	domainVerify := &cobra.Command{
		Use:   "verify <id> <domain>",
		Short: "Check the TXT record of a claimed domain",
		Args:  cobra.ExactArgs(2),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				d, err := c.WorkspaceDomainVerify(a[0], a[1])
				if err != nil {
					return err
				}
				return writeDomain(os.Stdout, d)
			})
		},
	}
	domainRemove := &cobra.Command{
		Use:   "remove <id> <domain>",
		Short: "Give up a claimed domain",
		Args:  cobra.ExactArgs(2),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				return runWorkspaceDomainRemove(c, a[0], a[1], yesFlag, os.Stdout)
			})
		},
	}
	domainList := &cobra.Command{
		Use:   "list <id>",
		Short: "List the claimed domains",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				list, err := c.WorkspaceDomains(a[0])
				if err != nil {
					return err
				}
				rows := make([]string, 0, len(list))
				for _, d := range list {
					rows = append(rows, fmt.Sprintf("%-32s verified %t", d.Domain, d.Verified))
				}
				return writeRows(os.Stdout, map[string]any{"domains": list}, rows)
			})
		},
	}
	domain.AddCommand(domainAdd, domainVerify, domainRemove, domainList)

	for _, asks := range []*cobra.Command{storageAdd, storageRemove, ssoRemove, domainRemove} {
		asks.Flags().BoolVar(&yesFlag, "yes", false, "do it without asking")
	}
	workspaceCmd.AddCommand(storage, sso, domain)
}
