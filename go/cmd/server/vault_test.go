package main

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
)

func TestVaultRequiresAuth(t *testing.T) {
	ts := newAccountTestServer(t)

	getRec := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/vault", nil, "")
	accountTestExpectStatus(t, getRec, http.StatusUnauthorized)

	putRec := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      map[string]any{"ciphertext": "abc"},
		"generation": 1,
	}, "")
	accountTestExpectStatus(t, putRec, http.StatusUnauthorized)
}

func TestVaultRoundTripAndMonotonicGeneration(t *testing.T) {
	ts := newAccountTestServer(t)
	_, token := ts.createUser(t, "vault@example.com", "correct horse battery")

	empty := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/vault", nil, token)
	accountTestExpectStatus(t, empty, http.StatusNotFound)
	emptyBody := accountTestMap(t, empty)
	if emptyBody["vault"] != nil {
		t.Fatalf("empty vault = %#v, want null", emptyBody["vault"])
	}

	firstVault := map[string]any{
		"version":    1,
		"generation": 1,
		"cipherText": "opaque-first",
	}
	first := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      firstVault,
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, first, http.StatusOK)
	if got := accountTestMap(t, first)["generation"]; got != float64(1) {
		t.Fatalf("put generation = %#v, want 1", got)
	}

	read := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/vault", nil, token)
	accountTestExpectStatus(t, read, http.StatusOK)
	var readBody struct {
		Vault      map[string]any `json:"vault"`
		Generation int64          `json:"generation"`
	}
	if err := json.Unmarshal(read.Body.Bytes(), &readBody); err != nil {
		t.Fatal(err)
	}
	if readBody.Generation != 1 || readBody.Vault["cipherText"] != "opaque-first" {
		t.Fatalf("unexpected vault response: %s", read.Body.String())
	}

	// Idempotent retry with the same bytes is allowed.
	same := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      firstVault,
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, same, http.StatusOK)

	// Same generation with different bytes is a conflict.
	conflict := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      map[string]any{"cipherText": "swapped"},
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, conflict, http.StatusConflict)
	if code := accountTestMap(t, conflict)["code"]; code != "generation_conflict" {
		t.Fatalf("conflict code = %#v", code)
	}

	secondVault := map[string]any{"version": 1, "cipherText": "opaque-second"}
	second := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      secondVault,
		"generation": 2,
	}, token)
	accountTestExpectStatus(t, second, http.StatusOK)

	stale := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      map[string]any{"cipherText": "stale"},
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, stale, http.StatusConflict)
	if code := accountTestMap(t, stale)["code"]; code != "stale_generation" {
		t.Fatalf("stale code = %#v", code)
	}

	read = accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/vault", nil, token)
	accountTestExpectStatus(t, read, http.StatusOK)
	if err := json.Unmarshal(read.Body.Bytes(), &readBody); err != nil {
		t.Fatal(err)
	}
	if readBody.Generation != 2 || readBody.Vault["cipherText"] != "opaque-second" {
		t.Fatalf("unexpected latest vault response: %s", read.Body.String())
	}
}

func TestVaultStoresOpaqueBytes(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "opaque@example.com", "correct horse battery")

	payload := map[string]any{"nonce": "n", "cipherText": "c", "mac": "m"}
	rec := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      payload,
		"generation": 7,
	}, token)
	accountTestExpectStatus(t, rec, http.StatusOK)

	var stored UserVault
	if err := ts.db.Where("user_id = ?", user.ID).First(&stored).Error; err != nil {
		t.Fatal(err)
	}
	if stored.Generation != 7 {
		t.Fatalf("stored generation = %d", stored.Generation)
	}
	var decoded map[string]any
	if err := json.Unmarshal(stored.Ciphertext, &decoded); err != nil {
		t.Fatalf("stored ciphertext is not JSON: %v", err)
	}
	if decoded["cipherText"] != "c" {
		t.Fatalf("stored ciphertext changed: %s", stored.Ciphertext)
	}
}

func TestVaultRejectsInvalidInput(t *testing.T) {
	ts := newAccountTestServer(t)
	_, token := ts.createUser(t, "invalid-vault@example.com", "correct horse battery")

	zero := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      map[string]any{"a": "b"},
		"generation": 0,
	}, token)
	accountTestExpectStatus(t, zero, http.StatusBadRequest)

	notObject := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      "not-an-object",
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, notObject, http.StatusBadRequest)

	missing := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, missing, http.StatusBadRequest)

	tooLargeVault := map[string]any{"cipherText": strings.Repeat("a", maxVaultBytes)}
	tooLarge := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      tooLargeVault,
		"generation": 1,
	}, token)
	accountTestExpectStatus(t, tooLarge, http.StatusRequestEntityTooLarge)
}
