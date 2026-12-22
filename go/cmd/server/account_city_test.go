package main

import (
	"errors"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"testing"
)

// fakeCityDB stands in for the MMDB reader. It answers every lookup with one city.
type fakeCityDB struct {
	city string
}

func (f fakeCityDB) Lookup(_ net.IP, result any) error {
	record, ok := result.(*mmdbCityRecord)
	if !ok {
		return errors.New("unexpected result type")
	}
	if f.city == "" {
		return errors.New("no record")
	}
	record.City.Names = map[string]string{"en": f.city}
	return nil
}

func TestCityIsReadFromDatabaseName(t *testing.T) {
	resolver := mmdbCityResolver{db: fakeCityDB{city: "Bengaluru"}}
	if got := resolver.CityFor("203.0.113.7"); got != "Bengaluru" {
		t.Fatalf("city = %q, want Bengaluru", got)
	}
	if got := resolver.CityFor("not an address"); got != "" {
		t.Fatalf("unparseable address gave city %q", got)
	}
	empty := mmdbCityResolver{db: fakeCityDB{}}
	if got := empty.CityFor("203.0.113.7"); got != "" {
		t.Fatalf("lookup failure gave city %q", got)
	}
}

func TestDeviceListShowsCityFromResolver(t *testing.T) {
	s := newAccountTestServer(t)
	s.cities = mmdbCityResolver{db: fakeCityDB{city: "Bengaluru"}}
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, "city@example.com", device, sessionTestSignInKey(t))

	list := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, sessionString(t, session, "accessToken"))
	accountTestExpectStatus(t, list, http.StatusOK)
	view := accountTestMap(t, list)["devices"].([]any)[0].(map[string]any)
	if view["city"] != "Bengaluru" {
		t.Fatalf("device city = %v, want Bengaluru", view["city"])
	}
}

func TestCityStaysEmptyWithoutDatabase(t *testing.T) {
	t.Setenv("GEOIP_CITY_DB", "")
	if _, ok := openCityResolver().(noCityResolver); !ok {
		t.Fatal("unset GEOIP_CITY_DB should give the empty resolver")
	}

	t.Setenv("GEOIP_CITY_DB", filepath.Join(t.TempDir(), "missing.mmdb"))
	if _, ok := openCityResolver().(noCityResolver); !ok {
		t.Fatal("missing file should give the empty resolver")
	}

	garbage := filepath.Join(t.TempDir(), "garbage.mmdb")
	if err := os.WriteFile(garbage, []byte("not an mmdb file"), 0o600); err != nil {
		t.Fatalf("write file: %v", err)
	}
	t.Setenv("GEOIP_CITY_DB", garbage)
	if _, ok := openCityResolver().(noCityResolver); !ok {
		t.Fatal("unreadable file should give the empty resolver")
	}
}
