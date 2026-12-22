//go:build !js

package engine

import (
	"crypto/rand"
	"encoding/hex"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"unicode"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/restic/restic/pkg/client_adapter"
)

// deviceHostname is the host name this device's versions carry. Everything
// that writes it or compares with it uses this one. Tests replace it.
//
// Phones have no host name of their own: all of them say "localhost". Two
// phones in one backup would then share one group of versions, and a clean-up
// would thin out both together. Such a device gets a name that is made once
// and never changes. Versions saved as "localhost" before keep that group.
var deviceHostname = func() (string, error) { return hostnameFor(true) }

func init() {
	// Locks and keys only use a name that is already there: they are also
	// written while the account is busy, and making one asks the account.
	client_adapter.SetHostname(func() (string, error) { return hostnameFor(false) })
}

func hostnameFor(create bool) (string, error) {
	system, err := os.Hostname()
	if err == nil && isOwnHostname(runtime.GOOS, system) {
		return system, nil
	}
	if name := installationNames.get(deviceNameFile(), create); name != "" {
		return name, nil
	}
	return system, err
}

// isOwnHostname reports whether the system's host name tells this device from
// others.
func isOwnHostname(goos, name string) bool {
	if goos == "android" || goos == "ios" {
		return false
	}
	name = strings.ToLower(strings.TrimSpace(name))
	return name != "" && name != "(none)" && name != "localhost" && !strings.HasPrefix(name, "localhost.")
}

// deviceNameFile is where the made name is kept: beside the vault, which
// lives as long as the installation.
func deviceNameFile() string {
	const name = "device-name"
	if v := currentKeyVault(); v != nil && v.Path != "" {
		return filepath.Join(filepath.Dir(v.Path), name)
	}
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		return "" // no home folder to look in
	}
	return filepath.Join(appdirs.DataDir(), name)
}

// installationName makes, keeps and remembers the name of a device without a
// host name of its own.
type installationName struct {
	mu     sync.Mutex
	byFile map[string]string
	// label is the device's name for people, as the app or the account knows
	// it. It is asked only when a name is made.
	label func() string
}

var installationNames = &installationName{byFile: map[string]string{}, label: deviceLabel}

func (n *installationName) get(file string, create bool) string {
	if file == "" {
		return ""
	}
	name, missing := n.known(file)
	if name != "" || !missing || !create {
		return name
	}
	// Not under the mutex: the account can be waiting for this name itself.
	label := n.label()

	n.mu.Lock()
	defer n.mu.Unlock()
	if name := n.byFile[file]; name != "" {
		return name // made by another caller meanwhile
	}
	name = makeInstallationName(label)
	if name == "" || writeNameFile(file, name) != nil {
		return "" // a name that cannot be kept would change every time
	}
	n.byFile[file] = name
	return name
}

// known returns the name kept in file, and whether none was made yet.
func (n *installationName) known(file string) (name string, missing bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if name := n.byFile[file]; name != "" {
		return name, false
	}
	data, err := os.ReadFile(file)
	if err != nil {
		return "", os.IsNotExist(err)
	}
	if name = strings.TrimSpace(string(data)); name != "" {
		n.byFile[file] = name
	}
	return name, name == ""
}

func makeInstallationName(label string) string {
	id := make([]byte, 2)
	if _, err := rand.Read(id); err != nil {
		return ""
	}
	label = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, label)
	if runes := []rune(strings.TrimSpace(label)); len(runes) > 48 {
		label = string(runes[:48])
	}
	if label = strings.TrimSpace(label); label == "" {
		label = map[string]string{"android": "Android", "ios": "iPhone"}[runtime.GOOS]
	}
	if label == "" {
		label = "Device"
	}
	return label + "-" + hex.EncodeToString(id)
}

func writeNameFile(file, name string) error {
	if err := os.MkdirAll(filepath.Dir(file), 0o700); err != nil {
		return err
	}
	tmp := file + ".tmp"
	if err := os.WriteFile(tmp, []byte(name+"\n"), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, file)
}

var (
	configuredLabelMu sync.Mutex
	configuredLabel   string
)

// deviceLabel is the name the app gave (SyncterConfigure), else the one this
// device has in the account's device list.
func deviceLabel() string {
	configuredLabelMu.Lock()
	label := configuredLabel
	configuredLabelMu.Unlock()
	if label != "" {
		return label
	}
	status, err := accountService().Status()
	if err != nil || !status.SignedIn {
		return ""
	}
	return accountService().DeviceNames()[status.DeviceID]
}
