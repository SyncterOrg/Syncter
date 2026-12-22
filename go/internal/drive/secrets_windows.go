//go:build windows

package drive

import (
	"errors"
	"os"
	"path/filepath"
	"unsafe"

	"golang.org/x/sys/windows"
)

// secretFileName holds the DPAPI-encrypted secret in the data folder.
const secretFileName = "drive-secret.bin"

// cryptUIForbidden stops DPAPI from showing a prompt.
const cryptUIForbidden = 0x1

// dataBlob is the Win32 DATA_BLOB.
type dataBlob struct {
	cbData uint32
	pbData *byte
}

var (
	crypt32                = windows.NewLazySystemDLL("crypt32.dll")
	procCryptProtectData   = crypt32.NewProc("CryptProtectData")
	procCryptUnprotectData = crypt32.NewProc("CryptUnprotectData")
)

// dpapiSecrets keeps the secret encrypted with the user's DPAPI key. Only this
// user on this computer can read it back.
type dpapiSecrets struct{ dir string }

// NewSecrets returns the Windows storage: a DPAPI-encrypted file in dataDir.
func NewSecrets(dataDir string) Secrets { return dpapiSecrets{dir: dataDir} }

func (s dpapiSecrets) path() string { return filepath.Join(s.dir, secretFileName) }

func (s dpapiSecrets) Load() (string, bool, error) {
	sealed, err := os.ReadFile(s.path())
	if errors.Is(err, os.ErrNotExist) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	plain, err := unprotect(sealed)
	if err != nil {
		return "", false, errors.New("the drive secret could not be decrypted")
	}
	return string(plain), len(plain) > 0, nil
}

func (s dpapiSecrets) Save(secret string) error {
	sealed, err := protect([]byte(secret))
	if err != nil {
		return err
	}
	if err := os.MkdirAll(s.dir, 0o700); err != nil {
		return err
	}
	return writeFileAtomic(s.path(), sealed)
}

func (s dpapiSecrets) Delete() error {
	err := os.Remove(s.path())
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

func protect(plain []byte) ([]byte, error) {
	return callDPAPI(procCryptProtectData, plain)
}

func unprotect(sealed []byte) ([]byte, error) {
	return callDPAPI(procCryptUnprotectData, sealed)
}

// callDPAPI runs CryptProtectData or CryptUnprotectData on data and copies the
// result out of the buffer DPAPI allocates.
func callDPAPI(proc *windows.LazyProc, data []byte) ([]byte, error) {
	if len(data) == 0 {
		return nil, errors.New("no data")
	}
	in := dataBlob{cbData: uint32(len(data)), pbData: &data[0]}
	var out dataBlob
	r, _, err := proc.Call(
		uintptr(unsafe.Pointer(&in)), 0, 0, 0, 0,
		cryptUIForbidden,
		uintptr(unsafe.Pointer(&out)),
	)
	if r == 0 {
		return nil, err
	}
	defer windows.LocalFree(windows.Handle(unsafe.Pointer(out.pbData)))
	result := make([]byte, out.cbData)
	copy(result, unsafe.Slice(out.pbData, out.cbData))
	return result, nil
}
