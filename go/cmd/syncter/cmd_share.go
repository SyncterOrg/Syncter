package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"
	"unicode"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

// maxShareBytes is the largest file a computer shares or opens, as in the app.
// shortcut: a share is sealed and sent as one block, which needs about three
// times the file's size in memory, until shares go in parts.
const maxShareBytes = 500 << 20

var (
	shareWith      string
	shareDays      int
	shareYes       bool
	shareForce     bool
	shareLinkStdin bool
	shareAgree     bool
)

var shareCmd = &cobra.Command{
	Use:   "share",
	Short: "Share a file with a link or with another Syncter account",
}

// shareServer is the server and the session the share commands use. Tests
// replace it.
var shareServer = func() (server, accessToken string, err error) {
	if err := openFiles(); err != nil {
		return "", "", err
	}
	data, err := parseEnvelope(engine.AccountAccessToken("{}"))
	if err != nil {
		return "", "", err
	}
	var session struct {
		Token  string `json:"accessToken"`
		Server string `json:"serverUrl"`
	}
	if err := json.Unmarshal(data, &session); err != nil {
		return "", "", &engineError{Code: "BAD_RESPONSE", Message: "invalid session"}
	}
	return session.Server, session.Token, nil
}

// shareErrors say what to do for some answers of the server, as the app does.
var shareErrors = map[string]string{
	"No such account":                            "No Syncter account uses this email address.",
	"Recipient account not found":                "No Syncter account uses this email address.",
	"Recipient has not published a sharing key":  "This person can't receive shares yet. Ask them to open Shares in Syncter once.",
	"Share storage quota exceeded":               "There is no room left for this file. Stop a share you no longer need, then try again.",
	"Share exceeds the size limit":               "There is no room left for this file. Stop a share you no longer need, then try again.",
	"Agree to the terms of use before you share": "Sharing needs your agreement to the terms of use, once. Read https://syncter.com/terms/, then run the command again with --agree-terms.",
	"Sharing is turned off for this account":     "Sharing is turned off for this account, because it broke the terms of use. If you disagree, write to hello@syncter.com, or ask the person who runs your server.",
}

func shareError(err error) error {
	if err != nil {
		if text, ok := shareErrors[err.Error()]; ok {
			return errors.New(text)
		}
	}
	return err
}

func callShares(method, path string, body, out any) error {
	server, token, err := shareServer()
	if err != nil {
		return err
	}
	return shareError(callServer(server, token, method, "/api/v1/shares"+path, body, out))
}

var shareCreateCmd = &cobra.Command{
	Use:   "create <file>",
	Short: "Share a file: anyone with the link can open it, or one Syncter account",
	Long: `Encrypt a file on this computer and put it on the Syncter server. The server
sees only the file's name. The command prints a link that opens the file; whoever
has the link can open it. With --with, only the account with that email address
can open the file, in the Syncter app, and there is no link. That person sees your
email address.

The first share of an account needs --agree-terms: you agree to the terms of use at
https://syncter.com/terms/.`,
	Args: cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := checkShareDays(); err != nil {
			return err
		}
		content, err := readShareFile(args[0])
		if err != nil {
			return err
		}
		ctx, stop := interruptContext(cmd.Context())
		defer stop()
		server, token, err := shareServer()
		if err != nil {
			return err
		}
		if shareAgree {
			if err := callServer(server, token, http.MethodPut, "/api/v1/shares/terms", nil, nil); err != nil {
				return shareError(err)
			}
		}
		key := make([]byte, 32)
		if _, err := rand.Read(key); err != nil {
			return err
		}
		name, kind, wrapped := filepath.Base(args[0]), "public", ""
		if shareWith != "" {
			kind = "account"
			var recipient struct {
				Keys []string `json:"public_keys"`
			}
			if err := callServer(server, token, http.MethodGet, "/api/v1/shares/key?email="+url.QueryEscape(shareWith), nil, &recipient); err != nil {
				return shareError(err)
			}
			if wrapped, err = wrapShareKey(key, recipient.Keys); err != nil {
				return err
			}
		}
		payload, err := sealShare(name, content, key)
		if err != nil {
			return err
		}
		expires := time.Now().AddDate(0, 0, shareDays)
		var made struct {
			ID string `json:"id"`
		}
		if err := callServer(server, token, http.MethodPost, "/api/v1/shares", map[string]any{
			"kind": kind, "file_path": name, "recipient_email": shareWith, "wrapped_key": wrapped, "expires_at": expires.Unix(),
		}, &made); err != nil {
			return shareError(err)
		}
		if err := uploadShare(ctx, server, token, made.ID, payload); err != nil {
			// Without its content the share only fills the list.
			if stopErr := callServer(server, token, http.MethodDelete, "/api/v1/shares/"+made.ID, nil, nil); stopErr != nil {
				fmt.Fprintf(os.Stderr, "Warning: the unfinished share is still in the list. Remove it with: syncter share stop %s\n", shortID(made.ID))
			}
			return err
		}
		out := map[string]string{"id": made.ID, "file": name, "expiresAt": expires.UTC().Format(time.RFC3339)}
		if shareWith != "" {
			out["with"] = shareWith
		} else {
			out["link"] = strings.TrimRight(server, "/") + "/api/v1/shares/" + made.ID + "/download#key=" + base64.URLEncoding.EncodeToString(key)
		}
		if jsonFlag {
			return printJSON(out)
		}
		if shareWith != "" {
			lipgloss.Println(okStyle.Render("shared " + name + " with " + shareWith))
			return nil
		}
		// The link alone on stdout, so a script can take it.
		fmt.Fprintln(os.Stderr, "Anyone with this link can open "+name+":")
		fmt.Println(out["link"])
		return nil
	},
}

func checkShareDays() error {
	if shareDays < 1 || shareDays > 3650 {
		return fmt.Errorf("--days must be between 1 and 3650 (got %d)", shareDays)
	}
	return nil
}

func readShareFile(file string) ([]byte, error) {
	info, err := os.Stat(file)
	switch {
	case err != nil:
		return nil, err
	case !info.Mode().IsRegular():
		return nil, fmt.Errorf("%s is not a file; only a file can be shared", file)
	case info.Size() == 0:
		return nil, errors.New("the file is empty")
	case info.Size() > maxShareBytes:
		return nil, fmt.Errorf("this file is too large to share; a computer can share files up to %d MB", maxShareBytes>>20)
	}
	return os.ReadFile(file)
}

// countingReader counts what was read, for the progress line.
type countingReader struct {
	io.Reader
	n atomic.Int64
}

func (r *countingReader) Read(p []byte) (int, error) {
	n, err := r.Reader.Read(p)
	r.n.Add(int64(n))
	return n, err
}

func uploadShare(ctx context.Context, server, token, id string, payload []byte) error {
	body := &countingReader{Reader: bytes.NewReader(payload)}
	req, err := http.NewRequestWithContext(ctx, http.MethodPut, strings.TrimRight(server, "/")+"/api/v1/shares/"+id+"/content", body)
	if err != nil {
		return err
	}
	req.ContentLength = int64(len(payload))
	req.Header.Set("Authorization", "Bearer "+token)
	defer followProgress(func() (float64, string) {
		n := body.n.Load()
		return float64(n) / float64(len(payload)), humanBytes(uint64(n))
	})()
	err = doJSON(req, nil)
	if ctx.Err() != nil {
		return &engineError{Code: "CANCELLED", Message: "stopped", ExitCode: 130}
	}
	return shareError(err)
}

// share is one row of the server's list. It leaves out the wrapped key.
type share struct {
	ID        string     `json:"id"`
	Kind      string     `json:"kind"`
	File      string     `json:"file_path"`
	Size      int64      `json:"size"`
	With      string     `json:"recipient_email"`
	From      string     `json:"owner_email"`
	ExpiresAt *time.Time `json:"expires_at"`
	RevokedAt *time.Time `json:"revoked_at"`
	CreatedAt time.Time  `json:"created_at"`
	Owner     bool       `json:"owner"`
	Ready     bool       `json:"ready"`
}

func (s share) state() string {
	switch {
	case s.RevokedAt != nil:
		return "stopped"
	case s.ExpiresAt != nil && !s.ExpiresAt.After(time.Now()):
		return "expired"
	case s.Ready:
		return "active"
	}
	return "not uploaded"
}

func listShares() ([]share, error) {
	var list struct {
		Shares []share `json:"shares"`
	}
	err := callShares(http.MethodGet, "", nil, &list)
	if list.Shares == nil {
		list.Shares = []share{}
	}
	return list.Shares, err
}

var shareListCmd = &cobra.Command{
	Use:     "list",
	Aliases: []string{"ls"},
	Short:   "List the files you share and the files shared with you",
	Args:    cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		shares, err := listShares()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(shares)
		}
		rows := make([][]string, 0, len(shares))
		for _, s := range shares {
			with := "anyone with the link"
			if s.Kind == "account" {
				with = s.With
			}
			if !s.Owner {
				with = "you, from " + printableName(s.From)
			}
			expires := "-"
			if s.ExpiresAt != nil {
				expires = formatMillis(s.ExpiresAt.UnixMilli())
			}
			rows = append(rows, []string{shortID(s.ID), printableName(s.File), with, s.state(), expires})
		}
		printTable([]string{"ID", "FILE", "SHARED WITH", "STATE", "EXPIRES"}, rows)
		return nil
	},
}

var shareStopCmd = &cobra.Command{
	Use:   "stop <share>",
	Short: "Stop a share and delete its copy on the server; your file stays",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		shares, err := listShares()
		if err != nil {
			return err
		}
		own := map[string]share{}
		ids := make([]string, 0, len(shares))
		for _, s := range shares {
			if s.Owner && s.RevokedAt == nil {
				own[s.ID] = s
				ids = append(ids, s.ID)
			}
		}
		id, err := matchID("share", args[0], ids)
		if err != nil {
			return err
		}
		if err := confirmLoss(shareYes, own[id].File+" can no longer be opened by the people you shared it with", ""); err != nil {
			return err
		}
		if err := callShares(http.MethodDelete, "/"+id, nil, nil); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": id, "file": own[id].File})
		}
		lipgloss.Println(okStyle.Render("stopped sharing " + own[id].File))
		return nil
	},
}

var shareOpenCmd = &cobra.Command{
	Use:   "open [folder]",
	Short: "Download the file behind a share link into a folder",
	Long: `Download the file behind a share link into a folder, the current one when none is
named. The link holds the key to the file, so it is asked for and never goes in an
argument. In a script, pass it on stdin with --link-stdin.`,
	Args: cobra.MaximumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		folder := "."
		if len(args) > 0 {
			folder = args[0]
		}
		if info, err := os.Stat(folder); err != nil {
			return err
		} else if !info.IsDir() {
			return fmt.Errorf("%s is not a folder", folder)
		}
		var link string
		var err error
		switch {
		case shareLinkStdin:
			link, err = readStdinLine(os.Stdin)
		case canAsk():
			link, err = askSecret("Share link: ")
		default:
			err = errors.New("the link needs a terminal: run in a terminal, or pass --link-stdin")
		}
		if err != nil {
			return err
		}
		address, key, err := parseShareLink(strings.TrimSpace(link))
		if err != nil {
			return err
		}
		ctx, stop := interruptContext(cmd.Context())
		defer stop()
		payload, err := downloadShare(ctx, address)
		if err != nil {
			return err
		}
		name, content, err := openShare(payload, key)
		if err != nil {
			return err
		}
		target := filepath.Join(folder, sharedFileName(name))
		mode := os.O_WRONLY | os.O_CREATE | os.O_EXCL
		if shareForce {
			mode = os.O_WRONLY | os.O_CREATE | os.O_TRUNC
		}
		file, err := os.OpenFile(target, mode, 0o600)
		if errors.Is(err, os.ErrExist) {
			return fmt.Errorf("%s exists; pass --force to overwrite", target)
		} else if err != nil {
			return err
		}
		_, err = file.Write(content)
		if closeErr := file.Close(); err == nil {
			err = closeErr
		}
		if err != nil {
			return fmt.Errorf("write %s: %w", target, err)
		}
		if jsonFlag {
			return printJSON(map[string]string{"path": target})
		}
		lipgloss.Println(okStyle.Render("wrote " + target))
		return nil
	},
}

// parseShareLink takes the address and the key out of a share link. Its errors
// never repeat the link. The file is on the server the link names, which need
// not be the one this computer uses.
func parseShareLink(link string) (address string, key []byte, err error) {
	u, err := url.Parse(link)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" {
		return "", nil, errors.New("this is not a share link")
	}
	before, rest, found := strings.Cut(u.Path, "/shares/")
	id, _, _ := strings.Cut(rest, "/")
	if !found || id == "" {
		return "", nil, errors.New("this is not a share link")
	}
	encoded, found := strings.CutPrefix(u.Fragment, "key=")
	if key, err = base64.RawURLEncoding.DecodeString(strings.TrimRight(encoded, "=")); err != nil || !found || len(key) != 32 {
		return "", nil, errors.New("the share link has no key; copy the whole link")
	}
	address = (&url.URL{Scheme: u.Scheme, Host: u.Host, Path: before + "/shares/" + id + "/download"}).String()
	return address, key, nil
}

func downloadShare(ctx context.Context, address string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	resp, err := http.DefaultClient.Do(req)
	if ctx.Err() != nil {
		return nil, &engineError{Code: "CANCELLED", Message: "stopped", ExitCode: 130}
	}
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, answerError(resp)
	}
	// The content travels as base64: four bytes for every three.
	const limit = maxShareBytes/3*4 + 4096
	body := &countingReader{Reader: io.LimitReader(resp.Body, limit+1)}
	defer followProgress(func() (float64, string) {
		n := body.n.Load()
		return float64(n) / float64(max(resp.ContentLength, n, 1)), humanBytes(uint64(n))
	})()
	payload, err := io.ReadAll(body)
	if ctx.Err() != nil {
		return nil, &engineError{Code: "CANCELLED", Message: "stopped", ExitCode: 130}
	}
	if err != nil {
		return nil, err
	}
	if len(payload) > limit {
		return nil, fmt.Errorf("this file is too large to open; a computer can open files up to %d MB", maxShareBytes>>20)
	}
	return payload, nil
}

// printableName drops control characters from a name another person chose, so it
// cannot steer the terminal.
func printableName(name string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, name)
}

// sharedFileName is a plain file name out of name, which another person chose.
func sharedFileName(name string) string {
	name = strings.TrimSpace(path.Base(strings.ReplaceAll(printableName(name), `\`, "/")))
	if name == "." || !filepath.IsLocal(name) {
		return "shared-file"
	}
	return name
}

var shareLinkCmd = &cobra.Command{
	Use:   "cloud-link <file> <connection>:<path>",
	Short: "Put a file on a connection and get the provider's public link to it",
	Long: `Put a file on a connection and get the provider's own public link to it. Anyone
with the link can open the file. It is not encrypted. When another file has that
name already, the new one gets a free name. Not every storage gives links.

Not every storage ends a link after --days: Google Drive never ends one, Dropbox
does it only on some plans, and Backblaze B2 always takes 7 days. The command says
so when it prints the link.`,
	Args: cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := checkShareDays(); err != nil {
			return err
		}
		file, err := filepath.Abs(args[0])
		if err != nil {
			return err
		}
		if info, err := os.Stat(file); err != nil {
			return err
		} else if !info.Mode().IsRegular() {
			return fmt.Errorf("%s is not a file; only a file can be shared", args[0])
		}
		ref, target, found := strings.Cut(args[1], ":")
		if !found || target == "" {
			return fmt.Errorf("%q must be <connection>:<path>", args[1])
		}
		c, err := loadConnection(ref)
		if err != nil {
			return err
		}
		if c.Provider == "google" && cmd.Flags().Changed("days") {
			return errors.New("a Google Drive link has no end date, so --days cannot work there; leave it out, and stop sharing the file in Google Drive to end the link")
		}
		if err := openFiles(); err != nil {
			return err
		}
		if strings.HasSuffix(target, "/") {
			target += filepath.Base(file)
		}
		if _, err := parseEnvelope(engine.RcloneRegisterRemoteByLogin(mustJSON(map[string]string{"remoteName": c.ID}))); err != nil {
			return err
		}
		data, err := parseEnvelope(engine.RclonePublicShareLink(mustJSON(map[string]any{
			"remote": c.ID, "path": target, "local_path": file, "expire_seconds": shareDays * 86400,
		})))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var made struct {
			URL  string `json:"url"`
			Path string `json:"remote_path"`
			Note string `json:"note"`
		}
		if err := json.Unmarshal(data, &made); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid link: " + err.Error()}
		}
		fmt.Fprintln(os.Stderr, "Anyone with this link can open "+made.Path+":")
		fmt.Println(made.URL)
		if made.Note != "" {
			fmt.Fprintln(os.Stderr, made.Note)
		}
		return nil
	},
}

func init() {
	shareCreateCmd.Flags().StringVar(&shareWith, "with", "", "share only with the Syncter account of this email address")
	for _, c := range []*cobra.Command{shareCreateCmd, shareLinkCmd} {
		c.Flags().IntVar(&shareDays, "days", 7, "days until the share ends")
	}
	shareCreateCmd.Flags().BoolVar(&shareAgree, "agree-terms", false, "agree to https://syncter.com/terms/, needed once for an account")
	shareStopCmd.Flags().BoolVar(&shareYes, "yes", false, "stop without asking")
	shareOpenCmd.Flags().BoolVar(&shareForce, "force", false, "overwrite an existing file")
	shareOpenCmd.Flags().BoolVar(&shareLinkStdin, "link-stdin", false, "read the link from stdin")
	shareCmd.AddCommand(shareCreateCmd, shareListCmd, shareStopCmd, shareOpenCmd, shareLinkCmd)
}
