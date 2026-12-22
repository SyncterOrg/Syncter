package resticops

import (
	"strings"
	"unicode"
)

// DeviceHostname is the host name for the versions of a device that has none of its own:
// its label for people, or fallback when it has none, and a mark that tells it from other
// devices with the same label.
func DeviceHostname(label, fallback, mark string) string {
	label = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, label)
	if runes := []rune(strings.TrimSpace(label)); len(runes) > 48 {
		label = string(runes[:48])
	}
	if label = strings.TrimSpace(label); label == "" {
		label = fallback
	}
	return label + "-" + mark
}
