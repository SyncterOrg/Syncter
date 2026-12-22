package main

import (
	"net/http"
	"net/http/httptest"
	"sort"
	"strconv"
	"testing"
	"time"
)

// approvalTestSetup gives an account a bundle and a phone device copy, then signs
// a laptop in. The laptop has no device copy yet.
type approvalTestSetup struct {
	s           *accountTestServer
	phoneToken  string
	phoneID     string
	laptop      sessionTestDevice
	laptopToken string
	laptopID    string
}

func newApprovalTestSetup(t *testing.T, email string) approvalTestSetup {
	t.Helper()
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, email)
	phoneToken := sessionString(t, phoneSession, "accessToken")
	phoneID := sessionDeviceID(t, phoneSession)
	accountTestExpectStatus(t, s.putBundleForTest(t, phoneToken, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, phoneToken, map[string]any{"kind": "device", "subject": phoneID}), http.StatusOK)

	laptop := newSessionTestDevice(t, "Laptop")
	laptopSession := s.loginForTest(t, email, laptop, key)
	return approvalTestSetup{
		s:           s,
		phoneToken:  phoneToken,
		phoneID:     phoneID,
		laptop:      laptop,
		laptopToken: sessionString(t, laptopSession, "accessToken"),
		laptopID:    sessionDeviceID(t, laptopSession),
	}
}

func (a approvalTestSetup) request(t *testing.T) (string, string) {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/device-approvals", nil, a.laptopToken)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	approval := accountTestMap(t, recorder)["approval"].(map[string]any)
	return approval["id"].(string), approval["number"].(string)
}

// pendingFromPhone returns the first request the phone's list shows, with its numbers.
func (a approvalTestSetup) pendingFromPhone(t *testing.T) (string, []string) {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/device-approvals", nil, a.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	list := accountTestMap(t, recorder)["approvals"].([]any)
	if len(list) == 0 {
		t.Fatal("phone sees no pending request")
	}
	view := list[0].(map[string]any)
	var numbers []string
	for _, raw := range view["numbers"].([]any) {
		numbers = append(numbers, raw.(string))
	}
	return view["id"].(string), numbers
}

func (a approvalTestSetup) respond(t *testing.T, token, id string, body map[string]any) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/device-approvals/"+id+"/respond", body, token)
}

func (a approvalTestSetup) poll(t *testing.T, id string) map[string]any {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/device-approvals/"+id, nil, a.laptopToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)
}

func decoyFor(right string, numbers []string) string {
	for _, number := range numbers {
		if number != right {
			return number
		}
	}
	return ""
}

func TestApprovalWithRightNumberDeliversDeviceCopy(t *testing.T) {
	a := newApprovalTestSetup(t, "approve@example.com")
	id, right := a.request(t)

	listID, numbers := a.pendingFromPhone(t)
	if listID != id {
		t.Fatalf("list shows request %s, want %s", listID, id)
	}
	if len(numbers) != 3 || !containsNumber(numbers, right) {
		t.Fatalf("numbers %v do not include the right one %s", numbers, right)
	}

	pending := a.poll(t, id)
	if pending["status"] != "pending" || pending["deviceCopy"] != nil {
		t.Fatalf("poll while pending: %v", pending)
	}

	answer := a.respond(t, a.phoneToken, id, map[string]any{"number": right})
	accountTestExpectStatus(t, answer, http.StatusOK)
	if accountTestMap(t, answer)["status"] != "approved" {
		t.Fatalf("right number: %s", answer.Body.String())
	}

	// Approved, but the copy comes only after the approver uploads it.
	beforeCopy := a.poll(t, id)
	if beforeCopy["status"] != "approved" || beforeCopy["deviceCopy"] != nil {
		t.Fatalf("approved before copy: %v", beforeCopy)
	}
	accountTestExpectStatus(t, a.s.putCopyForTest(t, a.phoneToken, map[string]any{
		"kind": "device", "subject": a.laptopID,
	}), http.StatusOK)

	delivered := a.poll(t, id)
	if delivered["status"] != "approved" || delivered["deviceCopy"] == nil {
		t.Fatalf("copy not delivered: %v", delivered)
	}
	bundle := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, a.laptopToken)
	accountTestExpectStatus(t, bundle, http.StatusOK)
	if accountTestMap(t, bundle)["deviceCopy"] == nil {
		t.Fatalf("laptop bundle read has no device copy: %s", bundle.Body.String())
	}
}

func TestApprovalWithWrongNumberOrNotMeIsDeniedOnce(t *testing.T) {
	a := newApprovalTestSetup(t, "deny@example.com")
	id, right := a.request(t)
	_, numbers := a.pendingFromPhone(t)

	wrong := a.respond(t, a.phoneToken, id, map[string]any{"number": decoyFor(right, numbers)})
	accountTestExpectStatus(t, wrong, http.StatusOK)
	if accountTestMap(t, wrong)["status"] != "denied" {
		t.Fatalf("wrong number: %s", wrong.Body.String())
	}
	again := a.respond(t, a.phoneToken, id, map[string]any{"number": right})
	accountTestExpectStatus(t, again, http.StatusConflict)
	if accountTestMap(t, again)["code"] != "approval_resolved" {
		t.Fatalf("second attempt: %s", again.Body.String())
	}
	if got := a.poll(t, id)["status"]; got != "denied" {
		t.Fatalf("poll after denial = %v", got)
	}

	id, _ = a.request(t)
	notMe := a.respond(t, a.phoneToken, id, map[string]any{"notMe": true})
	accountTestExpectStatus(t, notMe, http.StatusOK)
	if accountTestMap(t, notMe)["status"] != "denied" {
		t.Fatalf("not me: %s", notMe.Body.String())
	}
	accountTestExpectStatus(t, a.respond(t, a.phoneToken, id, map[string]any{"notMe": true}), http.StatusConflict)
}

func TestApprovalNeedsAnAnswer(t *testing.T) {
	a := newApprovalTestSetup(t, "answer@example.com")
	id, _ := a.request(t)
	recorder := a.respond(t, a.phoneToken, id, map[string]any{})
	accountTestExpectStatus(t, recorder, http.StatusBadRequest)
}

func TestNewDeviceCannotApproveOwnRequest(t *testing.T) {
	a := newApprovalTestSetup(t, "self-approve@example.com")
	id, right := a.request(t)
	recorder := a.respond(t, a.laptopToken, id, map[string]any{"number": right})
	accountTestExpectStatus(t, recorder, http.StatusForbidden)
	if got := a.poll(t, id)["status"]; got != "pending" {
		t.Fatalf("own request answered: %v", got)
	}
}

func TestApprovalExpiresAndCanBeRequestedAgain(t *testing.T) {
	a := newApprovalTestSetup(t, "expire@example.com")
	id, right := a.request(t)

	if err := a.s.db.Model(&DeviceApproval{}).Where("id = ?", id).
		Update("expires_at", time.Now().Add(-time.Second)).Error; err != nil {
		t.Fatalf("expire request: %v", err)
	}
	late := a.respond(t, a.phoneToken, id, map[string]any{"number": right})
	accountTestExpectStatus(t, late, http.StatusGone)
	if accountTestMap(t, late)["code"] != "approval_expired" {
		t.Fatalf("late answer: %s", late.Body.String())
	}
	if got := a.poll(t, id)["status"]; got != "expired" {
		t.Fatalf("poll after expiry = %v", got)
	}
	listed := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/device-approvals", nil, a.phoneToken))
	if len(listed["approvals"].([]any)) != 0 {
		t.Fatalf("expired request still listed: %v", listed)
	}

	newID, newRight := a.request(t)
	if newID == id {
		t.Fatal("request again reused the old id")
	}
	accountTestExpectStatus(t, a.respond(t, a.phoneToken, newID, map[string]any{"number": newRight}), http.StatusOK)

	// The earlier request is replaced, not kept beside the new one.
	gone := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/device-approvals/"+id, nil, a.laptopToken)
	accountTestExpectStatus(t, gone, http.StatusNotFound)
}

func TestApprovalShowsNoRightAnswerToEitherSide(t *testing.T) {
	a := newApprovalTestSetup(t, "hidden@example.com")
	id, _ := a.request(t)

	// The new device sees only its own status, never the three numbers.
	poll := a.poll(t, id)
	for _, key := range []string{"numbers", "choices", "number"} {
		if _, ok := poll[key]; ok {
			t.Fatalf("new device poll exposes %q: %v", key, poll)
		}
	}

	// The approver sees the three numbers and no field that marks the right one.
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/device-approvals", nil, a.phoneToken)
	view := accountTestMap(t, recorder)["approvals"].([]any)[0].(map[string]any)
	var keys []string
	for key := range view {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	want := []string{"city", "deviceId", "deviceName", "expiresAt", "id", "kind", "numbers", "platform", "requestedAt", "wrappingPublicKey"}
	if len(keys) != len(want) {
		t.Fatalf("approval view keys = %v, want %v", keys, want)
	}
	for i := range want {
		if keys[i] != want[i] {
			t.Fatalf("approval view keys = %v, want %v", keys, want)
		}
	}
	if view["deviceName"] != "Laptop" || view["platform"] != "macos" {
		t.Fatalf("approval view device: %v", view)
	}
	if view["deviceId"] == "" || view["wrappingPublicKey"] == "" {
		t.Fatalf("approval view lacks the device copy fields: %v", view)
	}
}

func TestApprovalNeedsBundleAndConfirmedEmail(t *testing.T) {
	s := newAccountTestServer(t)
	key := sessionTestSignInKey(t)
	phone := newSessionTestDevice(t, "Phone")
	phoneSession := s.signUpForTest(t, "no-bundle@example.com", phone, key)
	token := sessionString(t, phoneSession, "accessToken")

	unconfirmed := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/device-approvals", nil, token)
	accountTestExpectStatus(t, unconfirmed, http.StatusForbidden)

	s.confirmEmailForTest(t, token)
	noBundle := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/device-approvals", nil, token)
	accountTestExpectStatus(t, noBundle, http.StatusNotFound)
}

func TestApprovalNumbersAreTwoDigitsAndShuffled(t *testing.T) {
	positions := map[int]int{}
	for i := 0; i < 300; i++ {
		right, choices, err := deviceApprovalNumbers()
		if err != nil {
			t.Fatalf("numbers: %v", err)
		}
		if len(choices) != 3 || !containsNumber(choices, right) {
			t.Fatalf("choices %v do not hold right %s", choices, right)
		}
		seen := map[string]bool{}
		for pos, number := range choices {
			value, err := strconv.Atoi(number)
			if err != nil || value < 10 || value > 99 || seen[number] {
				t.Fatalf("bad choice %q in %v", number, choices)
			}
			seen[number] = true
			if number == right {
				positions[pos]++
			}
		}
	}
	for pos := 0; pos < 3; pos++ {
		if positions[pos] == 0 {
			t.Fatalf("right number never in position %d: %v", pos, positions)
		}
	}
}

func containsNumber(numbers []string, target string) bool {
	for _, number := range numbers {
		if number == target {
			return true
		}
	}
	return false
}
