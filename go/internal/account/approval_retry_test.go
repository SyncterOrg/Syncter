package account

import (
	"testing"
)

// TestApprovalCopyUploadRetriesWithoutAnotherNumber checks that an approved
// request whose device copy failed to upload is finished by a second call with
// the same number. The approver does not answer the request again.
func TestApprovalCopyUploadRetriesWithoutAnotherNumber(t *testing.T) {
	f := newFakeServer(t)
	email := "approval-retry@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	f.dropCopy(email, "password")

	b, _ := newTestDevice(t, f)
	res := signInPassword(t, f, b, email)
	if res.BundleOpen == nil || *res.BundleOpen {
		t.Fatalf("new device opened the bundle without a password copy: %+v", res)
	}
	req, err := b.RequestApproval()
	mustOK(t, err)
	list, err := a.ApprovalList()
	mustOK(t, err)
	if len(list) != 1 || list[0].ID != req.ApprovalID {
		t.Fatalf("approval list = %+v", list)
	}

	f.mu.Lock()
	f.copyWritesFail = 1
	f.mu.Unlock()
	_, err = a.ApprovalRespond(req.ApprovalID, req.Number, false)
	mustErr(t, err, "device_copy_failed")

	status, err := a.ApprovalRespond(req.ApprovalID, req.Number, false)
	mustOK(t, err)
	if status != "approved" {
		t.Fatalf("retry status = %q, want approved", status)
	}
	got, err := b.ApprovalStatus(req.ApprovalID)
	mustOK(t, err)
	if !got.BundleOpen {
		t.Fatal("new device did not open the bundle after the retry")
	}
}

// The approver's app stops before the copy is up. The next pass sends it, and nobody has
// to answer again. A device that was signed out meanwhile gets nothing.
func TestApprovedDeviceGetsItsCopyAfterARestart(t *testing.T) {
	for _, signedOut := range []bool{false, true} {
		f := newFakeServer(t)
		const email = "approval-restart@example.com"
		a, v := newTestDevice(t, f)
		signUpAndSetup(t, f, a, email)
		f.dropCopy(email, "password")
		b, _ := newTestDevice(t, f)
		signInPassword(t, f, b, email)
		req, err := b.RequestApproval()
		mustOK(t, err)
		f.mu.Lock()
		f.copyWritesFail = 1
		f.mu.Unlock()
		_, err = a.ApprovalRespond(req.ApprovalID, req.Number, false)
		mustErr(t, err, "device_copy_failed")
		status, err := b.Status()
		mustOK(t, err)
		if signedOut {
			_, err = a.SignOutDevice(status.DeviceID)
			mustOK(t, err)
		}

		a = NewService(v)
		runPass(a)
		st, err := a.loadState()
		mustOK(t, err)
		if len(st.ApprovedDevices) != 0 {
			t.Fatalf("signed out %v: the copy still waits after the pass", signedOut)
		}
		if signedOut {
			continue
		}
		got, err := b.ApprovalStatus(req.ApprovalID)
		mustOK(t, err)
		if !got.BundleOpen {
			t.Fatal("the approved device did not get its copy")
		}
	}
}
