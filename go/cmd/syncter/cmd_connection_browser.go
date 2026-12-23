package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/storageauth"
)

// providerCallbackPath is the path a storage provider returns the browser to.
const providerCallbackPath = "/oauth/callback"

// providerPorts are the ports registered at a provider for its answer. Google
// takes no other port from Syncter's app. OneDrive takes any.
var providerPorts = map[string][]int{
	"google":  {8080, 18080},
	"dropbox": {17000, 17001, 17002},
}

// oneDriveAPI is where OneDrive names the drive an account opens.
var oneDriveAPI = "https://graph.microsoft.com/v1.0"

// providerSignInTimeout is how long the browser may take.
const providerSignInTimeout = 10 * time.Minute

// listenForProvider opens the port the provider's answer comes to. Google takes any
// port from an own app of the type "Desktop app".
func listenForProvider(provider string, ownApp bool) (net.Listener, error) {
	ports := providerPorts[provider]
	for _, port := range ports {
		if ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port)); err == nil {
			return ln, nil
		}
	}
	if provider == "google" && !ownApp {
		return nil, fmt.Errorf("the ports %d and %d of this computer are in use, and Google answers on no other; free one, then try again", ports[0], ports[1])
	}
	return net.Listen("tcp", "127.0.0.1:0")
}

// signInAtProvider signs in at a storage provider in the browser and returns the
// login to store in workspaceID ("" for Personal), with the time its token expires.
// login is the token of the stored login it replaces, or "".
// The Syncter server holds the secret of its own app, so it exchanges that app's code.
// With the person's own app, this computer does it.
func signInAtProvider(provider, workspaceID, login string, status io.Writer) (cfg map[string]string, expiresAt int64, err error) {
	own, err := chosenOwnApp(provider, workspaceID, login, status)
	if err != nil {
		return nil, 0, err
	}
	ln, err := listenForProvider(provider, own != nil)
	if err != nil {
		return nil, 0, err
	}
	cb := newBrowserCallback(providerCallbackPath)
	srv := &http.Server{Handler: cb, ReadHeaderTimeout: 10 * time.Second}
	go func() { _ = srv.Serve(ln) }()
	defer func() {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_ = srv.Shutdown(ctx)
	}()

	var started struct {
		AuthorizationURL string `json:"authorizationUrl"`
		State            string `json:"state"`
		Verifier         string `json:"verifier"`
	}
	redirectURI := fmt.Sprintf("http://localhost:%d%s", ln.Addr().(*net.TCPAddr).Port, providerCallbackPath)
	if own != nil {
		own["redirectUri"] = redirectURI
		err = callEngine(engine.StorageOwnAppStart, own, &started)
	} else {
		err = postOAuth("/api/v1/oauth/start", map[string]string{"provider": provider, "redirectUri": redirectURI}, &started)
	}
	if err != nil {
		return nil, 0, err
	}
	var pasted <-chan string
	if connectionNoBrowser || openBrowser(started.AuthorizationURL) != nil {
		fmt.Fprintf(status, "Open this address in a browser to sign in:\n\n%s\n\n", started.AuthorizationURL)
		if canAsk() {
			fmt.Fprintln(status, "On another computer, the last page will not load. Copy its address and paste it here.")
			pasted = readLines(os.Stdin)
		}
	} else {
		fmt.Fprintf(status, "Finish signing in to %s in the browser window.\n", cloudNames[provider])
	}
	ans, err := waitForBrowser(cb.answers, pasted, providerSignInTimeout, status)
	switch {
	case err != nil:
		return nil, 0, err
	case ans.errorCode != "":
		return nil, 0, fmt.Errorf("%s did not sign you in (%s)", cloudNames[provider], ans.errorCode)
	case ans.state == "" || ans.state != started.State:
		return nil, 0, errors.New("the browser's answer belongs to another sign-in. Start again")
	}

	var tokens struct {
		AccessToken  string            `json:"accessToken"`
		RefreshToken string            `json:"refreshToken"`
		ExpiresAt    int64             `json:"expiresAt"`
		ClientID     string            `json:"clientId"`
		App          map[string]string `json:"app"`
	}
	if own != nil {
		own["code"], own["verifier"] = ans.code, started.Verifier
		err = callEngine(engine.StorageOwnAppFinish, own, &tokens)
	} else {
		err = postOAuth("/api/v1/oauth/exchange", map[string]string{
			"provider": provider, "state": ans.state, "code": ans.code,
		}, &tokens)
	}
	if err != nil {
		return nil, 0, err
	}
	expiry := ""
	if tokens.ExpiresAt > 0 {
		expiry = time.Unix(tokens.ExpiresAt, 0).UTC().Format(time.RFC3339)
		expiresAt = tokens.ExpiresAt * 1000
	}
	cfg = map[string]string{
		"type": map[string]string{"google": "drive"}[provider],
		"token": mustJSON(map[string]string{
			"access_token": tokens.AccessToken, "token_type": "Bearer", "refresh_token": tokens.RefreshToken, "expiry": expiry,
		}),
	}
	if id := strings.TrimSpace(tokens.ClientID); id != "" {
		cfg["client_id"] = id
	}
	maps.Copy(cfg, tokens.App)
	switch provider {
	case "google": // rclone calls it drive, see above
	case "onedrive":
		cfg["type"] = provider
		if cfg["drive_id"], cfg["drive_type"], err = oneDriveOf(tokens.AccessToken); err != nil {
			return nil, 0, err
		}
	default:
		cfg["type"] = provider
	}
	return cfg, expiresAt, nil
}

// chosenOwnApp is what the engine needs to sign in with the person's own app, or nil for
// Syncter's. --client-id names one. Without it a new login takes the app saved for the
// provider, and signing in again keeps the kind of app the login was made with.
func chosenOwnApp(provider, workspaceID, login string, status io.Writer) (map[string]string, error) {
	in := map[string]string{"provider": provider, "workspaceId": workspaceID, "login": login}
	var saved struct {
		ClientID    string `json:"clientId"`
		WorkspaceID string `json:"workspaceId"`
		Used        bool   `json:"used"`
	}
	if err := callEngine(engine.StorageOwnApp, in, &saved); err != nil {
		return nil, err
	}
	in["workspaceId"] = saved.WorkspaceID
	if connectionClientID == "" {
		if saved.ClientID == "" || login != "" && !saved.Used {
			return nil, nil
		}
		fmt.Fprintf(status, "Signing in with your own app (%s).\n", saved.ClientID)
		return in, nil
	}
	in["clientId"] = connectionClientID
	var err error
	switch {
	case !storageauth.TakesSecret(provider):
	case connectionSecretIn:
		in["clientSecret"], err = readStdinLine(os.Stdin)
	case canAsk():
		in["clientSecret"], err = askSecret("Client secret: ")
	default:
		err = errors.New("the client secret needs a terminal: run in a terminal, or pass --client-secret-stdin")
	}
	return in, err
}

// callEngine runs an engine function and reads its answer into out.
func callEngine(fn func(string) string, in, out any) error {
	data, err := parseEnvelope(fn(mustJSON(in)))
	if err != nil {
		return err
	}
	return json.Unmarshal(data, out)
}

// oneDriveOf reads which drive an account opens. rclone needs its ID.
func oneDriveOf(accessToken string) (id, kind string, err error) {
	var drive struct {
		ID   string `json:"id"`
		Type string `json:"driveType"`
	}
	if err := callServer(oneDriveAPI, accessToken, http.MethodGet, "/me/drive", nil, &drive); err != nil {
		return "", "", fmt.Errorf("OneDrive did not name its drive: %w", err)
	}
	if drive.Type == "" {
		drive.Type = "personal"
	}
	return drive.ID, drive.Type, nil
}

// postOAuth calls the Syncter server's sign-in service for storage providers,
// as the signed-in account when there is one.
func postOAuth(path string, body, out any) error {
	server, accessToken := engine.OAuthServer()
	return callServer(server, accessToken, http.MethodPost, path, body, out)
}

// callServer sends a small JSON request and reads the JSON answer into out.
func callServer(server, accessToken, method, path string, body, out any) error {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	var in io.Reader
	if body != nil {
		in = strings.NewReader(mustJSON(body))
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(server, "/")+path, in)
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if accessToken != "" {
		req.Header.Set("Authorization", "Bearer "+accessToken)
	}
	return doJSON(req, out)
}

// doJSON sends req and reads the JSON answer into out. The text of an error
// comes from the answer's "error" field; the answer itself is never shown.
func doJSON(req *http.Request, out any) error {
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return answerError(resp)
	}
	if out == nil {
		return nil
	}
	return json.NewDecoder(io.LimitReader(resp.Body, 16<<20)).Decode(out)
}

// answerError is the error a server answered with.
func answerError(resp *http.Response) error {
	var failed struct {
		Error string `json:"error"`
	}
	if json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&failed) == nil && failed.Error != "" {
		return errors.New(failed.Error)
	}
	return errors.New("the server answered " + resp.Status)
}
