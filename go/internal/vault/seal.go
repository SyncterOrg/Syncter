package vault

import (
	"os"
	"time"
)

// CreateWithKey makes a vault sealed with vaultKey and wraps
// the same key under recoveryKEK. edit, which may be nil, fills the data before it
// is saved, so a new vault never exists without it. The vault is left unlocked. It
// refuses to overwrite an existing file.
func CreateWithKey(path string, vaultKey, recoveryKEK []byte, edit func(d *Data)) (*Vault, error) {
	if len(vaultKey) != 32 || len(recoveryKEK) != 32 {
		return nil, errCorrupt()
	}
	unlock, err := lockVault(path)
	if err != nil {
		return nil, err
	}
	defer unlock()
	if _, err := os.Stat(path); err == nil {
		return nil, &Error{Code: "vault_exists", Message: "A vault already exists on this device."}
	}
	data := &Data{BackupKeys: map[string]string{}, Settings: map[string]any{}}
	if edit != nil {
		edit(data)
	}
	raw, err := marshalJSON(data)
	if err != nil {
		return nil, err
	}
	dataEnvelope, err := encrypt(vaultKey, raw)
	if err != nil {
		return nil, err
	}
	recoveryEnvelope, err := encrypt(recoveryKEK, vaultKey)
	if err != nil {
		return nil, err
	}
	rec := &Record{
		Version:          recordVersion,
		Generation:       1,
		DataEnvelope:     dataEnvelope,
		RecoveryEnvelope: recoveryEnvelope,
		UpdatedAt:        time.Now().UTC().Format(updatedAtLayout),
	}
	if err := Save(path, rec); err != nil {
		return nil, err
	}
	return openRecord(path, rec, vaultKey)
}

// ReopenWithRecovery opens the vault at path with the recovery KEK, then seals it
// again under newKey.
func ReopenWithRecovery(path string, recoveryKEK, newKey []byte) (*Vault, error) {
	rec, err := Load(path)
	if err != nil {
		return nil, err
	}
	oldKey, err := decrypt(recoveryKEK, &rec.RecoveryEnvelope)
	if err != nil {
		return nil, err
	}
	v, err := openRecord(path, rec, oldKey)
	if err != nil {
		return nil, err
	}
	if err := v.RekeyEdit(newKey, recoveryKEK, nil); err != nil {
		return nil, err
	}
	return v, nil
}

// RekeyEdit seals an unlocked vault under newKey and wraps newKey under recoveryKEK.
// edit, which may be nil, changes the data before it is sealed, so a caller's settings
// and the new keys land together or not at all.
func (v *Vault) RekeyEdit(newKey, recoveryKEK []byte, edit func(d *Data)) error {
	if len(newKey) != 32 || len(recoveryKEK) != 32 {
		return errCorrupt()
	}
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
	data := v.data.Clone()
	if edit != nil {
		edit(data)
	}
	raw, err := marshalJSON(data)
	if err != nil {
		return err
	}
	dataEnvelope, err := encrypt(newKey, raw)
	if err != nil {
		return err
	}
	recoveryEnvelope, err := encrypt(recoveryKEK, newKey)
	if err != nil {
		return err
	}
	next := *v.record
	next.DataEnvelope = dataEnvelope
	next.RecoveryEnvelope = recoveryEnvelope
	next.Generation = v.record.Generation + 1
	next.UpdatedAt = time.Now().UTC().Format(updatedAtLayout)
	if err := Save(v.Path, &next); err != nil {
		return err
	}
	for i := range v.key {
		v.key[i] = 0
	}
	v.key = append([]byte(nil), newKey...)
	v.record = &next
	v.data = data
	return nil
}
