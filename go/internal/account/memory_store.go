package account

import (
	"errors"
	"maps"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// memoryStore keeps the account's local state in memory. The web build uses it
// instead of the device vault: nothing is written to browser storage, and a
// reload signs the browser out.
type memoryStore struct {
	mu       sync.Mutex
	settings map[string]any
}

func (m *memoryStore) Unlocked() bool { return true }

func (m *memoryStore) Refresh() error { return nil }

func (m *memoryStore) Setting(key string) (any, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.settings[key]
	return v, ok
}

func (m *memoryStore) SetSetting(key string, value any) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if value == nil {
		delete(m.settings, key)
		return nil
	}
	m.settings[key] = value
	return nil
}

func (m *memoryStore) EditData(edit func(d *vault.Data) error) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	next := vault.Data{BackupKeys: map[string]string{}, Settings: maps.Clone(m.settings)}
	if err := edit(&next); err != nil {
		if errors.Is(err, vault.ErrNoChange) {
			return nil
		}
		return err
	}
	m.settings = next.Settings
	return nil
}

// NewMemoryService makes a service whose local state lives only in memory.
func NewMemoryService() *Service {
	s := NewService(nil)
	s.vault = &memoryStore{settings: map[string]any{}}
	return s
}
