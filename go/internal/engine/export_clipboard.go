//go:build !js

package engine

import (
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/clipboard"
)

// ClipboardCopySecret copies a recovery key or code on Windows. It stays on the
// clipboard for a minute.
func ClipboardCopySecret(text string) string {
	if err := clipboard.CopySecret(text, time.Minute); err != nil {
		return encodeResponse(false, nil, err.Error(), "CLIPBOARD_ERROR")
	}
	return encodeResponse(true, nil, "", "")
}
