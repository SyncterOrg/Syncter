package account

import (
	"maps"
	"strings"
)

// ApprovalRequest is what a new device shows while it waits for approval.
type ApprovalRequest struct {
	ApprovalID string `json:"approvalId"`
	Number     string `json:"number"`
	ExpiresAt  int64  `json:"expiresAt"`
}

// RequestApproval asks the account's other devices to approve this device.
// A new request replaces the earlier one.
func (s *Service) RequestApproval() (ApprovalRequest, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var resp struct {
		Approval struct {
			ID        string `json:"id"`
			Number    string `json:"number"`
			ExpiresAt int64  `json:"expiresAt"`
		} `json:"approval"`
	}
	if err := s.authed("POST", "/accounts/device-approvals", nil, &resp); err != nil {
		return ApprovalRequest{}, err
	}
	return ApprovalRequest{
		ApprovalID: resp.Approval.ID,
		Number:     resp.Approval.Number,
		ExpiresAt:  resp.Approval.ExpiresAt,
	}, nil
}

// ApprovalStatusResult is the new device's view of its request.
type ApprovalStatusResult struct {
	Status     string `json:"status"`
	BundleOpen bool   `json:"bundleOpen"`
}

// ApprovalStatus reads the request. On approval with a delivered device copy
// it opens the bundle.
func (s *Service) ApprovalStatus(id string) (ApprovalStatusResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return ApprovalStatusResult{}, err
	}
	var resp struct {
		Status     string      `json:"status"`
		DeviceCopy *copyObject `json:"deviceCopy"`
	}
	if err := s.authedWith(st, "GET", "/accounts/device-approvals/"+escape(id), nil, &resp); err != nil {
		return ApprovalStatusResult{}, err
	}
	if resp.Status == "approved" && resp.DeviceCopy != nil && s.bundle == nil {
		key, err := openFromDevice(st.WrappingPrivateKey, resp.DeviceCopy.WrappedKey)
		if err != nil {
			return ApprovalStatusResult{}, fail("bundle_tampered")
		}
		var keys bundleResp
		if err := s.authedWith(st, "GET", "/accounts/keys", nil, &keys); err != nil {
			zero(key)
			return ApprovalStatusResult{}, err
		}
		if err := s.openedLocked(st, s.adoptBundle(st, key, keys, false)); err != nil {
			return ApprovalStatusResult{}, err
		}
	}
	return ApprovalStatusResult{Status: resp.Status, BundleOpen: s.bundle != nil}, nil
}

// Approval is a pending request as the approver sees it. The three numbers
// are in random order and do not say which one is right.
type Approval struct {
	ID string `json:"id"`
	// Kind is "device" for a new device's approval request, or "sign_in" for a
	// "Tap on another device" sign-in. A sign-in is answered without a device copy.
	Kind        string   `json:"kind"`
	DeviceName  string   `json:"deviceName"`
	Platform    string   `json:"platform"`
	City        string   `json:"city"`
	RequestedAt string   `json:"requestedAt"`
	ExpiresAt   int64    `json:"expiresAt"`
	Numbers     []string `json:"numbers"`
}

// approvalRow adds the new device's id and wrapping key, which only the engine
// reads.
type approvalRow struct {
	Approval
	DeviceID          string `json:"deviceId"`
	WrappingPublicKey string `json:"wrappingPublicKey"`
}

func (s *Service) approvalRows(st *state) ([]approvalRow, error) {
	var resp struct {
		Approvals []approvalRow `json:"approvals"`
	}
	if err := s.authedWith(st, "GET", "/accounts/device-approvals", nil, &resp); err != nil {
		return nil, err
	}
	return resp.Approvals, nil
}

// ApprovalList returns the pending requests from the account's other devices.
func (s *Service) ApprovalList() ([]Approval, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return nil, err
	}
	rows, err := s.approvalRows(st)
	if err != nil {
		return nil, err
	}
	out := make([]Approval, 0, len(rows))
	for _, r := range rows {
		out = append(out, r.Approval)
	}
	return out, nil
}

// ApprovalRespond answers a request with a number, or with notMe. On approval
// it seals the bundle key to the new device and uploads the device copy.
// It returns "approved" or "denied".
func (s *Service) ApprovalRespond(id, number string, notMe bool) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return "", err
	}
	if s.bundle == nil {
		return "", fail("bundle_locked")
	}
	if dev, ok := st.ApprovedDevices[id]; ok {
		if err := s.uploadApprovalCopy(st, id, dev); err != nil {
			return "", fail("device_copy_failed")
		}
		return "approved", nil
	}
	body := map[string]any{"notMe": true}
	if !notMe {
		number = strings.TrimSpace(number)
		if !validNumber(number) {
			return "", fail("number_invalid")
		}
		body = map[string]any{"number": number}
	}
	rows, err := s.approvalRows(st)
	if err != nil {
		return "", err
	}
	var row *approvalRow
	for i := range rows {
		if rows[i].ID == id {
			row = &rows[i]
		}
	}
	if row == nil {
		return "", fail("approval_not_found")
	}
	if row.Kind == "sign_in" {
		return s.answerSignInTap(st, id, body)
	}
	// Check the copy target before the server approves: an approval whose
	// copy cannot be made would leave the new device waiting.
	if row.DeviceID == "" || len(unb64(row.WrappingPublicKey)) != 32 {
		return "", fail("device_copy_failed")
	}
	var resp struct {
		Status string `json:"status"`
	}
	if err := s.authedWith(st, "POST", "/accounts/device-approvals/"+escape(id)+"/respond", body, &resp); err != nil {
		return "", err
	}
	if resp.Status != "approved" {
		return resp.Status, nil
	}
	// The server counts the request as answered now, so the copy must follow even when
	// this device stops here.
	dev := approvedDevice{DeviceID: row.DeviceID, WrappingPublicKey: row.WrappingPublicKey}
	if st.ApprovedDevices == nil {
		st.ApprovedDevices = map[string]approvedDevice{}
	}
	st.ApprovedDevices[id] = dev
	if err := s.saveState(st); err != nil {
		return "", err
	}
	if err := s.uploadApprovalCopy(st, id, dev); err != nil {
		return "", fail("device_copy_failed")
	}
	return "approved", nil
}

// uploadApprovalCopy makes the device copy for an approved request. After a failure
// the device stays in the account setting, and the next answer or pass tries again.
func (s *Service) uploadApprovalCopy(st *state, id string, dev approvedDevice) error {
	sealed, err := sealForDevice(unb64(dev.WrappingPublicKey), s.bundle.key)
	if err != nil {
		return err
	}
	err = s.authedWith(st, "PUT", "/accounts/keys/copies", map[string]string{
		"kind":       "device",
		"subject":    dev.DeviceID,
		"wrappedKey": sealed,
	}, nil)
	if err != nil && codeOf(err) != "device_not_found" {
		return err
	}
	// A device that was signed out meanwhile needs no copy any more.
	delete(st.ApprovedDevices, id)
	if serr := s.saveState(st); err == nil {
		err = serr
	}
	return err
}

// sendApprovedCopies gives the devices approved here the copies that did not upload.
func (s *Service) sendApprovedCopies(st *state) error {
	var first error
	for id, dev := range maps.Clone(st.ApprovedDevices) {
		if s.bundle == nil {
			return fail("bundle_locked") // a remote wipe took the keys meanwhile
		}
		if err := s.uploadApprovalCopy(st, id, dev); err != nil && codeOf(err) != "device_not_found" && first == nil {
			first = err
		}
	}
	return first
}

// validNumber accepts exactly two digits from 10 to 99.
func validNumber(n string) bool {
	if len(n) != 2 || n[0] < '1' || n[0] > '9' || n[1] < '0' || n[1] > '9' {
		return false
	}
	return true
}

// answerSignInTap answers a sign-in tap. Nothing is handed over: the new device
// has no key to receive one, so the approval ends at the server's answer.
func (s *Service) answerSignInTap(st *state, id string, body map[string]any) (string, error) {
	var resp struct {
		Status string `json:"status"`
	}
	if err := s.authedWith(st, "POST", "/accounts/device-approvals/"+escape(id)+"/respond", body, &resp); err != nil {
		return "", err
	}
	return resp.Status, nil
}
