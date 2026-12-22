//go:build !js

package engine

// ============================================================================
// ACCOUNT EXPORTS — two-step sign-in and two-step settings
// ============================================================================

// AccountSignInRequestTap starts "Tap on another device" for the pending sign-in.
// The output is the number this device shows; the request stays in the engine.
func AccountSignInRequestTap(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignInRequestTap()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountSignInTapStatus reads the pending tap: waiting, approved, denied or
// expired. When it is approved, call AccountSignInMFA with method device.
func AccountSignInTapStatus(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignInTapStatus()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTwoStepStatus reads the account's second steps.
func AccountTwoStepStatus(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().TwoStepStatus()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTwoStepAppSetup starts the authenticator app. Its secret is shown once.
func AccountTwoStepAppSetup(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().TwoStepAppSetup()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTwoStepAppEnable turns the authenticator app on with a code from it.
func AccountTwoStepAppEnable(inputJSON string) string {
	return twoStepCode(inputJSON, func(code string) (any, error) {
		return accountService().TwoStepAppEnable(code)
	})
}

// AccountTwoStepAppDisable turns the authenticator app off.
func AccountTwoStepAppDisable(inputJSON string) string {
	return twoStepCode(inputJSON, func(code string) (any, error) {
		return accountService().TwoStepAppDisable(code)
	})
}

// AccountTwoStepEmailSend emails the code for turning the email step on or off.
func AccountTwoStepEmailSend(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().TwoStepEmailSend()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTwoStepEmailEnable turns the email step on with the emailed code.
func AccountTwoStepEmailEnable(inputJSON string) string {
	return twoStepCode(inputJSON, func(code string) (any, error) {
		return accountService().TwoStepEmailEnable(code)
	})
}

// AccountTwoStepEmailDisable turns the email step off.
func AccountTwoStepEmailDisable(inputJSON string) string {
	return twoStepCode(inputJSON, func(code string) (any, error) {
		return accountService().TwoStepEmailDisable(code)
	})
}

// AccountTwoStepDeviceEnable turns on "Tap on another device".
func AccountTwoStepDeviceEnable(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().TwoStepDeviceEnable()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTwoStepDeviceDisable turns "Tap on another device" off.
func AccountTwoStepDeviceDisable(inputJSON string) string {
	return twoStepCode(inputJSON, func(code string) (any, error) {
		return accountService().TwoStepDeviceDisable(code)
	})
}

// AccountTwoStepBackupCodes makes new backup codes. They are shown once.
func AccountTwoStepBackupCodes(inputJSON string) string {
	return twoStepCode(inputJSON, func(code string) (any, error) {
		return accountService().TwoStepBackupCodes(code)
	})
}

// twoStepCode reads {code} and runs one step with it.
func twoStepCode(inputJSON string, run func(code string) (any, error)) string {
	var in struct {
		Code string `json:"code"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := run(in.Code)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}
