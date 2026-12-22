//go:build !js

package engine

// ============================================================================
// ACCOUNT EXPORTS — security alerts and backup key export reports
// ============================================================================

// AccountAlertsList lists the security alerts this device has not caused.
func AccountAlertsList(inputJSON string) string {
	res, err := accountService().Alerts()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountAlertsRead marks alerts read on this device. An empty or missing
// list marks every listed alert read.
func AccountAlertsRead(inputJSON string) string {
	var in struct {
		IDs []string `json:"ids"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	n, err := accountService().MarkAlertsRead(in.IDs)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true, "marked": n})
}

// AccountReportBackupKeyExport reports that the app exported a backup key.
func AccountReportBackupKeyExport(inputJSON string) string {
	if err := accountService().ReportBackupKeyExport(); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}
