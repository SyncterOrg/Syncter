package constraints

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// stubPower replaces ReadPower for one test.
func stubPower(t *testing.T, power Power, readErr error) {
	t.Helper()
	original := ReadPower
	ReadPower = func() (Power, error) { return power, readErr }
	t.Cleanup(func() { ReadPower = original })
}

func TestBlocked(t *testing.T) {
	cases := []struct {
		name    string
		rules   Rules
		power   Power
		readErr error
		reason  string
		blocked bool
	}{
		{
			name:  "no battery never blocks",
			rules: Rules{BatteryAware: true, ChargingOnly: true},
			power: Power{},
		},
		{
			name:  "on AC at 5 percent",
			rules: Rules{BatteryAware: true, ChargingOnly: true},
			power: Power{HasBattery: true, OnAC: true, Percent: 5},
		},
		{
			name:    "on battery 15 percent with batteryAware",
			rules:   Rules{BatteryAware: true},
			power:   Power{HasBattery: true, Percent: 15},
			reason:  "battery below 20%",
			blocked: true,
		},
		{
			name:  "on battery 15 percent without batteryAware",
			rules: Rules{BatteryAware: false},
			power: Power{HasBattery: true, Percent: 15},
		},
		{
			name:    "on battery 90 percent with chargingOnly",
			rules:   Rules{ChargingOnly: true},
			power:   Power{HasBattery: true, Percent: 90},
			reason:  "waiting for a charger",
			blocked: true,
		},
		{
			name:    "chargingOnly wins over low battery",
			rules:   Rules{BatteryAware: true, ChargingOnly: true},
			power:   Power{HasBattery: true, Percent: 15},
			reason:  "waiting for a charger",
			blocked: true,
		},
		{
			name:    "read error never blocks",
			rules:   Rules{BatteryAware: true, ChargingOnly: true},
			readErr: errors.New("no power info"),
		},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			stubPower(t, c.power, c.readErr)
			reason, blocked := c.rules.Blocked()
			if blocked != c.blocked || reason != c.reason {
				t.Errorf("Blocked() = (%q, %v), want (%q, %v)",
					reason, blocked, c.reason, c.blocked)
			}
		})
	}
}

func TestFromPolicy(t *testing.T) {
	cases := []struct {
		name string
		raw  string
		want Rules
	}{
		{"empty object defaults", `{}`,
			Rules{Network: "any", BatteryAware: true}},
		{"explicit values", `{"network":"wifiOnly","batteryAware":false,"chargingOnly":true}`,
			Rules{Network: "wifiOnly", BatteryAware: false, ChargingOnly: true}},
		{"unmetered network", `{"network":"unmeteredOnly"}`,
			Rules{Network: "unmeteredOnly", BatteryAware: true}},
		{"unknown network is any", `{"network":"lan"}`,
			Rules{Network: "any", BatteryAware: true}},
		{"unreadable json keeps defaults", `{not json`,
			Rules{Network: "any", BatteryAware: true}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got := FromPolicy(json.RawMessage(c.raw))
			if got != c.want {
				t.Errorf("FromPolicy(%s) = %+v, want %+v", c.raw, got, c.want)
			}
		})
	}
}

func TestParsePmset(t *testing.T) {
	cases := []struct {
		name string
		out  string
		want Power
	}{
		{
			name: "charged on AC",
			out: "Now drawing from 'AC Power'\n" +
				" -InternalBattery-0 (id=1234)\t100%; charged; 0:00 remaining present: true\n",
			want: Power{HasBattery: true, OnAC: true, Percent: 100},
		},
		{
			name: "discharging on battery",
			out: "Now drawing from 'Battery Power'\n" +
				" -InternalBattery-0 (id=1234)\t15%; discharging; 1:02 remaining present: true\n",
			want: Power{HasBattery: true, Percent: 15},
		},
		{
			name: "Mac mini without battery",
			out:  "Now drawing from 'AC Power'\n",
			want: Power{OnAC: true},
		},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got := parsePmset(c.out)
			if got != c.want {
				t.Errorf("parsePmset() = %+v, want %+v", got, c.want)
			}
		})
	}
}

func writeSysfsFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatalf("mkdir %s: %v", filepath.Dir(path), err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatalf("write %s: %v", path, err)
	}
}

func TestReadSysfs(t *testing.T) {
	t.Run("battery discharging and AC offline", func(t *testing.T) {
		dir := t.TempDir()
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "type"), "Battery\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "capacity"), "15\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "status"), "Discharging\n")
		writeSysfsFile(t, filepath.Join(dir, "AC", "type"), "Mains\n")
		writeSysfsFile(t, filepath.Join(dir, "AC", "online"), "0\n")

		got, err := readSysfs(dir)
		if err != nil {
			t.Fatalf("readSysfs: %v", err)
		}
		want := Power{HasBattery: true, Percent: 15}
		if got != want {
			t.Errorf("readSysfs = %+v, want %+v", got, want)
		}
	})

	t.Run("AC online", func(t *testing.T) {
		dir := t.TempDir()
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "type"), "Battery\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "capacity"), "80\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "status"), "Charging\n")
		writeSysfsFile(t, filepath.Join(dir, "AC", "type"), "Mains\n")
		writeSysfsFile(t, filepath.Join(dir, "AC", "online"), "1\n")

		got, err := readSysfs(dir)
		if err != nil {
			t.Fatalf("readSysfs: %v", err)
		}
		want := Power{HasBattery: true, OnAC: true, Percent: 80}
		if got != want {
			t.Errorf("readSysfs = %+v, want %+v", got, want)
		}
	})

	t.Run("missing directory", func(t *testing.T) {
		got, err := readSysfs(filepath.Join(t.TempDir(), "absent"))
		if err != nil {
			t.Fatalf("readSysfs: %v", err)
		}
		if got != (Power{}) {
			t.Errorf("readSysfs = %+v, want zero Power", got)
		}
	})
}
