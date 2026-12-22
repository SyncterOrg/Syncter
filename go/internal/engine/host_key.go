//go:build !js

package engine

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/knownhosts"
)

// rclone accepts whatever SFTP server answers unless its section names a
// known-hosts file. The key of the server a login was first used with is kept
// in the login (loginHostKey), so every device of the account checks for the
// same one.

// hostKeyDialTimeout bounds the one connection that reads a server's key.
const hostKeyDialTimeout = 10 * time.Second

// hostKeyMissing reports whether cfg is an SFTP login that has no server key
// yet and that the engine can read one for. A login that brings its own check,
// or that reaches the server through a proxy or another ssh program, is left as
// it is.
func hostKeyMissing(cfg map[string]string) bool {
	return cfg["type"] == "sftp" && cfg["host"] != "" && cfg[loginHostKey] == "" &&
		cfg["known_hosts_file"] == "" && cfg["ssh"] == "" &&
		cfg["socks_proxy"] == "" && cfg["http_proxy"] == ""
}

// readHostKey asks the server of an SFTP login for its key and returns it as a
// known-hosts line. The connection ends before anything is sent that could sign
// in: the password never reaches a server that was not checked.
func readHostKey(cfg map[string]string) (string, error) {
	port := cfg["port"]
	if port == "" {
		port = "22"
	}
	addr := net.JoinHostPort(cfg["host"], port)
	var line string
	errRead := errors.New("host key read")
	client, err := ssh.Dial("tcp", addr, &ssh.ClientConfig{
		User:              cfg["user"],
		HostKeyAlgorithms: strings.Fields(cfg["host_key_algorithms"]),
		Timeout:           hostKeyDialTimeout,
		HostKeyCallback: func(_ string, _ net.Addr, key ssh.PublicKey) error {
			line = knownhosts.Line([]string{knownhosts.Normalize(addr)}, key)
			return errRead
		},
	})
	if client != nil {
		client.Close()
	}
	if line == "" {
		return "", err
	}
	return line, nil
}

// knownHostsPath is the private known-hosts file of the login under token.
func knownHostsPath(token string) string {
	sum := sha256.Sum256([]byte(token))
	return filepath.Join(appdirs.CacheDir(), "known-hosts", hex.EncodeToString(sum[:16]))
}

// pinHostKey writes line to the login's known-hosts file and makes section use
// it. An empty line changes nothing.
func pinHostKey(token, line string, section map[string]string) error {
	if line == "" {
		return nil
	}
	_, _, key, _, _, err := ssh.ParseKnownHosts([]byte(line))
	if err != nil {
		return err
	}
	path := knownHostsPath(token)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), "new-*") // created with 0600
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.WriteString(line + "\n")
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	if err := os.Rename(tmp.Name(), path); err != nil {
		return err
	}
	section["known_hosts_file"] = path
	// The server may own keys of several kinds and would offer another one.
	if section["host_key_algorithms"] == "" {
		algorithms := key.Type()
		if algorithms == ssh.KeyAlgoRSA {
			algorithms = strings.Join([]string{ssh.KeyAlgoRSASHA512, ssh.KeyAlgoRSASHA256, ssh.KeyAlgoRSA}, " ")
		}
		section["host_key_algorithms"] = algorithms
	}
	return nil
}

// knownHostsReady reports whether the login's known-hosts file is still there.
// The system may clear the cache folder while the app runs.
func knownHostsReady(token string, cfg map[string]string) bool {
	if cfg[loginHostKey] == "" {
		return true
	}
	_, err := os.Stat(knownHostsPath(token))
	return err == nil
}

// hostKeyChanged reports whether an error text says that an SFTP server showed
// another key than the stored one.
func hostKeyChanged(message string) bool {
	return strings.Contains(message, "knownhosts: key mismatch")
}

// hostKeyChangedMessage is the text that goes with HOST_KEY_CHANGED.
const hostKeyChangedMessage = "This server is not the one Syncter connected to before: its identity key has changed. " +
	"If you expected that, enter the login again."
