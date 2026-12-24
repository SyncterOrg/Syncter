//go:build !js

package engine

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"testing"
	"time"
)

type locationsEnvelope struct {
	Success bool            `json:"success"`
	Data    json.RawMessage `json:"data"`
	Error   string          `json:"error"`
	Code    string          `json:"code"`
}

func decodeLocations(t *testing.T, raw string) locationsEnvelope {
	t.Helper()
	var env locationsEnvelope
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("envelope %q: %v", raw, err)
	}
	return env
}

func TestLocationsListStartsWithHomeAndFolders(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	if err := os.Mkdir(filepath.Join(home, "Documents"), 0o755); err != nil {
		t.Fatal(err)
	}

	env := decodeLocations(t, LocationsList())
	if !env.Success {
		t.Fatalf("LocationsList failed: %s", env.Error)
	}
	var data struct {
		Locations []struct {
			ID   string `json:"id"`
			Kind string `json:"kind"`
		} `json:"locations"`
	}
	if err := json.Unmarshal(env.Data, &data); err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, l := range data.Locations {
		ids = append(ids, l.ID)
	}
	sort.Strings(ids)
	if len(ids) != 2 || ids[0] != "local:documents" || ids[1] != "local:home" {
		t.Errorf("locations = %v", ids)
	}
}

func TestLocationsResolveErrors(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	cases := map[string]string{
		`{"id":"local:nowhere/x"}`: "UNKNOWN_LOCATION",
		`{"id":"local:home/../x"}`: "PATH_ESCAPE",
		`{"id":"bogus"}`:           "INVALID_LOCATION",
		`{"id":"snap:0000/0a1b"}`:  "REPOSITORY_NOT_CONNECTED",
		`not json`:                 "INVALID_INPUT",
	}
	for input, code := range cases {
		env := decodeLocations(t, LocationsResolve(input))
		if env.Success || env.Code != code {
			t.Errorf("%s: success=%v code=%q, want %q", input, env.Success, env.Code, code)
		}
	}
	env := decodeLocations(t, LocationsConnectionID(`{"remoteName":"not-registered"}`))
	if env.Success || env.Code != "UNKNOWN_LOCATION" {
		t.Errorf("unregistered remote: success=%v code=%q", env.Success, env.Code)
	}
}

func TestLocationsListingRoundTrip(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.WriteFile(filepath.Join(home, name), []byte("hi"), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	start := decodeLocations(t, LocationsListStart(`{"id":"local:home"}`))
	if !start.Success {
		t.Fatalf("start: %s", start.Error)
	}
	var started struct {
		ListingID string `json:"listing_id"`
		Cached    bool   `json:"cached"`
	}
	if err := json.Unmarshal(start.Data, &started); err != nil {
		t.Fatal(err)
	}
	if started.ListingID == "" {
		t.Fatal("no listing ID")
	}

	names := map[string]bool{}
	deadline := time.Now().Add(20 * time.Second)
	for {
		env := decodeLocations(t, LocationsListNext(started.ListingID))
		if !env.Success {
			t.Fatalf("next: %s (%s)", env.Error, env.Code)
		}
		var batch struct {
			Items []struct {
				ID   string `json:"id"`
				Name string `json:"name"`
			} `json:"items"`
			Done bool `json:"done"`
		}
		if err := json.Unmarshal(env.Data, &batch); err != nil {
			t.Fatal(err)
		}
		for _, it := range batch.Items {
			names[it.Name] = true
			if it.ID != "local:home/"+it.Name {
				t.Errorf("item ID %q", it.ID)
			}
		}
		if batch.Done {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("listing did not finish")
		}
	}
	if !names["a.txt"] || !names["b.txt"] {
		t.Errorf("names = %v", names)
	}
	if env := decodeLocations(t, LocationsListCancel(started.ListingID)); !env.Success {
		t.Errorf("cancel after done: %s", env.Error)
	}
}

// A sandboxed Mac app has its home folder in a container. The places are the
// person's own folders, and one that the sandbox keeps closed is named apart.
func TestDefaultPlacesInTheMacSandbox(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("the Mac sandbox")
	}
	home := t.TempDir()
	container := filepath.Join(home, "Library", "Containers", "org.example.app", "Data")
	for _, dir := range []string{filepath.Join(home, "Documents"), filepath.Join(container, "Documents")} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("HOME", container)
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	if got := defaultPlaces(); got["home"] != home || got["documents"] != filepath.Join(home, "Documents") {
		t.Fatalf("places = %v, want the folders in %s", got, home)
	}

	was := folderClosed
	folderClosed = func(path string) bool { return path == home }
	t.Cleanup(func() { folderClosed = was })
	var data struct {
		Locations []struct {
			ID string `json:"id"`
		} `json:"locations"`
		NeedsAccess []struct {
			ID   string `json:"id"`
			Root string `json:"root"`
		} `json:"needs_access"`
	}
	if err := json.Unmarshal(decodeLocations(t, LocationsList()).Data, &data); err != nil {
		t.Fatal(err)
	}
	if len(data.Locations) != 1 || data.Locations[0].ID != "local:documents" {
		t.Errorf("offered = %+v, want only Documents", data.Locations)
	}
	if len(data.NeedsAccess) != 1 || data.NeedsAccess[0].ID != "local:home" || data.NeedsAccess[0].Root != home {
		t.Errorf("needs access = %+v, want the home folder", data.NeedsAccess)
	}
}
