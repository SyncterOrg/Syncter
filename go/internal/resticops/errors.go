// Package resticops implements the restic repository operations shared by
// Syncter's native FFI library, its Wasm module and the sync server's
// embedded local repositories. Each binary only decodes requests and encodes
// responses; locking, validation and the restic calls live here, so the
// three builds cannot drift apart again.
package resticops

import (
	"errors"
	"fmt"
	"regexp"
	"strings"

	"github.com/restic/restic/pkg/client_adapter"
)

// ErrRepositoryNotInitialized means the location has no repository keys.
var ErrRepositoryNotInitialized = errors.New("repository not initialized")

// Error attaches a response code (for example "INVALID_ID") to an error.
type Error struct {
	Code string
	Err  error
}

func (e *Error) Error() string { return e.Err.Error() }
func (e *Error) Unwrap() error { return e.Err }

func codef(code, format string, args ...any) error {
	return &Error{Code: code, Err: fmt.Errorf(format, args...)}
}

// Code returns the response code attached to err, or fallback.
func Code(err error, fallback string) string {
	var opErr *Error
	if errors.As(err, &opErr) && opErr.Code != "" {
		return opErr.Code
	}
	return fallback
}

// IsRemoteAuthExpired reports errors caused by an expired or revoked OAuth
// token, which the user fixes by reconnecting the remote.
func IsRemoteAuthExpired(err error) bool {
	if err == nil {
		return false
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "invalid_grant") ||
		strings.Contains(msg, "token expired") ||
		strings.Contains(msg, "couldn't fetch token") ||
		strings.Contains(msg, "could not fetch token") ||
		strings.Contains(msg, "config reconnect")
}

// IsRepositoryExists reports whether init failed because the location already
// holds a repository. restic has no sentinel for it: Init answers with these
// plain messages (restic-fork internal/repository), so the text is matched.
func IsRepositoryExists(err error) bool {
	text := err.Error()
	return strings.Contains(text, "master key and config already initialized") ||
		strings.Contains(text, "repository already contains keys") ||
		strings.Contains(text, "repository already contains snapshots")
}

// ErrorMetadata maps err to the response code and restic exit code. The
// preferred code wins unless err is a well-known restic condition that the
// client handles specially (wrong password, expired remote auth).
func ErrorMetadata(err error, preferredCode string) (string, int) {
	pick := func(fallback string) string {
		if preferredCode == "" {
			return fallback
		}
		return preferredCode
	}
	switch {
	case err == nil:
		return preferredCode, client_adapter.ResticExitSuccess
	case IsRemoteAuthExpired(err):
		return "REMOTE_AUTH_EXPIRED", client_adapter.ResticExitFailure
	case errors.Is(err, ErrRepositoryNotInitialized):
		return pick("NOT_INITIALIZED"), client_adapter.ResticExitRepositoryDoesNotExist
	case client_adapter.IsNoRepository(err):
		return pick("REPOSITORY_DOES_NOT_EXIST"), client_adapter.ResticExitRepositoryDoesNotExist
	case client_adapter.IsAlreadyLocked(err):
		return pick("REPOSITORY_LOCKED"), client_adapter.ResticExitRepositoryLocked
	case client_adapter.IsNoKeyFound(err):
		if preferredCode == "" || preferredCode == "AUTH_ERROR" || preferredCode == "REPO_ERROR" {
			preferredCode = "WRONG_PASSWORD"
		}
		return preferredCode, client_adapter.ResticExitWrongPassword
	case client_adapter.IsCanceled(err):
		return pick("INTERRUPTED"), client_adapter.ResticExitInterrupted
	default:
		return pick("COMMAND_FAILED"), client_adapter.ResticExitFailure
	}
}

// retryableFragments are lower-case message fragments of failures that
// usually clear up without the user: network drops and sleep/wake, busy or
// rate-limiting servers, a removable drive that is not plugged in.
var retryableFragments = []string{
	"connection refused", "connection reset", "connection closed",
	"no such host", "network is unreachable", "network is down",
	"host is down", "no route to host", "temporary failure",
	"server misbehaving", "i/o timeout", "timed out", "timeout",
	"deadline exceeded", "tls handshake", "broken pipe", "unexpected eof",
	"too many requests", "rate limit", "service unavailable", "bad gateway",
	"gateway timeout", "internal server error",
	"device not configured", "input/output error", "source path not found",
	"context canceled",                                    // the repository lock could not be refreshed (sleep)
	"connectex:", "wsarecv:", "wsasend:", "getaddrinfow:", // the same drops on Windows
}

// retryableStatus finds the HTTP answers of a busy server. Only as whole words: the
// ID of a file or piece in a message can hold the same digits.
var retryableStatus = regexp.MustCompile(`\b(429|502|503|504)\b`)

// Retryable reports whether a failed operation is worth retrying on its own
// with backoff. Permanent problems (wrong password, expired sign-in, bad
// input, a user cancel) are not: retrying them only repeats the error.
func Retryable(code, message string) bool {
	switch code {
	case "REPOSITORY_LOCKED", "REPO_LOCK_ERROR", "INTERRUPTED",
		"CONNECTION_CHANGED", "BACKUP_BUSY", "REPOSITORY_DOES_NOT_EXIST":
		// REPOSITORY_DOES_NOT_EXIST also means an unplugged backup drive;
		// the retry budget bounds the cost when it really is gone.
		return true
	case "CANCELLED", "WRONG_PASSWORD", "AUTH_ERROR", "REMOTE_AUTH_EXPIRED",
		"NOT_INITIALIZED", "INVALID_INPUT", "INVALID_FILTERS",
		"INVALID_POLICY", "REPOSITORY_CHANGED", "PRUNE_NO_VERSIONS",
		"SOURCE_UNREADABLE", "SOURCE_EMPTY", "DEST_PERMISSION_DENIED",
		"RESTORE_PERMISSION_DENIED", "EXPORT_PERMISSION_DENIED", "DISK_FULL":
		return false
	}
	msg := strings.ToLower(message)
	for _, fragment := range retryableFragments {
		if strings.Contains(msg, fragment) {
			return true
		}
	}
	return retryableStatus.MatchString(msg)
}
