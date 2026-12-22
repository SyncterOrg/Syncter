// Package vault implements the Syncter encrypted vault file: JSON data sealed with
// a random vault key (AES-256-GCM), and the same key wrapped under the recovery key.
// The vault key itself is never in the file; the device keeps it.
package vault

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"time"
)

// Error is the error type returned by this package. Code is a stable
// machine-readable identifier; Message is safe to show to a user.
type Error struct {
	Code    string
	Message string
}

// Error implements the error interface.
func (e *Error) Error() string { return e.Message }

// Envelope is an AES-256-GCM sealed value. Every field is standard base64
// with padding. CipherText holds the ciphertext without the 16-byte tag; the
// tag lives in Mac.
type Envelope struct {
	Nonce      string `json:"nonce"`
	CipherText string `json:"cipherText"`
	Mac        string `json:"mac"`
}

// Record is the serialized vault file. Only envelopes and ciphertext are
// stored on disk.
type Record struct {
	Version      int      `json:"version"`
	Generation   int      `json:"generation"`
	DataEnvelope Envelope `json:"dataEnvelope"`
	// RecoveryEnvelope wraps the vault key under the recovery key, so the vault
	// reopens on a device that lost its key.
	RecoveryEnvelope Envelope `json:"recoveryEnvelope"`
	UpdatedAt        string   `json:"updatedAt"`
}

// Data is the decrypted vault payload. It is never written to disk in
// plaintext. Both maps are non-nil after a decode.
type Data struct {
	BackupKeys map[string]string `json:"backupKeys"`
	Settings   map[string]any    `json:"settings"`
}

const (
	// recordVersion is the only vault file version this build reads and writes.
	recordVersion   = 1
	updatedAtLayout = "2006-01-02T15:04:05.000Z"
	gcmNonceSize    = 12
	gcmTagSize      = 16
)

func errBadCredentials() *Error {
	return &Error{
		Code:    "vault_bad_credentials",
		Message: "That key does not open this vault.",
	}
}

func errCorrupt() *Error {
	return &Error{
		Code:    "vault_corrupt",
		Message: "Could not read the encrypted vault.",
	}
}

func errLocked() *Error {
	return &Error{Code: "vault_locked", Message: "Unlock your vault first."}
}

func errUninitialized() *Error {
	return &Error{
		Code:    "vault_uninitialized",
		Message: "No vault is set up on this device.",
	}
}

func errNewer() *Error {
	return &Error{
		Code:    "vault_newer_version",
		Message: "A newer version of Syncter was used on this device. Update Syncter to open the vault. Your data has not been changed.",
	}
}

func randomBytes(n int) []byte {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(fmt.Sprintf("vault: crypto/rand failed: %v", err))
	}
	return b
}

// marshalJSON encodes v without HTML escaping and without a trailing newline.
func marshalJSON(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimRight(buf.Bytes(), "\n"), nil
}

func encrypt(key, plainText []byte) (Envelope, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return Envelope{}, errCorrupt()
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return Envelope{}, errCorrupt()
	}
	nonce := make([]byte, gcmNonceSize)
	if _, err := rand.Read(nonce); err != nil {
		return Envelope{}, fmt.Errorf("vault: nonce generation failed: %w", err)
	}
	sealed := gcm.Seal(nil, nonce, plainText, nil)
	cipherText := sealed[:len(sealed)-gcmTagSize]
	mac := sealed[len(sealed)-gcmTagSize:]
	return Envelope{
		Nonce:      base64.StdEncoding.EncodeToString(nonce),
		CipherText: base64.StdEncoding.EncodeToString(cipherText),
		Mac:        base64.StdEncoding.EncodeToString(mac),
	}, nil
}

func decrypt(key []byte, envelope *Envelope) ([]byte, error) {
	nonce, err := base64.StdEncoding.DecodeString(envelope.Nonce)
	if err != nil {
		return nil, errCorrupt()
	}
	cipherText, err := base64.StdEncoding.DecodeString(envelope.CipherText)
	if err != nil {
		return nil, errCorrupt()
	}
	mac, err := base64.StdEncoding.DecodeString(envelope.Mac)
	if err != nil {
		return nil, errCorrupt()
	}
	if len(nonce) != gcmNonceSize || len(mac) != gcmTagSize {
		return nil, errCorrupt()
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, errCorrupt()
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, errCorrupt()
	}
	sealed := make([]byte, 0, len(cipherText)+len(mac))
	sealed = append(sealed, cipherText...)
	sealed = append(sealed, mac...)
	plainText, err := gcm.Open(nil, nonce, sealed, nil)
	if err != nil {
		return nil, errBadCredentials()
	}
	return plainText, nil
}

func decryptData(vaultKey []byte, envelope *Envelope) (*Data, error) {
	plainText, err := decrypt(vaultKey, envelope)
	if err != nil {
		return nil, err
	}
	trimmed := bytes.TrimSpace(plainText)
	if len(trimmed) == 0 || trimmed[0] != '{' {
		return nil, errCorrupt()
	}
	data := &Data{}
	if err := json.Unmarshal(trimmed, data); err != nil {
		return nil, errCorrupt()
	}
	if data.BackupKeys == nil {
		data.BackupKeys = map[string]string{}
	}
	if data.Settings == nil {
		data.Settings = map[string]any{}
	}
	return data, nil
}

// GenerateBackupKey returns a fresh random 256-bit restic password.
func GenerateBackupKey() string {
	return base64.RawURLEncoding.EncodeToString(randomBytes(32))
}

// DecodeRecord parses a vault record. A record of a newer version is refused with
// its own error: it is a good vault that only a newer Syncter can read.
func DecodeRecord(raw []byte) (*Record, error) {
	// The version is read on its own: the other fields of a newer record may have
	// types this build does not know.
	var head struct {
		Version int `json:"version"`
	}
	if err := json.Unmarshal(raw, &head); err != nil {
		return nil, fmt.Errorf("vault: decode record: %w", err)
	}
	if head.Version > recordVersion {
		return nil, errNewer()
	}
	rec := &Record{}
	if err := json.Unmarshal(raw, rec); err != nil {
		return nil, fmt.Errorf("vault: decode record: %w", err)
	}
	if rec.Version != recordVersion {
		return nil, errCorrupt()
	}
	return rec, nil
}

// Load reads the vault record at path, falling back to the previous
// generation at path+".bak" when the vault file is missing or damaged. When neither
// decodes it reports the vault as uninitialized. A vault of a newer version ends the
// search: its backup copy may still have this version, and must not replace it.
func Load(path string) (*Record, error) {
	if rec, err := readRecord(path); err == nil || isNewer(err) {
		return rec, err
	}
	rec, err := readRecord(path + ".bak")
	if err != nil && !isNewer(err) {
		return nil, errUninitialized()
	}
	return rec, err
}

func isNewer(err error) bool {
	var verr *Error
	return errors.As(err, &verr) && verr.Code == errNewer().Code
}

// readRecord reads one vault file. Windows refuses that for the moment in which
// another program holds the file, so it tries again for half a second.
func readRecord(name string) (*Record, error) {
	raw, err := os.ReadFile(name)
	for i := 0; err != nil && !os.IsNotExist(err) && runtime.GOOS == "windows" && i < 20; i++ {
		time.Sleep(25 * time.Millisecond)
		raw, err = os.ReadFile(name)
	}
	if err != nil {
		return nil, fmt.Errorf("vault: read vault file: %w", err)
	}
	return DecodeRecord(raw)
}

// Save writes the record atomically: a temp file is written and synced, the
// previous generation is copied to path+".bak", then the temp file is renamed
// over path.
func Save(path string, r *Record) error {
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return fmt.Errorf("vault: create directory: %w", err)
	}
	raw, err := marshalJSON(r)
	if err != nil {
		return fmt.Errorf("vault: encode record: %w", err)
	}
	tmp := path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0600)
	if err != nil {
		return fmt.Errorf("vault: create temp file: %w", err)
	}
	if _, err := f.Write(raw); err != nil {
		f.Close()
		return fmt.Errorf("vault: write temp file: %w", err)
	}
	if err := f.Sync(); err != nil {
		f.Close()
		return fmt.Errorf("vault: sync temp file: %w", err)
	}
	if err := f.Close(); err != nil {
		return fmt.Errorf("vault: close temp file: %w", err)
	}
	if data, readErr := os.ReadFile(path); readErr == nil {
		// Only a readable vault becomes the backup copy, so a damaged file never
		// replaces the last good one. A backup is best effort; the temp file is
		// still intact.
		if _, decodeErr := DecodeRecord(data); decodeErr == nil {
			_ = os.WriteFile(path+".bak", data, 0600)
		}
	}
	if err := replaceFile(tmp, path); err != nil {
		return fmt.Errorf("vault: replace vault file: %w", err)
	}
	return nil
}

// replaceFile renames tmp over path. Windows refuses that for the moment in which
// another process reads path, so it tries again for half a second.
func replaceFile(tmp, path string) error {
	err := os.Rename(tmp, path)
	for i := 0; err != nil && runtime.GOOS == "windows" && i < 20; i++ {
		time.Sleep(25 * time.Millisecond)
		err = os.Rename(tmp, path)
	}
	return err
}

// Vault is a local encrypted vault. The device's vault key unlocks it; the vault
// holds the random per-backup restic passwords and other secrets. It is safe for use
// from several goroutines.
type Vault struct {
	Path string

	// mu guards the fields below. Writers replace record and data, never change
	// them in place.
	mu     sync.RWMutex
	record *Record
	key    []byte
	data   *Data
}

// openRecord opens a loaded record with the raw 32-byte vault key, of which the vault
// keeps a copy.
func openRecord(path string, rec *Record, vaultKey []byte) (*Vault, error) {
	if len(vaultKey) != 32 {
		return nil, errCorrupt()
	}
	data, err := decryptData(vaultKey, &rec.DataEnvelope)
	if err != nil {
		return nil, err
	}
	return &Vault{Path: path, record: rec, key: append([]byte(nil), vaultKey...), data: data}, nil
}

// UnlockWithKey loads the vault at path under the cross-process vault file
// lock and unlocks it with the raw 32-byte vault key. The key and plaintext
// live only in memory.
func UnlockWithKey(path string, vaultKey []byte) (*Vault, error) {
	unlock, err := lockVault(path)
	if err != nil {
		return nil, err
	}
	defer unlock()
	rec, err := Load(path)
	if err != nil {
		return nil, err
	}
	return openRecord(path, rec, vaultKey)
}

// KeyCopy returns a copy of the in-memory vault key, or nil when locked.
// Callers must not log it or persist it in plaintext.
func (v *Vault) KeyCopy() []byte {
	if v == nil {
		return nil
	}
	v.mu.RLock()
	defer v.mu.RUnlock()
	if v.key == nil {
		return nil
	}
	return append([]byte(nil), v.key...)
}

// Unlocked reports whether the vault key and data are held in memory.
func (v *Vault) Unlocked() bool {
	v.mu.RLock()
	defer v.mu.RUnlock()
	return v.unlocked()
}

func (v *Vault) unlocked() bool {
	return v.key != nil && v.data != nil
}

// Lock drops the decrypted vault from memory.
func (v *Vault) Lock() {
	v.mu.Lock()
	defer v.mu.Unlock()
	for i := range v.key {
		v.key[i] = 0
	}
	v.key = nil
	v.data = nil
}

// BackupKey returns the stored restic password for a repository.
func (v *Vault) BackupKey(repositoryID string) (string, bool) {
	v.mu.RLock()
	defer v.mu.RUnlock()
	if v.data == nil {
		return "", false
	}
	value, ok := v.data.BackupKeys[repositoryID]
	return value, ok
}

// BackupKeys returns a copy of all stored restic passwords.
func (v *Vault) BackupKeys() map[string]string {
	v.mu.RLock()
	defer v.mu.RUnlock()
	out := make(map[string]string)
	if v.data != nil {
		for id, value := range v.data.BackupKeys {
			out[id] = value
		}
	}
	return out
}

// SetBackupKey stores a restic password for a repository.
func (v *Vault) SetBackupKey(repositoryID, password string) error {
	return v.update(func(rec *Record, data *Data, key []byte) (bool, error) {
		data.BackupKeys[repositoryID] = password
		return true, nil
	})
}

// RemoveBackupKey deletes the stored restic password for a repository.
func (v *Vault) RemoveBackupKey(repositoryID string) error {
	return v.update(func(rec *Record, data *Data, key []byte) (bool, error) {
		delete(data.BackupKeys, repositoryID)
		return true, nil
	})
}

// ErrNoChange ends an EditData that has nothing to write.
var ErrNoChange = errors.New("vault: nothing to change")

// EditData applies edit to the vault data as it is stored now and saves it in one
// write, so several changes land together or not at all and nothing another
// writer stored is lost. An error from edit writes nothing; ErrNoChange does so
// without failing. edit replaces the values of settings and never changes one in
// place, and must not call methods of v.
func (v *Vault) EditData(edit func(d *Data) error) error {
	err := v.update(func(rec *Record, data *Data, key []byte) (bool, error) {
		return true, edit(data)
	})
	if errors.Is(err, ErrNoChange) {
		return nil
	}
	return err
}

// Setting returns a stored setting. The second result is false when the key
// is absent or the vault is locked.
func (v *Vault) Setting(key string) (any, bool) {
	v.mu.RLock()
	defer v.mu.RUnlock()
	if v.data == nil {
		return nil, false
	}
	value, ok := v.data.Settings[key]
	return value, ok
}

// SetSetting stores a setting. A nil value removes the key.
func (v *Vault) SetSetting(key string, value any) error {
	return v.update(func(rec *Record, data *Data, _ []byte) (bool, error) {
		if value == nil {
			delete(data.Settings, key)
		} else {
			data.Settings[key] = value
		}
		return true, nil
	})
}

// Refresh re-reads the vault so keys another process (the desktop app) wrote
// since this one unlocked it become visible. A long-running daemon calls it
// before each round of work.
func (v *Vault) Refresh() error {
	// The rename in Save is atomic, so a read needs no file lock. The process
	// lock keeps an older read from replacing the result of a write.
	unlock := lockInProcess(v.Path)
	defer unlock()
	v.mu.Lock()
	defer v.mu.Unlock()
	return v.reload()
}

// reload adopts the vault on disk when it differs from the one in memory. A
// replacement vault can start at the same generation; its data envelope
// still has a different nonce. The caller holds v.mu.
func (v *Vault) reload() error {
	if !v.unlocked() {
		return errLocked()
	}
	disk, err := readRecord(v.Path)
	var unread *fs.PathError
	if errors.As(err, &unread) && !os.IsNotExist(unread) {
		// The file is there and may be newer than what is in memory. Its backup
		// copy is older, so taking that would undo the last write.
		return err
	}
	if err != nil {
		if disk, err = Load(v.Path); err != nil {
			return err
		}
		if disk.Generation < v.record.Generation {
			return nil // the backup copy of a damaged file: memory is newer
		}
	}
	if disk.Generation == v.record.Generation && disk.DataEnvelope.Nonce == v.record.DataEnvelope.Nonce {
		return nil
	}
	data, err := decryptData(v.key, &disk.DataEnvelope)
	if err != nil {
		return &Error{
			Code:    "vault_conflict",
			Message: "The vault was replaced on disk; unlock it again.",
		}
	}
	v.record = disk
	v.data = data
	return nil
}

// processLocks holds one mutex per vault path. File locks keep other processes
// out, but every goroutine of one process gets them at once.
var processLocks sync.Map

// processLock returns this process's mutex for path.
func processLock(path string) *sync.Mutex {
	if abs, err := filepath.Abs(path); err == nil {
		path = abs
	}
	mu, _ := processLocks.LoadOrStore(filepath.Clean(path), &sync.Mutex{})
	return mu.(*sync.Mutex)
}

// lockInProcess takes this process's lock on the vault at path.
func lockInProcess(path string) (unlock func()) {
	mu := processLock(path)
	mu.Lock()
	return mu.Unlock
}

// lockVault takes the exclusive lock on the vault at path, in this process and
// across processes, and returns the release function. It is not re-entrant. The
// lock file is opened once per operation because closing any descriptor of a file
// drops this process's fcntl locks on it.
func lockVault(path string) (unlock func(), err error) {
	release := lockInProcess(path)
	defer func() {
		if err != nil {
			release()
		}
	}()
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return nil, fmt.Errorf("vault: create directory: %w", err)
	}
	f, err := os.OpenFile(path+".lock", os.O_RDWR|os.O_CREATE, 0600)
	if err != nil {
		return nil, fmt.Errorf("vault: open lock file: %w", err)
	}
	if err := lockFile(f); err != nil {
		f.Close()
		return nil, fmt.Errorf("vault: lock vault file: %w", err)
	}
	return func() {
		_ = unlockFile(f)
		_ = f.Close()
		release()
	}, nil
}

// LockBeside takes the lock called name that belongs to the vault at path, in this
// process and across processes. It does not hold the vault itself, so the vault can
// be read and written meanwhile. It waits at most wait and then goes on without the
// lock. The returned function releases it.
func LockBeside(path, name string, wait time.Duration) (unlock func()) {
	path += "." + name + ".lock"
	deadline := time.Now().Add(wait)
	patient := func(try func() bool) bool {
		for !try() {
			if !time.Now().Before(deadline) {
				return false
			}
			time.Sleep(50 * time.Millisecond)
		}
		return true
	}
	mu := processLock(path)
	if !patient(mu.TryLock) {
		return func() {}
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return mu.Unlock
	}
	locked := patient(func() bool { return tryLockFile(f) == nil })
	return func() {
		if locked {
			_ = unlockFile(f)
		}
		_ = f.Close()
		mu.Unlock()
	}
}

// SetAside renames the vault at path and its backup copy to
// "<name>.<yyyymmdd-hhmmss>.old", so a new vault can be made in its place. It
// deletes nothing. A missing file is skipped.
func SetAside(path string) error {
	unlock, err := lockVault(path)
	if err != nil {
		return err
	}
	defer unlock()
	stamp := time.Now().Format("20060102-150405")
	// The backup copy goes first: with the vault file gone, Load would answer
	// from the backup copy.
	for _, name := range []string{path + ".bak", path} {
		err := os.Rename(name, fmt.Sprintf("%s.%s.old", name, stamp))
		if err != nil && !os.IsNotExist(err) {
			return fmt.Errorf("vault: set the vault aside: %w", err)
		}
	}
	return nil
}

// update applies mutate on top of the newest vault on disk under the vault
// lock. Another process (the desktop app) may have written the vault since this
// one loaded it; its changes are kept. mutate gets the vault key, which it must
// not keep, and must not call methods of v.
func (v *Vault) update(mutate func(rec *Record, data *Data, key []byte) (dataChanged bool, err error)) error {
	unlock, err := lockVault(v.Path)
	if err != nil {
		return err
	}
	defer unlock()
	v.mu.Lock()
	defer v.mu.Unlock()
	if err := v.reload(); err != nil {
		return err
	}
	next := *v.record
	data := v.data.Clone()
	changed, err := mutate(&next, data, v.key)
	if err != nil {
		return err
	}
	if changed {
		raw, err := marshalJSON(data)
		if err != nil {
			return err
		}
		envelope, err := encrypt(v.key, raw)
		if err != nil {
			return err
		}
		next.DataEnvelope = envelope
	}
	next.Generation = v.record.Generation + 1
	next.UpdatedAt = time.Now().UTC().Format(updatedAtLayout)
	if err := Save(v.Path, &next); err != nil {
		return err
	}
	v.record = &next
	v.data = data
	return nil
}

// Clone copies the two maps. The values of settings are shared, so they are
// replaced and never changed in place.
func (d *Data) Clone() *Data {
	out := &Data{
		BackupKeys: make(map[string]string, len(d.BackupKeys)),
		Settings:   make(map[string]any, len(d.Settings)),
	}
	for id, value := range d.BackupKeys {
		out.BackupKeys[id] = value
	}
	for key, value := range d.Settings {
		out.Settings[key] = value
	}
	return out
}
