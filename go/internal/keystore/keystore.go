// Package keystore holds the access keys of backups and the storage logins of
// connections. The engine reads them by ID, so a secret only crosses into the
// engine once, when the person connects a backup or registers a login.
package keystore

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"golang.org/x/crypto/hkdf"
)

// ErrNoVault means no vault is open for the key store.
var ErrNoVault = errors.New("keystore: no open vault")

// ErrNoKey means the backup has no access key; ErrNoLogin means the connection has no login.
var (
	ErrNoKey   = errors.New("keystore: no access key for this backup")
	ErrNoLogin = errors.New("keystore: no login for this connection")
)

const (
	settingLogins           = "storageLogins"
	settingRecoveryPassword = "recoveryBackupPassword"
	settingRecoveryPending  = "recoveryKeyUnconfirmed"
	settingRecoverySlots    = "recoverySlotIds"
	settingPendingRemovals  = "recoveryPendingRemovals"
)

// Backend is where keys and settings are kept. The desktop engine uses the
// vault; the web build uses memory until the account bundle backs it.
type Backend interface {
	Unlocked() bool
	BackupKey(backupID string) (string, bool)
	SetBackupKey(backupID, password string) error
	RemoveBackupKey(backupID string) error
	Setting(key string) (any, bool)
	SetSetting(key string, value any) error
}

// Store reads and writes keys through the backend that get returns. The
// backend is looked up on each call so a reopened vault is picked up. When a
// source is set and available (signed in with the account bundle), backup
// keys, storage logins and backup settings go to the account bundle instead;
// the recovery state stays in the vault either way.
type Store struct {
	mu  sync.Mutex
	get func() Backend
	src Source
	// loginMu serialises changes to storage logins, which read then write.
	loginMu sync.Mutex
}

// New makes a key store over the vault returned by get (nil means none open).
func New(get func() *vault.Vault) *Store {
	return &Store{get: func() Backend {
		if v := get(); v != nil {
			return v
		}
		return nil
	}}
}

// NewWithSource is New with the account bundle as the source of keys while
// the account is signed in and its bundle is available.
func NewWithSource(get func() *vault.Vault, src Source) *Store {
	s := New(get)
	s.src = src
	return s
}

// NewMemory makes a key store that keeps everything in memory. The web build
// uses it; nothing survives a reload.
func NewMemory() *Store {
	m := newMemoryBackend()
	return &Store{get: func() Backend { return m }}
}

func (s *Store) open() (Backend, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if b := s.get(); b != nil && b.Unlocked() {
		return b, nil
	}
	return nil, ErrNoVault
}

// bundle returns the account source when it can be used now, else nil.
func (s *Store) bundle() Source {
	if s.src != nil && s.src.Available() {
		return s.src
	}
	return nil
}

// Has reports whether a backup has an access key.
func (s *Store) Has(backupID string) bool {
	if src := s.bundle(); src != nil {
		_, keys, found, err := locate(src, backupID)
		return err == nil && found && liveHas(keys.BackupKeys, backupID)
	}
	v, err := s.open()
	if err != nil {
		return false
	}
	_, ok := v.BackupKey(backupID)
	return ok
}

// liveHas reports whether e holds a live value for id.
func liveHas(e Entries, id string) bool {
	_, ok := liveJSON(e, id)
	return ok
}

// Password returns a backup's access key for the engine's own use. It is
// never returned to the app.
func (s *Store) Password(backupID string) (string, error) {
	return s.password(backupID, false)
}

// PasswordFresh is Password with the account bundle read from the server. A run
// that fails with a wrong key asks for the key this way: another device may
// have replaced it since this device's copy was kept.
func (s *Store) PasswordFresh(backupID string) (string, error) {
	return s.password(backupID, true)
}

func (s *Store) password(backupID string, fresh bool) (string, error) {
	if src := s.bundle(); src != nil {
		_, keys, found, err := locateWith(src, backupID, fresh)
		if err != nil {
			return "", err
		}
		raw, ok := liveJSON(keys.BackupKeys, backupID)
		if !found || !ok {
			return "", ErrNoKey
		}
		var pw string
		if err := json.Unmarshal(raw, &pw); err != nil || pw == "" {
			return "", ErrNoKey
		}
		return pw, nil
	}
	v, err := s.open()
	if err != nil {
		return "", err
	}
	pw, ok := v.BackupKey(backupID)
	if !ok {
		return "", ErrNoKey
	}
	return pw, nil
}

// PutPassword stores an existing backup's access key (connect an existing
// backup). A backup already in a workspace bundle keeps its place there; a new
// one goes to the personal bundle.
func (s *Store) PutPassword(backupID, password string) error {
	return s.putPassword(backupID, password, "")
}

// putPassword stores a backup's access key. workspaceID places a new backup
// in that workspace's bundle; it is ignored for a backup already placed.
func (s *Store) putPassword(backupID, password, workspaceID string) error {
	if strings.TrimSpace(password) == "" {
		return errors.New("keystore: password is required")
	}
	if src := s.bundle(); src != nil {
		scope, err := s.scopeFor(src, backupID, workspaceID)
		if err != nil {
			return err
		}
		raw, err := json.Marshal(password)
		if err != nil {
			return err
		}
		return src.Change(scope, func(k *Keys) error {
			k.BackupKeys.Put(backupID, raw, nowMillis())
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.SetBackupKey(backupID, password)
}

// scopeFor returns the bundle a backup belongs in: where it already is, else
// the given workspace, else the personal bundle.
func (s *Store) scopeFor(src Source, backupID, workspaceID string) (string, error) {
	scope, _, found, err := locate(src, backupID)
	if err != nil {
		return "", err
	}
	if found {
		return scope, nil
	}
	return workspaceID, nil
}

// CreatePassword makes a new random access key for a new backup.
func (s *Store) CreatePassword(backupID string) error {
	return s.putPassword(backupID, vault.GenerateBackupKey(), "")
}

// CreatePasswordIn makes a new random access key for a new backup in the bundle
// of workspaceID ("" for the personal bundle). With no account it is the vault.
func (s *Store) CreatePasswordIn(backupID, workspaceID string) error {
	return s.putPassword(backupID, vault.GenerateBackupKey(), workspaceID)
}

// Remove drops a backup's access key.
func (s *Store) Remove(backupID string) error {
	if src := s.bundle(); src != nil {
		scope, _, found, err := locate(src, backupID)
		if err != nil || !found {
			return err
		}
		return src.Change(scope, func(k *Keys) error {
			k.BackupKeys.Delete(backupID, nowMillis())
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.RemoveBackupKey(backupID)
}

// PutLogin stores a connection's storage login under its token. Logins always
// go to the personal bundle.
func (s *Store) PutLogin(token string, config map[string]string) error {
	s.loginMu.Lock()
	defer s.loginMu.Unlock()
	return s.putLogin(token, config)
}

// putLogin is PutLogin for a caller that holds loginMu. A login already stored
// keeps its bundle; a new one goes to the personal bundle.
func (s *Store) putLogin(token string, config map[string]string) error {
	if src := s.bundle(); src != nil {
		scope, _, _, err := loginSpace(src, token)
		if err != nil {
			return err
		}
		raw, err := json.Marshal(config)
		if err != nil {
			return err
		}
		return src.Change(scope, func(k *Keys) error {
			k.StorageLogins.Put(token, raw, nowMillis())
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	// Store the decoded JSON shape so the value reads the same in memory and
	// after a reopen.
	toAny := func(c map[string]string) map[string]any {
		out := make(map[string]any, len(c))
		for k, val := range c {
			out[k] = val
		}
		return out
	}
	all := map[string]any{}
	for t, c := range loginsOf(v) {
		all[t] = toAny(c)
	}
	all[token] = toAny(config)
	return v.SetSetting(settingLogins, all)
}

// Login returns a connection's storage login for the engine's own use.
func (s *Store) Login(token string) (map[string]string, error) {
	if src := s.bundle(); src != nil {
		_, keys, found, err := loginSpace(src, token)
		if err != nil {
			return nil, err
		}
		raw, ok := liveJSON(keys.StorageLogins, token)
		if !found || !ok {
			return nil, ErrNoLogin
		}
		cfg := map[string]string{}
		if err := json.Unmarshal(raw, &cfg); err != nil {
			return nil, ErrNoLogin
		}
		return cfg, nil
	}
	v, err := s.open()
	if err != nil {
		return nil, err
	}
	cfg, ok := loginsOf(v)[token]
	if !ok {
		return nil, ErrNoLogin
	}
	return cfg, nil
}

// PutSettings stores a backup's settings entry. The owning device writes it:
// a new entry is owned by this device, and an entry another device owns is
// refused. A new entry goes to the workspace named in settings.WorkspaceID,
// else the personal bundle. With no account it is kept in the vault. Settings
// equal to the stored ones write nothing. A LastStatus or Path left out keeps
// the stored value.
func (s *Store) PutSettings(backupID string, settings BackupSettings) error {
	if backupID == "" {
		return errors.New("keystore: backup ID is required")
	}
	if src := s.bundle(); src != nil {
		scope, keys, located, err := locate(src, backupID)
		if err != nil {
			return err
		}
		if !located {
			scope = settings.WorkspaceID
		}
		if settings.Connection != "" {
			if err := checkLoginSpace(src, settings.Connection, scope); err != nil {
				return err
			}
		}
		old, has, err := decodeSettings(keys.BackupSettings, backupID)
		if err != nil {
			return err
		}
		if has && old.OwnerDeviceID != "" && old.OwnerDeviceID != src.DeviceID() {
			return ErrNotOwner
		}
		settings, changed, err := mergeSettings(old, has, settings, src.DeviceID())
		if err != nil || !changed {
			return err
		}
		raw, err := json.Marshal(settings)
		if err != nil {
			return err
		}
		return src.Change(scope, func(k *Keys) error {
			k.BackupSettings.Put(backupID, raw, nowMillis())
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	all := backupSettingsOf(v)
	var old BackupSettings
	stored, has := all[backupID]
	if has {
		if err := json.Unmarshal(stored, &old); err != nil {
			return err
		}
	}
	settings, changed, err := mergeSettings(old, has, settings, "")
	if err != nil || !changed {
		return err
	}
	raw, err := json.Marshal(settings)
	if err != nil {
		return err
	}
	all[backupID] = json.RawMessage(raw)
	return v.SetSetting(settingBackupSettings, all)
}

// decodeSettings reads the live settings entry of id from raw. has is false
// when the entry is missing or deleted.
func decodeSettings(raw Entries, id string) (BackupSettings, bool, error) {
	var out BackupSettings
	value, ok := liveJSON(raw, id)
	if !ok {
		return out, false, nil
	}
	if err := json.Unmarshal(value, &out); err != nil {
		return out, false, err
	}
	return out, true, nil
}

// mergeSettings returns the settings to store for in over the stored old entry.
// A LastStatus or Path that in leaves out keeps the stored one. owner, when not
// empty, becomes the owner. changed is false when the stored entry already
// holds exactly these settings.
func mergeSettings(old BackupSettings, has bool, in BackupSettings, owner string) (BackupSettings, bool, error) {
	if has {
		if in.LastStatus == nil {
			in.LastStatus = old.LastStatus
		}
		if in.Path == "" {
			in.Path = old.Path
		}
	}
	if owner != "" {
		in.OwnerDeviceID = owner
	}
	if !has {
		return in, true, nil
	}
	want, err := json.Marshal(in)
	if err != nil {
		return in, false, err
	}
	have, err := json.Marshal(old)
	if err != nil {
		return in, false, err
	}
	return in, string(want) != string(have), nil
}

// Settings returns a backup's settings entry, and false when it has none.
func (s *Store) Settings(backupID string) (BackupSettings, bool, error) {
	var out BackupSettings
	if src := s.bundle(); src != nil {
		_, keys, _, err := locate(src, backupID)
		if err != nil {
			return out, false, err
		}
		raw, ok := liveJSON(keys.BackupSettings, backupID)
		if !ok {
			return out, false, nil
		}
		if err := json.Unmarshal(raw, &out); err != nil {
			return out, false, err
		}
		return out, true, nil
	}
	v, err := s.open()
	if err != nil {
		return out, false, err
	}
	raw, ok := backupSettingsOf(v)[backupID]
	if !ok {
		return out, false, nil
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return out, false, err
	}
	return out, true, nil
}

// settingBackupSettings is the vault setting that holds backup settings when no
// account is signed in.
const settingBackupSettings = "backupSettings"

// backupSettingsOf reads the vault's backup settings as raw JSON per backup.
func backupSettingsOf(v Backend) map[string]json.RawMessage {
	out := map[string]json.RawMessage{}
	raw, ok := v.Setting(settingBackupSettings)
	if !ok {
		return out
	}
	encoded, err := json.Marshal(raw)
	if err != nil {
		return out
	}
	_ = json.Unmarshal(encoded, &out)
	return out
}

// loginsOf reads the logins setting. Values come back from the JSON store as
// generic maps, so they are copied into typed maps here.
func loginsOf(v Backend) map[string]map[string]string {
	out := map[string]map[string]string{}
	raw, ok := v.Setting(settingLogins)
	if !ok {
		return out
	}
	outer, _ := raw.(map[string]any)
	for token, value := range outer {
		inner, _ := value.(map[string]any)
		cfg := map[string]string{}
		for k, val := range inner {
			if str, ok := val.(string); ok {
				cfg[k] = str
			}
		}
		out[token] = cfg
	}
	return out
}

// SetRecoveryPassword stores the restic password derived from the recovery key.
// Every backup gets it as an extra key, so the recovery key opens any backup.
func (s *Store) SetRecoveryPassword(password string) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.SetSetting(settingRecoveryPassword, password)
}

// RecoveryPassword returns the stored recovery-derived restic password.
func (s *Store) RecoveryPassword() (string, bool) {
	v, err := s.open()
	if err != nil {
		return "", false
	}
	raw, ok := v.Setting(settingRecoveryPassword)
	if !ok {
		return "", false
	}
	str, ok := raw.(string)
	return str, ok && str != ""
}

// SetRecoveryPending marks that the person has not confirmed the recovery key.
func (s *Store) SetRecoveryPending(pending bool) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	if !pending {
		return v.SetSetting(settingRecoveryPending, nil)
	}
	return v.SetSetting(settingRecoveryPending, true)
}

// RecoveryPending reports whether the recovery key is still unconfirmed.
func (s *Store) RecoveryPending() bool {
	v, err := s.open()
	if err != nil {
		return false
	}
	raw, _ := v.Setting(settingRecoveryPending)
	on, _ := raw.(bool)
	return on
}

// SetRecoverySlot records the restic key ID of a backup's recovery key, so a
// later renew can remove it.
func (s *Store) SetRecoverySlot(backupID, keyID string) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	slots := slotsOf(v)
	slots[backupID] = keyID
	return v.SetSetting(settingRecoverySlots, encodeSlots(slots))
}

// RecoverySlot returns the restic key ID of a backup's recovery key.
func (s *Store) RecoverySlot(backupID string) (string, bool) {
	v, err := s.open()
	if err != nil {
		return "", false
	}
	id, ok := slotsOf(v)[backupID]
	return id, ok
}

// ClearRecoverySlot forgets a backup's recovery key ID after it was removed.
func (s *Store) ClearRecoverySlot(backupID string) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	slots := slotsOf(v)
	delete(slots, backupID)
	return v.SetSetting(settingRecoverySlots, encodeSlots(slots))
}

func slotsOf(v Backend) map[string]string {
	raw, _ := v.Setting(settingRecoverySlots)
	return decodeSlots(raw)
}

func decodeSlots(raw any) map[string]string {
	out := map[string]string{}
	entries, _ := raw.(map[string]any)
	for id, value := range entries {
		if str, ok := value.(string); ok {
			out[id] = str
		}
	}
	return out
}

func encodeSlots(slots map[string]string) map[string]any {
	all := make(map[string]any, len(slots))
	for id, key := range slots {
		all[id] = key
	}
	return all
}

// RecoverySlots returns each backup's local recovery key ID.
func (s *Store) RecoverySlots() map[string]string {
	v, err := s.open()
	if err != nil {
		return nil
	}
	return slotsOf(v)
}

// LocalRecoveryWorking reports whether the local recovery key still opens
// backups: its restic password is kept, or old keys are still to remove.
func (s *Store) LocalRecoveryWorking() bool {
	if _, ok := s.RecoveryPassword(); ok {
		return true
	}
	return len(s.PendingRemovals()) > 0
}

// RetireRecoveryPassword forgets the local recovery restic password, so new
// backups get no local recovery key. Call it once no backup holds that key.
func (s *Store) RetireRecoveryPassword() error {
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.SetSetting(settingRecoveryPassword, nil)
}

// PendingRemoval is a restic key that must still be removed from a backup. The
// key ID and the storage location are all the engine needs to remove it later.
type PendingRemoval struct {
	BackupID string
	KeyID    string
	Remote   string
	Path     string
}

// PendingRemovals lists the keys still to remove, in the order they were added.
func (s *Store) PendingRemovals() []PendingRemoval {
	v, err := s.open()
	if err != nil {
		return nil
	}
	return decodeRemovals(settingOf(v, settingPendingRemovals))
}

// AddPendingRemovals records keys to remove later. A key already listed is
// listed once.
func (s *Store) AddPendingRemovals(list ...PendingRemoval) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	all := decodeRemovals(settingOf(v, settingPendingRemovals))
	for _, r := range list {
		if !containsRemoval(all, r) {
			all = append(all, r)
		}
	}
	return v.SetSetting(settingPendingRemovals, encodeRemovals(all))
}

// DropPendingRemoval forgets one pending key after it was removed from the backup.
func (s *Store) DropPendingRemoval(backupID, keyID string) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	var kept []PendingRemoval
	for _, r := range decodeRemovals(settingOf(v, settingPendingRemovals)) {
		if r.BackupID != backupID || r.KeyID != keyID {
			kept = append(kept, r)
		}
	}
	return v.SetSetting(settingPendingRemovals, encodeRemovals(kept))
}

func containsRemoval(list []PendingRemoval, r PendingRemoval) bool {
	for _, x := range list {
		if x == r {
			return true
		}
	}
	return false
}

func settingOf(v Backend, key string) any {
	raw, _ := v.Setting(key)
	return raw
}

func decodeRemovals(raw any) []PendingRemoval {
	entries, _ := raw.([]any)
	var out []PendingRemoval
	for _, e := range entries {
		m, _ := e.(map[string]any)
		r := PendingRemoval{
			BackupID: strField(m, "backupId"),
			KeyID:    strField(m, "keyId"),
			Remote:   strField(m, "remote"),
			Path:     strField(m, "path"),
		}
		if r.BackupID != "" && r.KeyID != "" {
			out = append(out, r)
		}
	}
	return out
}

func encodeRemovals(list []PendingRemoval) []any {
	out := make([]any, 0, len(list))
	for _, r := range list {
		out = append(out, map[string]any{
			"backupId": r.BackupID,
			"keyId":    r.KeyID,
			"remote":   r.Remote,
			"path":     r.Path,
		})
	}
	return out
}

func strField(m map[string]any, key string) string {
	s, _ := m[key].(string)
	return s
}

// Rotation is one change of the recovery key. ApplyRotation writes it into the
// vault data, so it is saved with the new recovery key in one write.
type Rotation struct {
	// Password is the restic password the new recovery key derives.
	Password string
	// Slots maps each backup to the ID of its new recovery restic key.
	Slots map[string]string
	// Removals are the old recovery keys that must still be removed.
	Removals []PendingRemoval
}

// ApplyRotation writes a recovery key change into d and marks the new key
// unconfirmed. The caller seals d with the new recovery key.
func ApplyRotation(d *vault.Data, rot Rotation) {
	d.Settings[settingRecoveryPassword] = rot.Password
	d.Settings[settingRecoveryPending] = true
	slots := decodeSlots(d.Settings[settingRecoverySlots])
	for id, key := range rot.Slots {
		slots[id] = key
	}
	d.Settings[settingRecoverySlots] = encodeSlots(slots)
	pending := decodeRemovals(d.Settings[settingPendingRemovals])
	for _, r := range rot.Removals {
		if !containsRemoval(pending, r) {
			pending = append(pending, r)
		}
	}
	d.Settings[settingPendingRemovals] = encodeRemovals(pending)
}

// memoryBackend keeps keys and settings in maps. Its values follow the same
// shapes as the vault's JSON data, so the store code reads them the same way.
type memoryBackend struct {
	mu       sync.Mutex
	keys     map[string]string
	settings map[string]any
}

func newMemoryBackend() *memoryBackend {
	return &memoryBackend{keys: map[string]string{}, settings: map[string]any{}}
}

func (m *memoryBackend) Unlocked() bool { return true }

func (m *memoryBackend) BackupKey(id string) (string, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.keys[id]
	return v, ok
}

func (m *memoryBackend) SetBackupKey(id, pw string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.keys[id] = pw
	return nil
}

func (m *memoryBackend) RemoveBackupKey(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.keys, id)
	return nil
}

func (m *memoryBackend) Setting(key string) (any, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.settings[key]
	return v, ok
}

func (m *memoryBackend) SetSetting(key string, value any) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.settings[key] = value
	return nil
}

// Recovery key format: 8 groups of 4 from a 30-character alphabet that has no
// look-alikes. The same format as the account recovery key.
const (
	recoveryAlphabet = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
	recoveryLength   = 32
	recoveryMaxByte  = 240 // 8 * len(recoveryAlphabet): larger bytes would bias the choice
)

// NewRecoveryKey returns the display form (with dashes) and the 32 normalized
// characters.
func NewRecoveryKey() (display string, normalized []byte, err error) {
	normalized = make([]byte, 0, recoveryLength)
	buf := make([]byte, 1)
	for len(normalized) < recoveryLength {
		if _, err := io.ReadFull(rand.Reader, buf); err != nil {
			return "", nil, err
		}
		if int(buf[0]) >= recoveryMaxByte {
			continue
		}
		normalized = append(normalized, recoveryAlphabet[int(buf[0])%len(recoveryAlphabet)])
	}
	var b strings.Builder
	for i := 0; i < recoveryLength; i += 4 {
		if i > 0 {
			b.WriteByte('-')
		}
		b.Write(normalized[i : i+4])
	}
	return b.String(), normalized, nil
}

// ParseRecoveryKey accepts any case, spaces and dashes. A typed U reads as V.
// Anything else outside the alphabet, or the wrong length, is refused.
func ParseRecoveryKey(input string) ([]byte, error) {
	out := make([]byte, 0, recoveryLength)
	for _, c := range strings.ToUpper(input) {
		switch {
		case c == ' ' || c == '-':
			continue
		case c == 'U':
			c = 'V'
		}
		if c > 127 || strings.IndexByte(recoveryAlphabet, byte(c)) < 0 {
			return nil, errors.New("keystore: recovery key is not valid")
		}
		out = append(out, byte(c))
	}
	if len(out) != recoveryLength {
		return nil, errors.New("keystore: recovery key is not valid")
	}
	return out, nil
}

// RecoveryKEK derives the key that wraps the vault key under a recovery key.
func RecoveryKEK(normalized []byte) []byte {
	return derive(normalized, "syncter-device-recovery-kek-v1")
}

// RecoveryBackupPassword derives the restic password every backup gets as the
// recovery key's extra key. It is the same for every backup.
func RecoveryBackupPassword(normalized []byte) string {
	return hex.EncodeToString(derive(normalized, "syncter-backup-recovery-v1"))
}

func derive(secret []byte, info string) []byte {
	out := make([]byte, 32)
	if _, err := io.ReadFull(hkdf.New(sha256.New, secret, nil, []byte(info)), out); err != nil {
		panic(fmt.Sprintf("keystore: hkdf: %v", err))
	}
	return out
}
