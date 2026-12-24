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
	"sync"
)

// Power is the machine's power state.
type Power struct {
	HasBattery bool
	OnAC       bool // on external power (charging, full or plugged in)
	Percent    int  // 0-100; meaningful only when HasBattery
}

// ReadPower reads the current power state. Tests replace it.
var ReadPower = readPower

// Conditions are explicit mobile/worker device conditions supplied by the
// app (battery, charger, network). When set they replace ReadPower for
// automatic-run checks.
type Conditions struct {
	BatteryPercent int
	Charging       bool
	Network        string // wifi|cellular|ethernet|offline
}

var (
	conditionsMu sync.RWMutex
	override     *Conditions
)

// SetConditions installs explicit device conditions for automatic runs.
func SetConditions(c Conditions) {
	conditionsMu.Lock()
	copy := c
	override = &copy
	conditionsMu.Unlock()
}

// ClearConditions removes the explicit conditions and falls back to the
// platform power reader.
func ClearConditions() {
	conditionsMu.Lock()
	override = nil
	conditionsMu.Unlock()
}

func currentConditions() (Conditions, bool) {
	conditionsMu.RLock()
	defer conditionsMu.RUnlock()
	if override == nil {
		return Conditions{}, false
	}
	return *override, true
}

// LowBatteryPercent is the charge below which batteryAware and chargingOnly
// skip a run. With more charge, a run goes ahead without a charger.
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
	explicit, hasExplicit := currentConditions()
	if hasExplicit {
		if (r.BatteryAware || r.ChargingOnly) && !explicit.Charging && explicit.BatteryPercent < LowBatteryPercent {
			return "battery below 20%", true
		}
		// Offline is allowed: a local repository needs no network. A mobile
		// connection on cellular alone waits for Wi-Fi when the policy asks
		// for Wi-Fi or unmetered only.
		if (r.Network == "wifiOnly" || r.Network == "unmeteredOnly") && explicit.Network == "cellular" {
			return "waiting for Wi-Fi", true
		}
		return "", false
	}
	power, err := ReadPower()
	if err != nil {
		// An unreadable power state behaves as a machine with no battery:
		// it must never block a run.
		return "", false
	}
	if !power.HasBattery {
		return "", false
	}
	if (r.BatteryAware || r.ChargingOnly) && !power.OnAC && power.Percent < LowBatteryPercent {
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
		// A battery line without a readable percentage is treated as an
		// unknown power state, like a machine with no battery: never block.
		if match := batteryPercentRE.FindStringSubmatch(line); match != nil {
			if n, err := strconv.Atoi(match[1]); err == nil {
				power.HasBattery = true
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
		if scope, err := readTrimmedFile(filepath.Join(base, "scope")); err == nil && scope == "Device" {
			continue // the battery of a mouse, keyboard or headset
		}
		switch kind {
		case "Battery":
			if !power.HasBattery {
				// The percent comes from the first battery found. If it cannot
				// be read, fail open: report an error so Blocked never runs.
				raw, err := readTrimmedFile(filepath.Join(base, "capacity"))
				if err != nil {
					return Power{}, err
				}
				n, err := strconv.Atoi(raw)
				if err != nil {
					return Power{}, err
				}
				power.Percent = n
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
