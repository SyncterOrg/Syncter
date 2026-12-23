package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"slices"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/logins"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/google/uuid"
	"github.com/spf13/cobra"
)

var connectionCmd = &cobra.Command{
	Use:   "connection",
	Short: "Cloud and server storage that backups, sync pairs and Files use",
}

var connectionListCmd = &cobra.Command{
	Use:     "list",
	Aliases: []string{"ls"},
	Short:   "List cloud connections",
	Args:    cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		conns, err := st.Connections()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(conns)
		}
		rows := make([][]string, 0, len(conns))
		for _, c := range conns {
			rows = append(rows, []string{
				c.ID,
				c.DisplayName,
				c.Provider,
				formatMillis(c.CreatedAt),
				formatMillis(c.UpdatedAt),
			})
		}
		printTable([]string{"ID", "NAME", "PROVIDER", "CREATED", "UPDATED"}, rows)
		return nil
	},
}

// formatMillis formats a Unix millisecond timestamp; 0 means unset.
func formatMillis(ms int64) string {
	if ms == 0 {
		return "-"
	}
	return time.UnixMilli(ms).Format("2006-01-02 15:04")
}

// storageField is one field of a storage login, with its question on a terminal.
type storageField struct {
	key, label string
	secret     bool
	optional   bool
	instead    string // asked only when this other field is empty
}

// storageType is a kind of storage with a typed login, as the app offers it.
// The keys are rclone's. fixed fields are filled in when they are missing.
type storageType struct {
	provider, name string
	fields         []storageField
	fixed          map[string]string
}

var storageTypes = []storageType{
	{"s3", "S3", []storageField{
		{key: "endpoint", label: "Endpoint URL"},
		{key: "region", label: "Region (can be empty)", optional: true},
		{key: "access_key_id", label: "Access key"},
		{key: "secret_access_key", label: "Secret key", secret: true},
	}, map[string]string{"type": "s3", "provider": "Other", "force_path_style": "true"}},
	{"cloudflare", "Cloudflare R2", []storageField{
		{key: "endpoint", label: "Account endpoint URL"},
		{key: "access_key_id", label: "Access key"},
		{key: "secret_access_key", label: "Secret key", secret: true},
	}, map[string]string{"type": "s3", "provider": "Cloudflare", "region": "auto", "no_check_bucket": "true"}},
	{"b2", "Backblaze B2", []storageField{
		{key: "account", label: "Application key ID"},
		{key: "key", label: "Application key", secret: true},
	}, map[string]string{"type": "b2"}},
	{"sftp", "SFTP", []storageField{
		{key: "host", label: "Host"},
		{key: "port", label: "Port (22 when empty)", optional: true},
		{key: "user", label: "Username"},
		{key: "pass", label: "Password (empty to use a key file)", secret: true, optional: true},
		{key: "key_file", label: "Path of the private key file", instead: "pass"},
		{key: "key_file_pass", label: "Passphrase of the key file (can be empty)", secret: true, optional: true, instead: "pass"},
	}, map[string]string{"type": "sftp", "shell_type": "none", "disable_hashcheck": "true"}},
	{"smb", "SMB", []storageField{
		{key: "host", label: "Host"},
		{key: "port", label: "Port (445 when empty)", optional: true},
		{key: "domain", label: "Domain (can be empty)", optional: true},
		{key: "user", label: "Username"},
		{key: "pass", label: "Password", secret: true},
	}, map[string]string{"type": "smb"}},
	{"webdav", "WebDAV", []storageField{
		{key: "url", label: "URL"},
		{key: "user", label: "Username (can be empty)", optional: true},
		{key: "pass", label: "Password (can be empty)", secret: true, optional: true},
	}, map[string]string{"type": "webdav", "vendor": "other"}},
}

// cloudNames are the storages that sign in in the browser.
var cloudNames = map[string]string{"google": "Google Drive", "onedrive": "Microsoft OneDrive", "dropbox": "Dropbox"}

func storageTypeNames() string {
	names := make([]string, 0, len(storageTypes))
	for _, t := range storageTypes {
		names = append(names, t.provider)
	}
	return strings.Join(names, ", ")
}

func findStorageType(provider string) (storageType, error) {
	i := slices.IndexFunc(storageTypes, func(t storageType) bool { return t.provider == provider })
	if i < 0 {
		return storageType{}, fmt.Errorf("unknown storage type %q; use %s, or --with google, onedrive or dropbox", provider, storageTypeNames())
	}
	return storageTypes[i], nil
}

// providerOf names the app's provider for a login, from its rclone type.
func providerOf(cfg map[string]string) string {
	switch {
	case cfg["type"] == "s3" && cfg["provider"] == "Cloudflare":
		return "cloudflare"
	case cfg["type"] == "drive":
		return "google"
	}
	return cfg["type"]
}

// complete fills in the fixed fields of a typed login and checks the others.
func (t storageType) complete(cfg map[string]string) error {
	for key, value := range t.fixed {
		if cfg[key] == "" {
			cfg[key] = value
		}
	}
	// Amazon's own service needs no endpoint.
	amazon := cfg["provider"] == "AWS"
	if amazon && cfg["endpoint"] == "" {
		delete(cfg, "force_path_style")
	}
	for _, f := range t.fields {
		if cfg[f.key] == "" && !f.optional && (f.instead == "" || cfg[f.instead] == "") && !(amazon && f.key == "endpoint") {
			return fmt.Errorf("the login needs %q", f.key)
		}
	}
	return t.checkAddress(cfg)
}

// checkAddress checks the web address of a login, when it has one.
func (t storageType) checkAddress(cfg map[string]string) error {
	for _, key := range []string{"endpoint", "url"} {
		if cfg[key] == "" {
			continue
		}
		u, err := url.Parse(cfg[key])
		if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
			return fmt.Errorf("%q must be an http or https address", key)
		}
		if t.provider == "cloudflare" {
			// A bucket's own page shows the endpoint with the bucket name behind it.
			cfg[key] = u.Scheme + "://" + u.Host
		}
	}
	return nil
}

// displayName names a new connection as the app does.
func (t storageType) displayName(cfg map[string]string) string {
	place := cfg["host"]
	if t.provider == "s3" || t.provider == "webdav" {
		if u, err := url.Parse(cfg["endpoint"] + cfg["url"]); err == nil {
			place = u.Host
		}
	}
	if place == "" {
		return t.name
	}
	return t.name + " — " + place
}

// ask asks for the fields of a login on the terminal, secrets without echo. With
// old, an empty answer keeps what the login has, and only the changes return.
func (t storageType) ask(old map[string]string) (map[string]string, error) {
	cfg := map[string]string{}
	for _, f := range t.fields {
		if f.instead != "" && cfg[f.instead] != "" {
			if old != nil {
				cfg[f.key] = "" // the new value takes the place of this one
			}
			continue
		}
		label := f.label
		if old[f.key] != "" {
			label += " [" + old[f.key] + "]"
		} else if old != nil {
			label += " [keep]"
		}
		read := askLine
		if f.secret {
			read = askSecret
		}
		value, err := read(label + ": ")
		if err != nil {
			return nil, err
		}
		if !f.secret {
			value = strings.TrimSpace(value)
		}
		if value != "" {
			cfg[f.key] = value
		}
	}
	return cfg, nil
}

// askSecret is readTerminalSecret. Tests replace it.
var askSecret = readTerminalSecret

// readLoginJSON reads a storage login as a JSON object of text values, from a
// file or from stdin.
func readLoginJSON(file string) (map[string]string, error) {
	in := io.Reader(os.Stdin)
	if file != "" {
		f, err := os.Open(file)
		if err != nil {
			return nil, err
		}
		defer f.Close()
		in = f
	}
	var cfg map[string]string
	if err := json.NewDecoder(io.LimitReader(in, 1<<20)).Decode(&cfg); err != nil || len(cfg) == 0 {
		return nil, errors.New("the login must be a JSON object of text values, in the file of --rclone-config or on stdin")
	}
	return cfg, nil
}

// checkConnection opens a connection once, as the app does before it saves one.
// A login that may not list the top, such as a key for one bucket, did sign in
// and passes.
func checkConnection(remote string) error {
	ctx, stop := interruptContext(context.Background())
	defer stop()
	ctx, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	id := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote)}
	data, err := parseEnvelope(engine.LocationsListStart(mustJSON(map[string]any{"id": id.Format(), "refresh": true})))
	if err != nil {
		return err
	}
	var started struct {
		ListingID string `json:"listing_id"`
	}
	if err := json.Unmarshal(data, &started); err != nil {
		return &engineError{Code: "BAD_RESPONSE", Message: "invalid listing: " + err.Error()}
	}
	defer engine.LocationsListCancel(started.ListingID)
	first := make(chan error, 1)
	go func() {
		for {
			data, err := parseEnvelope(engine.LocationsListNext(started.ListingID))
			var batch struct {
				Items []json.RawMessage `json:"items"`
				Done  bool              `json:"done"`
			}
			if err == nil {
				err = json.Unmarshal(data, &batch)
			}
			if err != nil || batch.Done || len(batch.Items) > 0 {
				first <- err
				return
			}
		}
	}()
	select {
	case err = <-first:
	case <-ctx.Done():
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			return errors.New("the storage did not answer within a minute")
		}
		return &engineError{Code: "CANCELLED", Message: "stopped", ExitCode: 130}
	}
	if err != nil {
		text := strings.ToLower(err.Error())
		for _, refused := range []string{"accessdenied", "access denied", "access_denied", "permission denied"} {
			if strings.Contains(text, refused) {
				return nil
			}
		}
	}
	return err
}

var (
	connectionName      string
	connectionConfig    string
	connectionWorkspace string
	connectionWith      string
	connectionNoBrowser bool
	connectionClientID  string
	connectionSecretIn  bool
	connectionLogin     bool
	connectionYes       bool
)

var connectionAddCmd = &cobra.Command{
	Use:   "add [s3|cloudflare|b2|sftp|smb|webdav]",
	Short: "Connect a storage: try its login once, then save it",
	Long: `Connect a storage: try its login once, then save it. Give the storage type and
answer the questions; secrets are asked for without echo. Without a terminal the
login is a JSON object on stdin, or in the file of --rclone-config, with the
field names of rclone. Google Drive, OneDrive and Dropbox sign in in the browser:
use --with. A login never goes in an argument.

With Google Drive, Syncter sees only the files it made itself. To use folders that
are already in your Drive, sign in with your own Google app: add --client-id.`,
	Example: `  syncter connection add sftp
  syncter connection add webdav < login.json
  syncter connection add --with google`,
	Args: cobra.MaximumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if connectionWith != "" && (len(args) > 0 || connectionConfig != "") {
			return errors.New("use --with alone: the browser gives the login")
		}
		if connectionWith == "" && (connectionNoBrowser || connectionClientID != "" || connectionSecretIn) {
			return errors.New("--no-browser, --client-id and --client-secret-stdin need --with")
		}
		if _, ok := cloudNames[connectionWith]; connectionWith != "" && !ok {
			return errors.New("--with must be google, onedrive or dropbox")
		}
		var cfg map[string]string
		if connectionWith == "" {
			var err error
			if cfg, err = typedLogin(args); err != nil {
				return err
			}
		}
		if err := openFiles(); err != nil {
			return err
		}
		c := store.Connection{ID: uuid.NewString(), DisplayName: connectionName}
		var err error
		if connectionWith != "" {
			if cfg, c.TokenExpiresAt, err = signInAtProvider(connectionWith, connectionWorkspace, "", os.Stderr); err != nil {
				return err
			}
		}
		c.Provider = providerOf(cfg)
		if c.DisplayName == "" {
			if c.DisplayName = cloudNames[c.Provider]; c.DisplayName == "" {
				t, _ := findStorageType(c.Provider) // typedLogin checked it
				c.DisplayName = t.displayName(cfg)
			}
		}
		if c.RcloneConfig, err = storeLogin(c.ID, cfg, connectionWorkspace); err != nil {
			return err
		}
		if err = checkConnection(c.ID); err == nil {
			err = saveConnection(c)
		}
		if err != nil {
			forgetLogin(c.RcloneConfig)
			return fmt.Errorf("the storage was not connected: %w", err)
		}
		return printConnection("connected", c)
	},
}

// typedLogin reads the login of a storage that takes a typed one: from
// --rclone-config, from questions on the terminal, or as JSON on stdin.
func typedLogin(args []string) (map[string]string, error) {
	var cfg map[string]string
	var t storageType
	var err error
	if len(args) > 0 {
		if t, err = findStorageType(args[0]); err != nil {
			return nil, err
		}
	}
	switch {
	case connectionConfig != "" || !canAsk():
		cfg, err = readLoginJSON(connectionConfig)
	case len(args) == 0:
		err = fmt.Errorf("name the storage type (%s), or pass --with google, onedrive or dropbox", storageTypeNames())
	default:
		cfg, err = t.ask(nil)
	}
	if err != nil {
		return nil, err
	}
	if len(args) == 0 {
		if _, cloud := cloudNames[providerOf(cfg)]; cloud {
			return cfg, nil
		}
		if t, err = findStorageType(providerOf(cfg)); err != nil {
			return nil, err
		}
	} else if cfg["type"] != "" && cfg["type"] != t.fixed["type"] {
		return nil, fmt.Errorf("the login is for %s, not for %s", cfg["type"], args[0])
	}
	return cfg, t.complete(cfg)
}

func saveConnection(c store.Connection) error {
	st, err := openStore()
	if err != nil {
		return err
	}
	defer st.Close()
	c.UpdatedAt = time.Now().UnixMilli()
	if c.CreatedAt == 0 {
		c.CreatedAt = c.UpdatedAt
	}
	return st.SaveConnection(c)
}

func printConnection(done string, c store.Connection) error {
	if jsonFlag {
		return printJSON(map[string]string{"id": c.ID, "displayName": c.DisplayName, "provider": c.Provider})
	}
	lipgloss.Println(okStyle.Render(done + " " + c.DisplayName))
	return nil
}

// loadConnection finds the connection that ref names by its ID or name.
func loadConnection(ref string) (store.Connection, error) {
	st, err := openStore()
	if err != nil {
		return store.Connection{}, err
	}
	defer st.Close()
	conns, err := st.Connections()
	if err != nil {
		return store.Connection{}, err
	}
	c, ok := findConnection(conns, ref)
	if !ok {
		return c, fmt.Errorf("no connection matches %q (see: syncter connection list)", ref)
	}
	return c, nil
}

var connectionTestCmd = &cobra.Command{
	Use:   "test <connection>",
	Short: "Open a connection once to see that its login works",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		c, err := loadConnection(args[0])
		if err != nil {
			return err
		}
		if err := openFiles(); err != nil {
			return err
		}
		if err := checkConnection(c.ID); err != nil {
			return err
		}
		return printConnection("the login works:", c)
	},
}

var connectionEditCmd = &cobra.Command{
	Use:   "edit <connection>",
	Short: "Rename a connection or change its login",
	Long: `Rename a connection with --name, or change its login with --login. On a
terminal --login asks for each field; an empty answer keeps what is there.
Without a terminal it reads a JSON object with the changed fields from stdin, or
from the file of --rclone-config; an empty text removes a field. A connection to
Google Drive, OneDrive or Dropbox signs in again in the browser.`,
	Args: cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		login := connectionLogin || connectionConfig != ""
		if connectionName == "" && !login {
			return errors.New("nothing to change; pass --name or --login")
		}
		c, err := loadConnection(args[0])
		if err != nil {
			return err
		}
		if connectionName != "" {
			c.DisplayName = connectionName
		}
		if _, cloud := cloudNames[c.Provider]; (!cloud || !connectionLogin) && (connectionNoBrowser || connectionClientID != "" || connectionSecretIn) {
			return errors.New("--no-browser, --client-id and --client-secret-stdin need --login and a storage that signs in in the browser")
		}
		if login {
			if err := openFiles(); err != nil {
				return err
			}
			if err := changeLogin(&c); err != nil {
				return err
			}
		}
		if err := saveConnection(c); err != nil {
			return err
		}
		if login {
			if err := checkConnection(c.ID); err != nil {
				return fmt.Errorf("the change is saved, but the storage did not open with it: %w", err)
			}
		}
		return printConnection("changed", c)
	},
}

// changeLogin updates the stored login of c with new fields and puts what the
// lists show of it into c.
func changeLogin(c *store.Connection) error {
	token := locations.ConnectionToken(c.ID)
	shown, err := displayConfig(token)
	if err != nil {
		return err
	}
	old := map[string]string{}
	if err := json.Unmarshal([]byte(shown), &old); err != nil {
		return err
	}
	var changes map[string]string
	_, cloud := cloudNames[c.Provider]
	t, typeErr := findStorageType(c.Provider)
	switch {
	case cloud && connectionConfig == "":
		if changes, c.TokenExpiresAt, err = signInAtProvider(c.Provider, "", token, os.Stderr); err != nil {
			return err
		}
		// Nothing of an own app stays when the login now uses Syncter's.
		for _, field := range []string{logins.OwnAppKey, "client_secret"} {
			if _, ok := changes[field]; !ok {
				changes[field] = ""
			}
		}
	case connectionConfig != "" || !canAsk():
		changes, err = readLoginJSON(connectionConfig)
	case typeErr != nil:
		err = typeErr
	default:
		changes, err = t.ask(old)
	}
	if err == nil {
		err = t.checkAddress(changes)
	}
	if err != nil || len(changes) == 0 {
		return err
	}
	merged := keystore.MergeLogin(old, changes)
	if merged["type"] != old["type"] {
		return errors.New("a connection keeps its storage type; add a new connection instead")
	}
	if !logins.Same(old, merged) {
		lost := "every backup and sync pair on " + c.DisplayName + " will look for its files at the new server or account"
		if err := confirmLoss(connectionYes, lost, ""); err != nil {
			return err
		}
	}
	if _, err := parseEnvelope(engine.KeyStoreLoginUpdate(mustJSON(map[string]any{"token": token, "config": changes}))); err != nil {
		return err
	}
	c.RcloneConfig, err = displayConfig(token)
	return err
}

var connectionRemoveCmd = &cobra.Command{
	Use:   "remove <connection>",
	Short: "Forget a connection and its login; the files on the storage stay",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		c, err := loadConnection(args[0])
		if err != nil {
			return err
		}
		users, err := connectionUsers(c)
		if err != nil {
			return err
		}
		if len(users) > 0 {
			return fmt.Errorf("%s is still used by %s; remove that first", c.DisplayName, strings.Join(users, ", "))
		}
		if err := confirmLoss(connectionYes, "the login of "+c.DisplayName+" is removed from this computer and from your account", ""); err != nil {
			return err
		}
		if err := openFiles(); err != nil {
			return err
		}
		token := locations.ConnectionToken(c.ID)
		// The engine refuses while a backup of another device uses the login.
		_, err = parseEnvelope(engine.KeyStoreForgetLogin(mustJSON(map[string]string{"token": token})))
		var ee *engineError
		if err != nil && !(errors.As(err, &ee) && ee.Code == "LOGIN_NOT_FOUND") {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		if err := st.DeleteConnection(c.ID); err != nil {
			return err
		}
		place := locations.ID{Kind: locations.KindConn, Head: token}
		if _, err := parseEnvelope(engine.FilesForget(mustJSON(map[string]string{"place": place.Format()}))); err != nil {
			fmt.Fprintln(os.Stderr, "Warning: "+err.Error())
		}
		return printConnection("removed", c)
	},
}

// connectionUsers names what on this computer still needs a connection.
func connectionUsers(c store.Connection) ([]string, error) {
	st, err := openStore()
	if err != nil {
		return nil, err
	}
	defer st.Close()
	repos, err := st.Repositories()
	if err != nil {
		return nil, err
	}
	pairs, err := st.SyncPairs()
	if err != nil {
		return nil, err
	}
	pins, err := st.Pins()
	if err != nil {
		return nil, err
	}
	var users []string
	for _, r := range repos {
		if r.ConnectionID == c.ID || r.RemoteName == c.ID {
			users = append(users, fmt.Sprintf("the backup %q", r.Name))
		}
	}
	for _, p := range pairs {
		var sources, destinations []pairEndpoint
		_ = json.Unmarshal(p.Sources, &sources)
		_ = json.Unmarshal(p.Destinations, &destinations)
		if slices.ContainsFunc(append(sources, destinations...), func(e pairEndpoint) bool {
			return e.ConnectionID != nil && *e.ConnectionID == c.ID
		}) {
			users = append(users, fmt.Sprintf("the sync pair %q", p.Name))
		}
	}
	for _, pin := range pins {
		if id, err := locations.Parse(pin.Location); err == nil && id.Head == locations.ConnectionToken(c.ID) {
			users = append(users, "files kept on this device")
			break
		}
	}
	return users, nil
}

func init() {
	for _, c := range []*cobra.Command{connectionAddCmd, connectionEditCmd} {
		c.Flags().StringVar(&connectionName, "name", "", "name of the connection in the lists")
		c.Flags().StringVar(&connectionConfig, "rclone-config", "", "path to a JSON file with the login fields; write a password as you would type it, not in rclone's hidden form")
		c.Flags().BoolVar(&connectionNoBrowser, "no-browser", false, "print the sign-in address instead of opening a browser")
		c.Flags().StringVar(&connectionClientID, "client-id", "", "sign in with your own app at the provider; its secret is asked for")
		c.Flags().BoolVar(&connectionSecretIn, "client-secret-stdin", false, "read the secret of your own app from stdin")
	}
	connectionAddCmd.Flags().StringVar(&connectionWith, "with", "", "sign in in the browser: google, onedrive or dropbox")
	connectionAddCmd.Flags().StringVar(&connectionWorkspace, "workspace", "", "keep the login in this workspace, for all its members")
	connectionEditCmd.Flags().BoolVar(&connectionLogin, "login", false, "change the login")
	connectionEditCmd.Flags().BoolVar(&connectionYes, "yes", false, "move to another server or account without asking")
	connectionRemoveCmd.Flags().BoolVar(&connectionYes, "yes", false, "remove without asking")
	connectionCmd.AddCommand(connectionListCmd, connectionAddCmd, connectionTestCmd, connectionEditCmd, connectionRemoveCmd)
}
