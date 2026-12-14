// Package constraints reports whether an automatic run must wait for the
// machine's power state, applying the app's battery-aware and
// charging-only rules in the headless daemon.
package constraints

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// Power is the machine's power state.
type Power struct {
	HasBattery bool
	OnAC       bool // on external power (charging, full or plugged in)
	Percent    int  // 0-100; meaningful only when HasBattery
}

// ReadPower reads the current power state. Tests replace it.
var ReadPower = readPower

// LowBatteryPercent is the charge below which batteryAware skips a run.
const LowBatteryPercent = 20

// Rules are the constraints an automatic run must satisfy.
type Rules struct {
	Network      string // any|wifiOnly|unmeteredOnly; never blocks in the daemon
	BatteryAware bool
	ChargingOnly bool
}

// FromPolicy reads the rules from a backup policy JSON object (keys
// "network" default "any", "batteryAware" default true, "chargingOnly"
// default false; see frontend/lib/src/features/sync/domain/sync_types.dart
// SyncPolicy.fromJson).
func FromPolicy(raw json.RawMessage) Rules {
	rules := Rules{Network: "any", BatteryAware: true}
	var fields struct {
		Network      string `json:"network"`
		BatteryAware *bool  `json:"batteryAware"`
		ChargingOnly *bool  `json:"chargingOnly"`
	}
	if err := json.Unmarshal(raw, &fields); err != nil {
		return rules
	}
	// Unknown network values fall back to "any", as in the app.
	if fields.Network == "wifiOnly" || fields.Network == "unmeteredOnly" {
		rules.Network = fields.Network
	}
	if fields.BatteryAware != nil {
		rules.BatteryAware = *fields.BatteryAware
	}
	if fields.ChargingOnly != nil {
		rules.ChargingOnly = *fields.ChargingOnly
	}
	return rules
}

// Blocked reports whether an automatic run must wait, and why. Only
// automatic runs ask; manual runs are never gated. The network setting
// never blocks in the daemon: desktops and servers only see Wi-Fi or
// Ethernet (a phone hotspot also looks like Wi-Fi to the OS), the same as
// the app on desktop, so there is nothing to detect.
func (r Rules) Blocked() (reason string, blocked bool) {
	power, err := ReadPower()
	if err != nil {
		// An unreadable power state behaves as a machine with no battery:
		// it must never block a run.
		return "", false
	}
	if !power.HasBattery {
		return "", false
	}
	if r.ChargingOnly && !power.OnAC {
		return "waiting for a charger", true
	}
	if r.BatteryAware && !power.OnAC && power.Percent < LowBatteryPercent {
		return "battery below 20%", true
	}
	return "", false
}

// parsePmset parses `pmset -g batt` output (the darwin readPower). It lives
// here, not in power_darwin.go, so the tests cover it on any host.
func parsePmset(out string) Power {
	var power Power
	lines := strings.Split(out, "\n")
	if len(lines) > 0 && strings.Contains(lines[0], "'AC Power'") {
		power.OnAC = true
	}
	for _, line := range lines[1:] {
		if !strings.Contains(line, "InternalBattery") {
			continue
		}
		power.HasBattery = true
		if match := batteryPercentRE.FindStringSubmatch(line); match != nil {
			if n, err := strconv.Atoi(match[1]); err == nil {
				power.Percent = n
			}
		}
		break
	}
	return power
}

var batteryPercentRE = regexp.MustCompile(`(\d+)%`)

// readSysfs reads the power state from a Linux power_supply tree (the
// linux readPower). It lives here, not in power_linux.go, so the tests can
// build a fixture tree on any host.
func readSysfs(dir string) (Power, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		if os.IsNotExist(err) {
			return Power{}, nil
		}
		return Power{}, err
	}
	var power Power
	for _, entry := range entries {
		base := filepath.Join(dir, entry.Name())
		kind, err := readTrimmedFile(filepath.Join(base, "type"))
		if err != nil {
			continue // an entry without a readable type is not classifiable
		}
		switch kind {
		case "Battery":
			if !power.HasBattery {
				// The percent comes from the first battery found.
				if raw, err := readTrimmedFile(filepath.Join(base, "capacity")); err == nil {
					if n, err := strconv.Atoi(raw); err == nil {
						power.Percent = n
					}
				}
			}
			power.HasBattery = true
			if status, err := readTrimmedFile(filepath.Join(base, "status")); err == nil {
				switch status {
				case "Charging", "Full", "Not charging":
					power.OnAC = true
				}
			}
		case "Mains", "USB":
			if online, err := readTrimmedFile(filepath.Join(base, "online")); err == nil && online == "1" {
				power.OnAC = true
			}
		}
	}
	return power, nil
}

func readTrimmedFile(path string) (string, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(raw)), nil
}
