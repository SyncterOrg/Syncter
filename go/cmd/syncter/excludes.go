package main

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
)

func parseFollowFlag(value, flagName string) (*bool, error) {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "follow":
		return ignore.BoolPtr(true), nil
	case "skip":
		return ignore.BoolPtr(false), nil
	default:
		return nil, fmt.Errorf("%s must be follow or skip (got %q)", flagName, value)
	}
}

func applyExcludeFlags(rules *ignore.Rules, paths, patterns []string) error {
	for _, value := range paths {
		if strings.TrimSpace(value) == "" {
			continue
		}
		abs, err := filepath.Abs(value)
		if err != nil {
			return fmt.Errorf("--exclude-path %q: %w", value, err)
		}
		// Slash form on every platform, so a stored list reads
		// the same on Windows and macOS/Linux.
		rules.Entries = append(rules.Entries, ignore.Entry{
			Kind:  ignore.KindPath,
			Value: filepath.ToSlash(filepath.Clean(abs)),
		})
	}
	for _, value := range patterns {
		if strings.TrimSpace(value) == "" {
			continue
		}
		rules.Entries = append(rules.Entries, ignore.Entry{
			Kind:  ignore.KindPattern,
			Value: value,
		})
	}
	return nil
}

func rulesJSON(rules ignore.Rules) json.RawMessage {
	return json.RawMessage(rules.JSON())
}

func excludedEntriesText(rules ignore.Rules) string {
	values := []string{}
	for _, entry := range rules.Entries {
		if strings.TrimSpace(entry.Value) == "" {
			continue
		}
		values = append(values, entry.Value)
	}
	if len(values) == 0 {
		return "-"
	}
	return strings.Join(values, ", ")
}

func followAnswerText(answer *bool) string {
	if answer == nil {
		return "-"
	}
	if *answer {
		return "yes"
	}
	return "no"
}
