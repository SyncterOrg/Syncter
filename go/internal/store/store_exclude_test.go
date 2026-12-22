package store

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func TestSchema12IsOlderThanStore(t *testing.T) {
	path := newTestDB(t)
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(`PRAGMA user_version = 12`); err != nil {
		raw.Close()
		t.Fatal(err)
	}
	raw.Close()
	if _, err := Open(path); err == nil {
		t.Fatal("Open succeeded on schema 12, want older-schema error")
	} else if want := fmt.Sprintf("schema 12 is older than %d", SupportedSchemaVersion); !strings.Contains(err.Error(), want) {
		t.Fatalf("error = %v, want %q", err, want)
	}
}

func TestExcludeJSONDefaultsAndJSONOutput(t *testing.T) {
	s := mustOpen(t, newTestDB(t))
	if err := s.UpsertRepository(Repository{
		ID: "repo-default", Name: "Default", Path: "/srv/default", Type: "local", RemoteName: "local",
	}); err != nil {
		t.Fatal(err)
	}
	repo, err := s.Repository("repo-default")
	if err != nil {
		t.Fatal(err)
	}
	if string(repo.ExcludeJSON) != "{}" {
		t.Fatalf("repository default ExcludeJSON = %s, want {}", repo.ExcludeJSON)
	}
	rawJSON, err := json.Marshal(repo)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(rawJSON), `"excludeRules":{}`) {
		t.Fatalf("repository JSON = %s, want excludeRules", rawJSON)
	}

	if err := s.SaveSyncPair(SyncPair{
		ID: "pair-default", RepositoryID: "repo-default", Name: "Pair",
		Mode: "copy", Status: "idle", CreatedAt: 1, UpdatedAt: 1,
	}); err != nil {
		t.Fatal(err)
	}
	pair, err := s.SyncPair("pair-default")
	if err != nil {
		t.Fatal(err)
	}
	if string(pair.ExcludeJSON) != "{}" {
		t.Fatalf("pair default ExcludeJSON = %s, want {}", pair.ExcludeJSON)
	}
	rawJSON, err = json.Marshal(pair)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(rawJSON), `"excludeRules":{}`) {
		t.Fatalf("pair JSON = %s, want excludeRules", rawJSON)
	}
}
