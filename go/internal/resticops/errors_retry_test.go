package resticops

import "testing"

func TestRetryable(t *testing.T) {
	for _, tc := range []struct {
		code, msg string
		want      bool
	}{
		{"REPOSITORY_LOCKED", "repository is already locked", true},
		{"REPOSITORY_DOES_NOT_EXIST", "stat /Volumes/Backup/config: no such file", true},
		{"BACKUP_ERROR", "Post https://x: dial tcp: lookup x: no such host", true},
		{"BACKUP_ERROR", "read: connection reset by peer", true},
		{"BACKUP_ERROR", "backup failed: context canceled", true},
		{"BACKUP_ERROR", "dial tcp 10.0.0.2:22: connectex: No connection could be made because the target machine actively refused it.", true},
		{"BACKUP_ERROR", "read tcp 10.0.0.1:5->10.0.0.2:22: wsarecv: An existing connection was forcibly closed by the remote host.", true},
		{"INVALID_PATH", "source path not found: /Volumes/Photos", true},
		{"BACKUP_ERROR", "googleapi: Error 503: backend error", true},
		{"BACKUP_ERROR", "failed to upload: 503 Service Unavailable", true},
		{"BACKUP_ERROR", "HTTP error 429 (429 Too Many Requests)", true},
		{"BACKUP_ERROR", "load blob 5a03f5031c77e429aa: not found in repository", false},
		{"CANCELLED", "backup cancelled", false},
		{"WRONG_PASSWORD", "wrong password or no key found (timeout)", false},
		{"REMOTE_AUTH_EXPIRED", "invalid_grant", false},
		{"BACKUP_ERROR", "write: no space left on device", false},
		{"INVALID_PATH", "cannot access source path /x: permission denied", false},
		{"", "", false},
	} {
		if got := Retryable(tc.code, tc.msg); got != tc.want {
			t.Errorf("Retryable(%q, %q) = %v, want %v", tc.code, tc.msg, got, tc.want)
		}
	}
}
