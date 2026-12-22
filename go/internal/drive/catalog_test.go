package drive

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func TestSideBaseNameIsLastFolder(t *testing.T) {
	cases := map[string]PairEndpoint{
		"Photos":   {Kind: "local", LocalPath: "/home/u/Photos"},
		"Old":      {Kind: "local", LocalPath: "/mnt/x/Old/"},
		"":         {Kind: "remote", Path: ""},
		"2026":     {Kind: "remote", Path: "/Backups/2026/"},
		"Root dir": {Kind: "remote", Path: "Root dir"},
	}
	for want, ep := range cases {
		if want == "" {
			if got := sideBaseName(ep); got != "" {
				t.Errorf("connection root base = %q, want empty", got)
			}
			continue
		}
		if got := sideBaseName(ep); got != want {
			t.Errorf("sideBaseName(%+v) = %q, want %q", ep, got, want)
		}
	}
}

func TestConnectionRootUsesConnectionName(t *testing.T) {
	conns := []store.Connection{{ID: "conn-1", DisplayName: "Work drive"}}
	if got := connectionName(conns, "conn-1"); got != "Work drive" {
		t.Fatalf("connectionName = %q", got)
	}
	if got := connectionName(conns, "other"); got != "" {
		t.Fatalf("unknown connection = %q", got)
	}
}

func TestPairSideFindsEachIndex(t *testing.T) {
	p := store.SyncPair{
		Sources:      []byte(`[{"kind":"local","localPath":"/a"},{"kind":"remote","remoteName":"c1","path":"/x"}]`),
		Destinations: []byte(`[{"kind":"local","localPath":"/b"}]`),
	}
	if ep, ok := PairSide(p, "a1"); !ok || ep.RemoteName != "c1" {
		t.Fatalf("a1 = %+v %v", ep, ok)
	}
	if ep, ok := PairSide(p, "b0"); !ok || ep.LocalPath != "/b" {
		t.Fatalf("b0 = %+v %v", ep, ok)
	}
	if _, ok := PairSide(p, "b1"); ok {
		t.Fatal("b1 exists")
	}
}

func TestPairFolderNamesClashGetSuffix(t *testing.T) {
	names := namesOf([]Named{
		{Name: "Photos (source)", Key: "a0"},
		{Name: "Photos (source)", Key: "a1"},
		{Name: "Photos (source)", Key: "a2"},
	})
	want := []string{"Photos (source)", "Photos (source) (2)", "Photos (source) (3)"}
	for i := range want {
		if names[i] != want[i] {
			t.Fatalf("names = %v, want %v", names, want)
		}
	}
}

func TestLocalSideAtDiskRootIsNamedThisDevice(t *testing.T) {
	for _, folder := range []string{"", "/"} {
		if got := sideBaseName(PairEndpoint{Kind: "local", LocalPath: folder}); got != "This device" {
			t.Fatalf("sideBaseName(%q) = %q", folder, got)
		}
	}
	if got := sideBaseName(PairEndpoint{Kind: "local", LocalPath: "/Users/me/Photos"}); got != "Photos" {
		t.Fatalf("named folder = %q", got)
	}
}
