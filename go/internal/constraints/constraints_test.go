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
			name:  "on battery 20 percent with chargingOnly",
			rules: Rules{ChargingOnly: true},
			power: Power{HasBattery: true, Percent: 20},
		},
		{
			name:    "on battery 19 percent with chargingOnly",
			rules:   Rules{ChargingOnly: true},
			power:   Power{HasBattery: true, Percent: 19},
			reason:  "battery below 20%",
			blocked: true,
		},
		{
			name:    "on battery 15 percent with both switches",
			rules:   Rules{BatteryAware: true, ChargingOnly: true},
			power:   Power{HasBattery: true, Percent: 15},
			reason:  "battery below 20%",
			blocked: true,
		},
		{
			name:  "on battery 20 percent with both switches",
			rules: Rules{BatteryAware: true, ChargingOnly: true},
			power: Power{HasBattery: true, Percent: 20},
		},
		{
			name:  "on battery 20 percent with batteryAware",
			rules: Rules{BatteryAware: true},
			power: Power{HasBattery: true, Percent: 20},
		},
		{
			name:  "on battery 15 percent with chargingOnly off",
			rules: Rules{},
			power: Power{HasBattery: true, Percent: 15},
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
		{
			name: "battery line without a percentage is unknown",
			out: "Now drawing from 'Battery Power'\n" +
				" -InternalBattery-0 (id=1234)\t--%; discharging; 1:02 remaining present: true\n",
			want: Power{HasBattery: false},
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

	t.Run("unreadable capacity fails open with an error", func(t *testing.T) {
		dir := t.TempDir()
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "type"), "Battery\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "status"), "Discharging\n")

		if _, err := readSysfs(dir); err == nil {
			t.Fatal("readSysfs without capacity = nil error, want error")
		}
	})

	t.Run("the battery of a mouse does not count", func(t *testing.T) {
		dir := t.TempDir()
		writeSysfsFile(t, filepath.Join(dir, "hidpp_battery_0", "type"), "Battery\n")
		writeSysfsFile(t, filepath.Join(dir, "hidpp_battery_0", "scope"), "Device\n")
		writeSysfsFile(t, filepath.Join(dir, "hidpp_battery_0", "capacity"), "10\n")
		writeSysfsFile(t, filepath.Join(dir, "hidpp_battery_0", "status"), "Discharging\n")

		got, err := readSysfs(dir)
		if err != nil {
			t.Fatalf("readSysfs: %v", err)
		}
		if got != (Power{}) {
			t.Errorf("desktop with an empty mouse = %+v, want no battery", got)
		}

		writeSysfsFile(t, filepath.Join(dir, "BAT0", "type"), "Battery\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "scope"), "System\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "capacity"), "70\n")
		writeSysfsFile(t, filepath.Join(dir, "BAT0", "status"), "Discharging\n")
		if got, err = readSysfs(dir); err != nil || got != (Power{HasBattery: true, Percent: 70}) {
			t.Errorf("laptop with an empty mouse = %+v %v, want its own 70%%", got, err)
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

func TestExplicitMobileConditions(t *testing.T) {
	t.Cleanup(ClearConditions)
	cases := []struct {
		name   string
		rules  Rules
		cond   Conditions
		want   bool
		reason string
	}{
		{"charging low battery allowed", Rules{BatteryAware: true, ChargingOnly: true}, Conditions{BatteryPercent: 5, Charging: true, Network: "cellular"}, false, ""},
		{"unplugged below 20 chargingOnly waits", Rules{ChargingOnly: true}, Conditions{BatteryPercent: 19, Charging: false, Network: "wifi"}, true, "battery below 20%"},
		{"unplugged 20 batteryAware allowed", Rules{BatteryAware: true}, Conditions{BatteryPercent: 20, Charging: false, Network: "cellular"}, false, ""},
		{"wifiOnly blocks cellular", Rules{Network: "wifiOnly"}, Conditions{BatteryPercent: 80, Charging: false, Network: "cellular"}, true, "waiting for Wi-Fi"},
		{"unmeteredOnly blocks cellular", Rules{Network: "unmeteredOnly"}, Conditions{BatteryPercent: 80, Charging: false, Network: "cellular"}, true, "waiting for Wi-Fi"},
		{"wifiOnly allows wifi", Rules{Network: "wifiOnly"}, Conditions{BatteryPercent: 80, Charging: false, Network: "wifi"}, false, ""},
		{"unmeteredOnly allows ethernet", Rules{Network: "unmeteredOnly"}, Conditions{BatteryPercent: 80, Charging: false, Network: "ethernet"}, false, ""},
		{"wifiOnly allows offline local repo", Rules{Network: "wifiOnly"}, Conditions{BatteryPercent: 80, Charging: false, Network: "offline"}, false, ""},
		{"any network never blocks", Rules{Network: "any"}, Conditions{BatteryPercent: 80, Charging: false, Network: "cellular"}, false, ""},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			SetConditions(c.cond)
			reason, blocked := c.rules.Blocked()
			if blocked != c.want || reason != c.reason {
				t.Errorf("Blocked() = (%q,%v), want (%q,%v)", reason, blocked, c.reason, c.want)
			}
		})
	}
}
