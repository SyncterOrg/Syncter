package drive

import (
	"encoding/base64"
	"unicode/utf16"
)

// Windows WebClient file size limit. WebClient refuses files above the default
// of about 50 MB; the fix raises it to the DWORD maximum, about 4 GB.
const (
	DefaultLimitBytes = 52428800
	FixedLimitBytes   = 4294967295
)

// Results of WindowsFileSizeLimitFix.
const (
	LimitDone      = "done"
	LimitCancelled = "cancelled"
	LimitFailed    = "failed"
)

// exitCancelled is ERROR_CANCELLED, the exit code of a declined UAC prompt.
const exitCancelled = 1223

// limitResult maps the exit status of the elevated helper to a result.
func limitResult(exit int) string {
	switch exit {
	case 0:
		return LimitDone
	case exitCancelled:
		return LimitCancelled
	}
	return LimitFailed
}

// encodePowerShell encodes a script for powershell -EncodedCommand: UTF-16LE,
// then base64. It keeps quoting out of the command line.
func encodePowerShell(script string) string {
	units := utf16.Encode([]rune(script))
	b := make([]byte, 0, len(units)*2)
	for _, u := range units {
		b = append(b, byte(u), byte(u>>8))
	}
	return base64.StdEncoding.EncodeToString(b)
}
