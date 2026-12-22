//go:build !js

package engine

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// A phone backs up its apps to iCloud or Google. The data folder of Syncter is
// left out of that: its keys open only on this phone, its lists name files of
// the encrypted backups, and the state of its folder syncs would be wrong on a
// phone with other files. The system backs up a small copy instead, which holds
// the settings and lists another phone can use. Without an account the copy
// also holds the vault, which the recovery key opens. With an account the new
// phone signs in and gets its keys from there.

var (
	phoneCopyMu  sync.Mutex
	phoneCopyDir string // empty on a computer
)

const phoneCopyDatabase, phoneCopyVault = "syncter.sqlite", "syncter-vault.json"

// PhoneCopyWrite brings the copy for the phone's own backup up to date. The app
// calls it when it goes to the background. Without a vault that is open it
// changes nothing: a phone that was just set up from its backup must not lose
// the vault it still has to open. Output: {"written": true}.
func PhoneCopyWrite(string) string {
	written, err := writePhoneCopy()
	if err != nil {
		debuglog.Printf("phone copy: %v", err)
		return encodeResponse(false, nil, "The copy for this phone's backup could not be written.", "PHONE_COPY_FAILED")
	}
	return encodeResponse(true, map[string]any{"written": written}, "", "")
}

func writePhoneCopy() (bool, error) {
	phoneCopyMu.Lock()
	defer phoneCopyMu.Unlock()
	v := currentKeyVault()
	if phoneCopyDir == "" || v == nil || !v.Unlocked() {
		return false, nil
	}
	account, err := accountService().Status()
	if err != nil {
		return false, err
	}
	// A vault whose recovery key nobody saved could not be opened again.
	withVault := !account.SignedIn && !keyStore().RecoveryPending()
	if err := os.MkdirAll(phoneCopyDir, 0o700); err != nil {
		return false, err
	}
	vaultCopy := filepath.Join(phoneCopyDir, phoneCopyVault)
	if withVault {
		err = replaceCopy(vaultCopy, func(tmp string) error { return copyPrivateFile(v.Path, tmp) })
	} else if err = os.Remove(vaultCopy); errors.Is(err, fs.ErrNotExist) {
		err = nil
	}
	if err != nil {
		return false, err
	}
	err = replaceCopy(filepath.Join(phoneCopyDir, phoneCopyDatabase), func(tmp string) error {
		return store.WritePhoneCopy(appdirs.DatabasePath(), tmp)
	})
	return err == nil, err
}

// restorePhoneCopy fills the data folder of a new phone from the copy its backup
// brought. A phone that has a database keeps everything as it is. The database
// comes last: until it is there, the next start tries again.
func restorePhoneCopy() error {
	phoneCopyMu.Lock()
	defer phoneCopyMu.Unlock()
	from := filepath.Join(phoneCopyDir, phoneCopyDatabase)
	if phoneCopyDir == "" || exists(appdirs.DatabasePath()) || !exists(from) {
		return nil
	}
	st, err := store.Open(from) // refuses a copy this version cannot read
	if err != nil {
		return err
	}
	readOnly := st.ReadOnly
	st.Close()
	if readOnly {
		return errors.New("a newer Syncter wrote the copy")
	}
	if err := os.MkdirAll(appdirs.DataDir(), 0o700); err != nil {
		return err
	}
	if vaultCopy := filepath.Join(phoneCopyDir, phoneCopyVault); exists(vaultCopy) && !exists(appdirs.VaultPath()) {
		if err := replaceCopy(appdirs.VaultPath(), func(tmp string) error { return copyPrivateFile(vaultCopy, tmp) }); err != nil {
			return err
		}
	}
	return replaceCopy(appdirs.DatabasePath(), func(tmp string) error { return copyPrivateFile(from, tmp) })
}

// replaceCopy lets write fill a file beside path and then puts it in place, so
// path is always whole.
func replaceCopy(path string, write func(tmp string) error) error {
	tmp := path + ".new"
	if err := os.Remove(tmp); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	if err := write(tmp); err != nil {
		os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, path)
}

func copyPrivateFile(from, to string) error {
	raw, err := os.ReadFile(from)
	if err != nil {
		return err
	}
	return os.WriteFile(to, raw, 0o600)
}

func exists(path string) bool {
	_, err := os.Stat(path)
	return !errors.Is(err, fs.ErrNotExist)
}
