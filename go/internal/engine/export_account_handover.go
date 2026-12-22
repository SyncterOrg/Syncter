//go:build !js

package engine

// ============================================================================
// ACCOUNT EXPORTS — key handover after a reset and the account pass
// ============================================================================

// AccountPass runs one account pass now: keys go to waiting devices, keys are
// taken when this device waits for them, and the team pass runs. The app calls
// it at start and on resume. A pass already running makes this call a no-op
// with "skipped": true.
func AccountPass(inputJSON string) string {
	res, err := accountService().Pass()
	if err != nil {
		return accountFail(err)
	}
	// An interrupted retirement of the local recovery key resumes here.
	_ = RetireLocalRecoveryKey()
	return accountOK(res)
}

// AccountHandoverNotMe answers "This wasn't me" on a key handover alert. It
// signs out the device that received the keys.
func AccountHandoverNotMe(inputJSON string) string {
	var in struct {
		HandoverID string `json:"handoverId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	id, err := accountService().HandoverNotMe(in.HandoverID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true, "deviceId": id})
}
