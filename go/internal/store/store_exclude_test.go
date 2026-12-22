package store

import (
	"encoding/json"
	"strings"
	"testing"
)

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
