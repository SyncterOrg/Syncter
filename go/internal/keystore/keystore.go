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
	"time"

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

// ErrKeyExists means a new access key was asked for a backup that has one. A
// stored key is never replaced by a new one: it opens the backup's files.
var ErrKeyExists = errors.New("keystore: this backup already has an access key")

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
	// EditData changes the data as it is stored now, in one write that no other
	// writer can come between. edit replaces the values of settings and never
	// changes one in place; vault.ErrNoChange from it writes nothing.
	EditData(edit func(d *vault.Data) error) error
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
			if err := maybeElsewhere(src, backupID, ""); err != nil {
				return "", err
			}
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
	return s.putPassword(backupID, password, "", false)
}

// PutPasswordIn is PutPassword for a backup of workspaceID ("" for the personal
// bundle). A backup already placed keeps its place.
func (s *Store) PutPasswordIn(backupID, password, workspaceID string) error {
	return s.putPassword(backupID, password, workspaceID, false)
}

// putPassword stores a backup's access key. workspaceID places a new backup
// in that workspace's bundle; it is ignored for a backup already placed. With
// create true the key is a new one, which never replaces a stored key.
func (s *Store) putPassword(backupID, password, workspaceID string, create bool) error {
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
			if create && liveHas(k.BackupKeys, backupID) {
				return ErrKeyExists
			}
			k.BackupKeys.Put(backupID, raw, k.BackupKeys.Next(backupID, time.Now()))
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		if _, has := d.BackupKeys[backupID]; create && has {
			return ErrKeyExists
		}
		d.BackupKeys[backupID] = password
		return nil
	})
}

// scopeFor returns the bundle a backup belongs in: where it already is, else
// the given workspace, else the personal bundle. It is an error while a workspace that
// may hold the backup cannot be read (see maybeElsewhere).
func (s *Store) scopeFor(src Source, backupID, workspaceID string) (string, error) {
	scope, _, found, err := locate(src, backupID)
	if err != nil {
		return "", err
	}
	if found {
		return scope, nil
	}
	return workspaceID, maybeElsewhere(src, backupID, workspaceID)
}

// CreatePassword makes a new random access key for a new backup.
func (s *Store) CreatePassword(backupID string) error {
	return s.CreatePasswordIn(backupID, "")
}

// CreatePasswordIn makes a new random access key for a new backup in the bundle
// of workspaceID ("" for the personal bundle). With no account it is the vault.
func (s *Store) CreatePasswordIn(backupID, workspaceID string) error {
	return s.putPassword(backupID, vault.GenerateBackupKey(), workspaceID, true)
}

// Remove drops a backup's access key.
func (s *Store) Remove(backupID string) error {
	if src := s.bundle(); src != nil {
		scope, _, found, err := locate(src, backupID)
		if err != nil || !found {
			return err
		}
		return src.Change(scope, func(k *Keys) error {
			k.BackupKeys.Delete(backupID, k.BackupKeys.Next(backupID, time.Now()))
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.RemoveBackupKey(backupID)
}

// PutLogin stores a connection's storage login under its token. A login already
// stored keeps its bundle; a new one goes to the personal bundle.
func (s *Store) PutLogin(token string, config map[string]string) error {
	if src := s.bundle(); src != nil {
		scope, _, _, err := loginSpace(src, token)
		if err != nil {
			return err
		}
		if scope != "" {
			if err := checkWorkspaceLogin(config); err != nil {
				return err
			}
		}
		raw, err := json.Marshal(config)
		if err != nil {
			return err
		}
		return src.Change(scope, func(k *Keys) error {
			k.StorageLogins.Put(token, raw, k.StorageLogins.Next(token, time.Now()))
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		all := decodeLogins(d.Settings[settingLogins])
		all[token] = config
		d.Settings[settingLogins] = all
		return nil
	})
}

// Login returns a connection's storage login for the engine's own use.
func (s *Store) Login(token string) (map[string]string, error) {
	if src := s.bundle(); src != nil {
		scope, keys, found, err := loginSpace(src, token)
		if err != nil {
			return nil, err
		}
		cfg, ok := loginIn(keys, token)
		if !found || !ok {
			return nil, ErrNoLogin
		}
		if scope != "" {
			if err := checkWorkspaceLogin(cfg); err != nil {
				return nil, err
			}
		}
		return cfg, nil
	}
	v, err := s.open()
	if err != nil {
		return nil, err
	}
	cfg, ok := decodeLogins(settingOf(v, settingLogins))[token]
	if !ok {
		return nil, ErrNoLogin
	}
	return cfg, nil
}

// loginIn returns the live login of token in k.
func loginIn(k Keys, token string) (map[string]string, bool) {
	raw, ok := liveJSON(k.StorageLogins, token)
	if !ok {
		return nil, false
	}
	cfg := map[string]string{}
	return cfg, json.Unmarshal(raw, &cfg) == nil
}

// PutSettings stores a backup's settings entry. The owning device writes it:
// a new entry is owned by this device, and an entry another device owns is
// refused. A new entry goes to the workspace named in settings.WorkspaceID,
// else the personal bundle; an entry that exists stays in its space, whatever the
// caller names. With no account it is kept in the vault. Settings equal to the stored
// ones write nothing. A LastStatus or Path left out keeps the stored value.
func (s *Store) PutSettings(backupID string, settings BackupSettings) error {
	if backupID == "" {
		return errors.New("keystore: backup ID is required")
	}
	return s.changeSettings(backupID, settings.WorkspaceID, func(old BackupSettings, has bool) (BackupSettings, error) {
		next := settings
		if has {
			next.WorkspaceID = old.WorkspaceID
			if next.LastStatus == nil {
				next.LastStatus = old.LastStatus
			}
			if next.Path == "" {
				next.Path = old.Path
			}
		}
		return next, nil
	})
}

// errKeepStored ends a change that has nothing to write.
var errKeepStored = errors.New("keystore: nothing to change")

// changeSettings applies change to a backup's settings entry as it is stored
// now, so a value written in between is not lost. A new entry goes to
// workspaceID's bundle. In the account bundle this device becomes the owner, and
// an entry another device owns is refused with ErrNotOwner. A result equal to
// the stored entry, and errKeepStored from change, write nothing.
func (s *Store) changeSettings(backupID, workspaceID string, change func(old BackupSettings, has bool) (BackupSettings, error)) error {
	src := s.bundle()
	me := ""
	if src != nil {
		me = src.DeviceID()
	}
	scope := workspaceID
	// next returns the entry to store over raw.
	next := func(raw json.RawMessage, has bool) (json.RawMessage, error) {
		var old BackupSettings
		if has {
			if err := json.Unmarshal(raw, &old); err != nil {
				return nil, err
			}
		}
		if src != nil && old.OwnerDeviceID != "" && old.OwnerDeviceID != me {
			return nil, ErrNotOwner
		}
		set, err := change(old, has)
		if err != nil {
			return nil, err
		}
		if me != "" {
			set.OwnerDeviceID = me
		}
		if src != nil {
			set.WorkspaceID = scope
		}
		out, err := json.Marshal(set)
		if err != nil || !has {
			return out, err
		}
		// Compare the decoded entry, so a key order or an unknown field in the
		// stored one does not read as a change.
		have, err := json.Marshal(old)
		if err == nil && string(have) == string(out) {
			err = errKeepStored
		}
		return out, err
	}
	stop := func(err error) error {
		if errors.Is(err, errKeepStored) {
			return nil
		}
		return err
	}

	if src != nil {
		at, keys, located, err := locate(src, backupID)
		if err != nil {
			return err
		}
		if located {
			scope = at
		}
		// The copy at hand answers first: equal settings cost no call.
		stored, has := liveJSON(keys.BackupSettings, backupID)
		raw, err := next(stored, has)
		if err != nil {
			return stop(err)
		}
		if !located {
			if err := maybeElsewhere(src, backupID, scope); err != nil {
				return err
			}
		}
		var set BackupSettings
		if err := json.Unmarshal(raw, &set); err != nil {
			return err
		}
		if set.Connection != "" {
			if err := checkLoginSpace(src, set.Connection, scope); err != nil {
				return err
			}
		}
		return stop(src.Change(scope, func(k *Keys) error {
			stored, has := liveJSON(k.BackupSettings, backupID)
			raw, err := next(stored, has)
			if err != nil {
				return err
			}
			k.BackupSettings.Put(backupID, raw, k.BackupSettings.Next(backupID, time.Now()))
			return nil
		}))
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return stop(v.EditData(func(d *vault.Data) error {
		all := decodeSettings(d.Settings[settingBackupSettings])
		stored, has := all[backupID]
		raw, err := next(stored, has)
		if err != nil {
			return err
		}
		all[backupID] = raw
		d.Settings[settingBackupSettings] = all
		return nil
	}))
}

// Settings returns a backup's settings entry, and false when it has none.
func (s *Store) Settings(backupID string) (BackupSettings, bool, error) {
	var out BackupSettings
	if src := s.bundle(); src != nil {
		scope, keys, _, err := locate(src, backupID)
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
		out.WorkspaceID = scope
		return out, true, nil
	}
	v, err := s.open()
	if err != nil {
		return out, false, err
	}
	raw, ok := decodeSettings(settingOf(v, settingBackupSettings))[backupID]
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

// decodeSettings reads the value of the backup settings setting as raw JSON per
// backup.
func decodeSettings(raw any) map[string]json.RawMessage {
	out := map[string]json.RawMessage{}
	readSetting(raw, &out)
	return out
}

// decodeLogins reads the value of the logins setting. A field that is not text
// is left out.
func decodeLogins(raw any) map[string]map[string]string {
	var stored map[string]map[string]any
	readSetting(raw, &stored)
	out := map[string]map[string]string{}
	for token, fields := range stored {
		cfg := map[string]string{}
		for k, val := range fields {
			if str, ok := val.(string); ok {
				cfg[k] = str
			}
		}
		out[token] = cfg
	}
	return out
}

// readSetting decodes a setting's value into out through its JSON form. The value
// is a typed map after a write in this process and a generic one after the vault
// was read from disk. The result shares nothing with the value.
func readSetting(raw, out any) {
	if raw == nil {
		return
	}
	if encoded, err := json.Marshal(raw); err == nil {
		_ = json.Unmarshal(encoded, out)
	}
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
	return editSlots(v, func(slots map[string]string) { slots[backupID] = keyID })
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
	return editSlots(v, func(slots map[string]string) { delete(slots, backupID) })
}

func editSlots(v Backend, edit func(slots map[string]string)) error {
	return v.EditData(func(d *vault.Data) error {
		slots := decodeSlots(d.Settings[settingRecoverySlots])
		edit(slots)
		d.Settings[settingRecoverySlots] = encodeSlots(slots)
		return nil
	})
}

func slotsOf(v Backend) map[string]string {
	return decodeSlots(settingOf(v, settingRecoverySlots))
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
	return v.EditData(func(d *vault.Data) error {
		addRemovals(d, list)
		return nil
	})
}

// addRemovals adds the keys in list that are not listed yet to d.
func addRemovals(d *vault.Data, list []PendingRemoval) {
	all := decodeRemovals(d.Settings[settingPendingRemovals])
	for _, r := range list {
		if !containsRemoval(all, r) {
			all = append(all, r)
		}
	}
	d.Settings[settingPendingRemovals] = encodeRemovals(all)
}

// DropPendingRemoval forgets one pending key after it was removed from the backup.
func (s *Store) DropPendingRemoval(backupID, keyID string) error {
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		var kept []PendingRemoval
		for _, r := range decodeRemovals(d.Settings[settingPendingRemovals]) {
			if r.BackupID != backupID || r.KeyID != keyID {
				kept = append(kept, r)
			}
		}
		d.Settings[settingPendingRemovals] = encodeRemovals(kept)
		return nil
	})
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
	addRemovals(d, rot.Removals)
}

// memoryBackend keeps keys and settings in maps. Its values follow the same
// shapes as the vault's JSON data, so the store code reads them the same way.
type memoryBackend struct {
	mu   sync.Mutex
	data vault.Data
}

func newMemoryBackend() *memoryBackend {
	return &memoryBackend{data: vault.Data{BackupKeys: map[string]string{}, Settings: map[string]any{}}}
}

func (m *memoryBackend) Unlocked() bool { return true }

func (m *memoryBackend) BackupKey(id string) (string, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.data.BackupKeys[id]
	return v, ok
}

func (m *memoryBackend) SetBackupKey(id, pw string) error {
	return m.EditData(func(d *vault.Data) error {
		d.BackupKeys[id] = pw
		return nil
	})
}

func (m *memoryBackend) RemoveBackupKey(id string) error {
	return m.EditData(func(d *vault.Data) error {
		delete(d.BackupKeys, id)
		return nil
	})
}

func (m *memoryBackend) Setting(key string) (any, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.data.Settings[key]
	return v, ok
}

func (m *memoryBackend) SetSetting(key string, value any) error {
	return m.EditData(func(d *vault.Data) error {
		d.Settings[key] = value
		return nil
	})
}

func (m *memoryBackend) EditData(edit func(d *vault.Data) error) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	next := m.data.Clone()
	if err := edit(next); err != nil {
		if errors.Is(err, vault.ErrNoChange) {
			return nil
		}
		return err
	}
	m.data = *next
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
