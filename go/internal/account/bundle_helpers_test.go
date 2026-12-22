package account

import (
	"encoding/json"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// putBackupKey sets a backup key in a bundle as a change made now.
func putBackupKey(b *Bundle, id, password string) {
	raw, _ := json.Marshal(password)
	b.BackupKeys.Put(id, raw, time.Now().UnixMilli())
}

// backupKeyOf returns the live backup key of id, or "" when the bundle has none.
func backupKeyOf(b Bundle, id string) string {
	raw, ok := keystore.Live(b.BackupKeys)[id]
	if !ok {
		return ""
	}
	var pw string
	if err := json.Unmarshal(raw, &pw); err != nil {
		return ""
	}
	return pw
}
