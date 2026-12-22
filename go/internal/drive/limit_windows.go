//go:build windows

package drive

import (
	"errors"
	"os/exec"

	"golang.org/x/sys/windows/registry"
)

const (
	webClientParams = `SYSTEM\CurrentControlSet\Services\WebClient\Parameters`
	limitValueName  = "FileSizeLimitInBytes"
)

// fixScript runs elevated. It sets the limit and restarts WebClient so the new
// value applies.
const fixScript = `$ErrorActionPreference = 'Stop'
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\WebClient\Parameters' -Name 'FileSizeLimitInBytes' -Type DWord -Value ([uint32]4294967295)
Restart-Service -Name WebClient -Force
`

// WindowsFileSizeLimit reads the WebClient limit. An unset value is the default.
func WindowsFileSizeLimit() (int64, error) {
	k, err := registry.OpenKey(registry.LOCAL_MACHINE, webClientParams, registry.QUERY_VALUE)
	if errors.Is(err, registry.ErrNotExist) {
		return DefaultLimitBytes, nil
	}
	if err != nil {
		return 0, &Error{Code: "LIST_ERROR", Message: "the WebClient settings could not be read"}
	}
	defer k.Close()
	v, _, err := k.GetIntegerValue(limitValueName)
	if errors.Is(err, registry.ErrNotExist) {
		return DefaultLimitBytes, nil
	}
	if err != nil {
		return 0, &Error{Code: "LIST_ERROR", Message: "the WebClient limit could not be read"}
	}
	return int64(v), nil
}

// FixWindowsFileSizeLimit raises the limit after an administrator prompt. It
// returns LimitDone, LimitCancelled or LimitFailed.
func FixWindowsFileSizeLimit() (string, error) {
	outer := `$ErrorActionPreference = 'Stop'
try {
  $p = Start-Process -FilePath powershell.exe -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', '` + encodePowerShell(fixScript) + `')
  exit $p.ExitCode
} catch {
  exit 1223
}
`
	cmd := exec.Command("powershell.exe", "-NoProfile", "-NonInteractive", "-EncodedCommand", encodePowerShell(outer))
	err := cmd.Run()
	if err == nil {
		return LimitDone, nil
	}
	var ee *exec.ExitError
	if errors.As(err, &ee) {
		return limitResult(ee.ExitCode()), nil
	}
	return LimitFailed, nil
}
