// Package vault implements the Syncter encrypted vault file format: an
// Argon2id-wrapped AES-256-GCM vault key, an encrypted JSON data envelope,
// and an optional recovery-code envelope. It is byte-compatible with the Dart
// implementation in frontend/lib/src/core/vault.
package vault

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"golang.org/x/crypto/argon2"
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

// Passkey stores a passkey-wrapped vault key.
type Passkey struct {
	CredentialID string   `json:"credentialId"`
	RPID         string   `json:"rpId"`
	PRFSalt      string   `json:"prfSalt"`
	Envelope     Envelope `json:"envelope"`
}

// Record is the serialized vault file. Only envelopes and ciphertext are
// stored on disk.
type Record struct {
	Version          int       `json:"version"`
	Generation       int       `json:"generation"`
	KDF              string    `json:"kdf"`
	MemoryKiB        int       `json:"memoryKib"`
	Iterations       int       `json:"iterations"`
	Parallelism      int       `json:"parallelism"`
	Salt             string    `json:"salt"`
	RecoverySalt     string    `json:"recoverySalt,omitempty"`
	PasswordEnvelope Envelope  `json:"passwordEnvelope"`
	DataEnvelope     Envelope  `json:"dataEnvelope"`
	RecoveryEnvelope *Envelope `json:"recoveryEnvelope,omitempty"`
	Passkey          *Passkey  `json:"passkey,omitempty"`
	PasskeyOnly      bool      `json:"passkeyOnly,omitempty"`
	// Passwordless vaults have no password envelope: the vault key comes from
	// the OS secure storage. DeviceRecovery wraps the same key under the
	// recovery key, so the vault reopens on a new device.
	Passwordless   bool      `json:"passwordless,omitempty"`
	DeviceRecovery *Envelope `json:"deviceRecovery,omitempty"`
	UpdatedAt      string    `json:"updatedAt,omitempty"`
}

// Data is the decrypted vault payload. It is never written to disk in
// plaintext. Both maps are non-nil after a decode.
type Data struct {
	BackupKeys map[string]string `json:"backupKeys"`
	Settings   map[string]any    `json:"settings"`
}

// KDFParams are the Argon2id parameters used to derive key-encryption keys.
type KDFParams struct {
	MemoryKiB   int
	Iterations  int
	Parallelism int
}

// DefaultKDF matches the Dart defaults: 19 MiB, 2 iterations, 1 thread.
var DefaultKDF = KDFParams{19456, 2, 1}

// TestKDF are fast settings for tests only.
var TestKDF = KDFParams{64, 1, 1}

const (
	crockfordAlphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
	updatedAtLayout   = "2006-01-02T15:04:05.000Z"
	gcmNonceSize      = 12
	gcmTagSize        = 16
)

var recoveryPattern = regexp.MustCompile(`^[0-9A-HJKMNP-TV-Z]{36}$`)

func errBadCredentials() *Error {
	return &Error{
		Code:    "vault_bad_credentials",
		Message: "That password or recovery code is incorrect.",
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

func randomBytes(n int) []byte {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(fmt.Sprintf("vault: crypto/rand failed: %v", err))
	}
	return b
}

// marshalJSON encodes v the way Dart's jsonEncode does: no HTML escaping and
// no trailing newline.
func marshalJSON(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimRight(buf.Bytes(), "\n"), nil
}

func deriveKek(password string, salt []byte, params KDFParams) []byte {
	return argon2.IDKey(
		[]byte(password),
		salt,
		uint32(params.Iterations),
		uint32(params.MemoryKiB),
		uint8(params.Parallelism),
		32,
	)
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

func encodeCrockford(data []byte) string {
	var buf strings.Builder
	var value uint64
	var bits uint
	for _, b := range data {
		value = (value << 8) | uint64(b)
		bits += 8
		for bits >= 5 {
			bits -= 5
			buf.WriteByte(crockfordAlphabet[(value>>bits)&31])
		}
	}
	if bits > 0 {
		buf.WriteByte(crockfordAlphabet[(value<<(5-bits))&31])
	}
	return buf.String()
}

func formatCode(code string) string {
	groups := make([]string, 0, (len(code)+3)/4)
	for i := 0; i < len(code); i += 4 {
		end := i + 4
		if end > len(code) {
			end = len(code)
		}
		groups = append(groups, code[i:end])
	}
	return strings.Join(groups, "-")
}

// NewRecoveryCode returns a 32-character Crockford code plus a 4-character
// checksum, grouped by 4.
func NewRecoveryCode() string {
	raw := encodeCrockford(randomBytes(20))
	sum := sha256.Sum256([]byte(raw))
	checksum := encodeCrockford(sum[:])[:4]
	return formatCode(raw + checksum)
}

// NormalizeRecoveryCode accepts dashes, spaces, lower case and common
// Crockford substitutions. It returns the code grouped by 4.
func NormalizeRecoveryCode(input string) (string, error) {
	var buf strings.Builder
	for _, r := range strings.ToUpper(input) {
		if r == '-' || unicode.IsSpace(r) {
			continue
		}
		buf.WriteRune(r)
	}
	normalized := buf.String()
	normalized = strings.ReplaceAll(normalized, "O", "0")
	normalized = strings.ReplaceAll(normalized, "I", "1")
	normalized = strings.ReplaceAll(normalized, "L", "1")
	normalized = strings.ReplaceAll(normalized, "U", "V")
	if !recoveryPattern.MatchString(normalized) {
		return "", &Error{
			Code:    "recovery_bad_code",
			Message: "That recovery code is not valid.",
		}
	}
	raw := normalized[:32]
	checksum := normalized[32:]
	sum := sha256.Sum256([]byte(raw))
	expected := encodeCrockford(sum[:])[:4]
	if checksum != expected {
		return "", &Error{
			Code:    "recovery_bad_checksum",
			Message: "That recovery code is not valid.",
		}
	}
	return formatCode(normalized), nil
}

// GenerateBackupKey returns a fresh random 256-bit restic password.
func GenerateBackupKey() string {
	return base64.RawURLEncoding.EncodeToString(randomBytes(32))
}

// DecodeRecord parses a vault record and applies the Dart fromJson defaults
// for missing or zero fields.
func DecodeRecord(raw []byte) (*Record, error) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || trimmed[0] != '{' {
		return nil, fmt.Errorf("vault: record is not a JSON object")
	}
	rec := &Record{}
	if err := json.Unmarshal(trimmed, rec); err != nil {
		return nil, fmt.Errorf("vault: decode record: %w", err)
	}
	if rec.Version == 0 {
		rec.Version = 1
	}
	if rec.Generation == 0 {
		rec.Generation = 1
	}
	if rec.KDF == "" {
		rec.KDF = "argon2id"
	}
	if rec.MemoryKiB == 0 {
		rec.MemoryKiB = 19456
	}
	if rec.Iterations == 0 {
		rec.Iterations = 2
	}
	if rec.Parallelism == 0 {
		rec.Parallelism = 1
	}
	return rec, nil
}

// Load reads the vault record at path, falling back to the previous
// generation at path+".bak". When neither decodes it reports the vault as
// uninitialized.
func Load(path string) (*Record, error) {
	if raw, err := os.ReadFile(path); err == nil {
		if rec, decodeErr := DecodeRecord(raw); decodeErr == nil {
			return rec, nil
		}
	}
	if raw, err := os.ReadFile(path + ".bak"); err == nil {
		if rec, decodeErr := DecodeRecord(raw); decodeErr == nil {
			return rec, nil
		}
	}
	return nil, errUninitialized()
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
	if _, err := os.Stat(path); err == nil {
		if data, readErr := os.ReadFile(path); readErr == nil {
			// A backup is best effort; the temp file is still intact.
			_ = os.WriteFile(path+".bak", data, 0600)
		}
	}
	if err := os.Rename(tmp, path); err != nil {
		return fmt.Errorf("vault: replace vault file: %w", err)
	}
	return nil
}

// Vault is a local encrypted vault. One password (or a recovery code) unlocks
// it; the vault holds the random per-backup restic passwords and other
// secrets.
type Vault struct {
	Path   string
	Record *Record
	key    []byte
	data   *Data
}

// Open loads the vault at path. The Load error is returned unchanged.
func Open(path string) (*Vault, error) {
	rec, err := Load(path)
	if err != nil {
		return nil, err
	}
	return &Vault{Path: path, Record: rec}, nil
}

// Create makes a new vault at path and leaves it unlocked. It refuses to
// overwrite an existing file. The returned string is the recovery code, or ""
// when withRecovery is false.
func Create(path, password string, withRecovery bool, params KDFParams) (*Vault, string, error) {
	unlock, err := lockVault(path)
	if err != nil {
		return nil, "", err
	}
	defer unlock()
	if _, err := os.Stat(path); err == nil {
		return nil, "", &Error{
			Code:    "vault_exists",
			Message: "A vault already exists on this device.",
		}
	}
	if err := validatePassword(password); err != nil {
		return nil, "", err
	}
	salt := randomBytes(16)
	kek := deriveKek(password, salt, params)
	vaultKey := randomBytes(32)
	data := &Data{
		BackupKeys: map[string]string{},
		Settings:   map[string]any{},
	}
	passwordEnvelope, err := encrypt(kek, vaultKey)
	if err != nil {
		return nil, "", err
	}
	dataJSON, err := marshalJSON(data)
	if err != nil {
		return nil, "", err
	}
	dataEnvelope, err := encrypt(vaultKey, dataJSON)
	if err != nil {
		return nil, "", err
	}
	rec := &Record{
		Version:          1,
		Generation:       1,
		KDF:              "argon2id",
		MemoryKiB:        params.MemoryKiB,
		Iterations:       params.Iterations,
		Parallelism:      params.Parallelism,
		Salt:             base64.StdEncoding.EncodeToString(salt),
		PasswordEnvelope: passwordEnvelope,
		DataEnvelope:     dataEnvelope,
		UpdatedAt:        time.Now().UTC().Format(updatedAtLayout),
	}
	recoveryCode := ""
	if withRecovery {
		recoverySalt := randomBytes(16)
		code := NewRecoveryCode()
		normalized, err := NormalizeRecoveryCode(code)
		if err != nil {
			return nil, "", err
		}
		recoveryKek := deriveKek(normalized, recoverySalt, params)
		recoveryEnvelope, err := encrypt(recoveryKek, vaultKey)
		if err != nil {
			return nil, "", err
		}
		rec.RecoverySalt = base64.StdEncoding.EncodeToString(recoverySalt)
		rec.RecoveryEnvelope = &recoveryEnvelope
		recoveryCode = code
	}
	if err := Save(path, rec); err != nil {
		return nil, "", err
	}
	return &Vault{Path: path, Record: rec, key: vaultKey, data: data}, recoveryCode, nil
}

// Unlock derives the key-encryption key from the password and decrypts the
// vault.
func (v *Vault) Unlock(password string) error {
	if v.Record == nil {
		return errUninitialized()
	}
	salt, err := base64.StdEncoding.DecodeString(v.Record.Salt)
	if err != nil {
		return errCorrupt()
	}
	kek := deriveKek(password, salt, paramsOf(v.Record))
	vaultKey, err := decrypt(kek, &v.Record.PasswordEnvelope)
	if err != nil {
		return err
	}
	data, err := decryptData(vaultKey, &v.Record.DataEnvelope)
	if err != nil {
		return err
	}
	v.key = vaultKey
	v.data = data
	return nil
}

// UnlockWithKey unlocks an already loaded record with the raw 32-byte vault
// key. It never logs the key.
func (v *Vault) UnlockWithKey(vaultKey []byte) error {
	if v.Record == nil {
		return errUninitialized()
	}
	if len(vaultKey) != 32 {
		return errCorrupt()
	}
	data, err := decryptData(vaultKey, &v.Record.DataEnvelope)
	if err != nil {
		return err
	}
	keyCopy := append([]byte(nil), vaultKey...)
	if v.key != nil {
		for i := range v.key {
			v.key[i] = 0
		}
	}
	v.key = keyCopy
	v.data = data
	return nil
}

// UnlockWithKey loads the vault at path under the cross-process vault file
// lock and unlocks it with the raw 32-byte vault key. The key and plaintext
// live only in memory.
func UnlockWithKey(path string, vaultKey []byte) (*Vault, error) {
	if len(vaultKey) != 32 {
		return nil, errCorrupt()
	}
	unlock, err := lockVault(path)
	if err != nil {
		return nil, err
	}
	defer unlock()
	rec, err := Load(path)
	if err != nil {
		return nil, err
	}
	v := &Vault{Path: path, Record: rec}
	if err := v.UnlockWithKey(vaultKey); err != nil {
		return nil, err
	}
	return v, nil
}

// KeyCopy returns a copy of the in-memory vault key, or nil when locked.
// Callers must not log it or persist it in plaintext.
func (v *Vault) KeyCopy() []byte {
	if v == nil || v.key == nil {
		return nil
	}
	return append([]byte(nil), v.key...)
}

// UnlockWithRecovery unlocks the vault with the recovery code.
func (v *Vault) UnlockWithRecovery(code string) error {
	if v.Record == nil {
		return errUninitialized()
	}
	envelope := v.Record.RecoveryEnvelope
	if envelope == nil || v.Record.RecoverySalt == "" {
		return &Error{
			Code:    "recovery_not_configured",
			Message: "No recovery code is set up for this vault.",
		}
	}
	normalized, err := NormalizeRecoveryCode(code)
	if err != nil {
		return err
	}
	salt, err := base64.StdEncoding.DecodeString(v.Record.RecoverySalt)
	if err != nil {
		return errCorrupt()
	}
	kek := deriveKek(normalized, salt, paramsOf(v.Record))
	vaultKey, err := decrypt(kek, envelope)
	if err != nil {
		return err
	}
	data, err := decryptData(vaultKey, &v.Record.DataEnvelope)
	if err != nil {
		return err
	}
	v.key = vaultKey
	v.data = data
	return nil
}

// Unlocked reports whether the vault key and data are held in memory.
func (v *Vault) Unlocked() bool {
	return v.key != nil && v.data != nil
}

// Lock drops the decrypted vault from memory.
func (v *Vault) Lock() {
	for i := range v.key {
		v.key[i] = 0
	}
	v.key = nil
	v.data = nil
}

// BackupKey returns the stored restic password for a repository.
func (v *Vault) BackupKey(repositoryID string) (string, bool) {
	if v.data == nil {
		return "", false
	}
	value, ok := v.data.BackupKeys[repositoryID]
	return value, ok
}

// BackupKeys returns a copy of all stored restic passwords.
func (v *Vault) BackupKeys() map[string]string {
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
	return v.update(func(rec *Record, data *Data) (bool, error) {
		data.BackupKeys[repositoryID] = password
		return true, nil
	})
}

// RemoveBackupKey deletes the stored restic password for a repository.
func (v *Vault) RemoveBackupKey(repositoryID string) error {
	return v.update(func(rec *Record, data *Data) (bool, error) {
		delete(data.BackupKeys, repositoryID)
		return true, nil
	})
}

// EditData applies edit to the vault data and saves it in one write, so several
// changes land together or not at all.
func (v *Vault) EditData(edit func(d *Data)) error {
	return v.update(func(rec *Record, data *Data) (bool, error) {
		edit(data)
		return true, nil
	})
}

// Setting returns a stored setting. The second result is false when the key
// is absent or the vault is locked.
func (v *Vault) Setting(key string) (any, bool) {
	if v.data == nil {
		return nil, false
	}
	value, ok := v.data.Settings[key]
	return value, ok
}

// SetSetting stores a setting. A nil value removes the key.
func (v *Vault) SetSetting(key string, value any) error {
	return v.update(func(rec *Record, data *Data) (bool, error) {
		if value == nil {
			delete(data.Settings, key)
		} else {
			data.Settings[key] = value
		}
		return true, nil
	})
}

// ChangePassword re-wraps the vault key under a new password.
func (v *Vault) ChangePassword(newPassword string) error {
	if err := validatePassword(newPassword); err != nil {
		return err
	}
	if err := v.requireUnlocked(); err != nil {
		return err
	}
	salt := randomBytes(16)
	kek := deriveKek(newPassword, salt, paramsOf(v.Record))
	envelope, err := encrypt(kek, v.key)
	if err != nil {
		return err
	}
	saltB64 := base64.StdEncoding.EncodeToString(salt)
	return v.update(func(rec *Record, data *Data) (bool, error) {
		rec.Salt = saltB64
		rec.PasswordEnvelope = envelope
		rec.PasskeyOnly = false
		return false, nil
	})
}

// EnableRecovery creates or replaces the recovery envelope. It returns the
// new recovery code once.
func (v *Vault) EnableRecovery() (string, error) {
	if err := v.requireUnlocked(); err != nil {
		return "", err
	}
	salt := randomBytes(16)
	code := NewRecoveryCode()
	normalized, err := NormalizeRecoveryCode(code)
	if err != nil {
		return "", err
	}
	kek := deriveKek(normalized, salt, paramsOf(v.Record))
	envelope, err := encrypt(kek, v.key)
	if err != nil {
		return "", err
	}
	saltB64 := base64.StdEncoding.EncodeToString(salt)
	if err := v.update(func(rec *Record, data *Data) (bool, error) {
		rec.RecoverySalt = saltB64
		rec.RecoveryEnvelope = &envelope
		return false, nil
	}); err != nil {
		return "", err
	}
	return code, nil
}

// DisableRecovery removes the recovery envelope.
func (v *Vault) DisableRecovery() error {
	return v.update(func(rec *Record, data *Data) (bool, error) {
		rec.RecoverySalt = ""
		rec.RecoveryEnvelope = nil
		return false, nil
	})
}

func (v *Vault) requireUnlocked() error {
	if v.Record == nil {
		return errUninitialized()
	}
	if !v.Unlocked() {
		return errLocked()
	}
	return nil
}

// Refresh re-reads the vault so keys another process (the desktop app) wrote
// since this one unlocked it become visible. A long-running daemon calls it
// before each round of work.
func (v *Vault) Refresh() error {
	if err := v.requireUnlocked(); err != nil {
		return err
	}
	disk, err := Load(v.Path)
	if err != nil {
		return err
	}
	return v.rebase(disk)
}

// rebase adopts disk when it differs from the in-memory record. A
// replacement vault can start at the same generation; its data envelope
// still has a different nonce.
func (v *Vault) rebase(disk *Record) error {
	if disk.Generation == v.Record.Generation && disk.DataEnvelope.Nonce == v.Record.DataEnvelope.Nonce {
		return nil
	}
	data, err := decryptData(v.key, &disk.DataEnvelope)
	if err != nil {
		return &Error{
			Code:    "vault_conflict",
			Message: "The vault was replaced on disk; unlock it again.",
		}
	}
	v.Record = disk
	v.data = data
	return nil
}

// lockVault takes the cross-process exclusive lock on the vault at path and
// returns the release function. The lock file is opened once per operation
// because closing any descriptor of a file drops this process's fcntl locks
// on it.
func lockVault(path string) (unlock func(), err error) {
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
	}, nil
}

// update applies mutate on top of the newest vault on disk under the vault
// file lock. Another process (the desktop app) may have written the vault
// since this one loaded it; its changes are kept.
func (v *Vault) update(mutate func(rec *Record, data *Data) (dataChanged bool, err error)) error {
	if err := v.requireUnlocked(); err != nil {
		return err
	}
	unlock, err := lockVault(v.Path)
	if err != nil {
		return err
	}
	defer unlock()
	disk, err := Load(v.Path)
	if err != nil {
		return err
	}
	if err := v.rebase(disk); err != nil {
		return err
	}
	next := *v.Record
	data := cloneData(v.data)
	changed, err := mutate(&next, data)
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
	next.Generation = v.Record.Generation + 1
	next.UpdatedAt = time.Now().UTC().Format(updatedAtLayout)
	if err := Save(v.Path, &next); err != nil {
		return err
	}
	v.Record = &next
	v.data = data
	return nil
}

func validatePassword(password string) error {
	// Dart counts UTF-16 units; counting bytes would accept 6 CJK characters.
	if utf8.RuneCountInString(strings.TrimSpace(password)) < 12 {
		return &Error{
			Code:    "password_too_short",
			Message: "Use at least 12 characters for your Syncter password.",
		}
	}
	return nil
}

func paramsOf(rec *Record) KDFParams {
	return KDFParams{
		MemoryKiB:   rec.MemoryKiB,
		Iterations:  rec.Iterations,
		Parallelism: rec.Parallelism,
	}
}

func cloneData(d *Data) *Data {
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
