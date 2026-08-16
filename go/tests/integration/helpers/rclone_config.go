package helpers

import (
	"testing"

	"github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
)

func ConfigureRemoteFromMap(t testing.TB, remoteName string, cfg map[string]string) {
	t.Helper()
	for key, value := range cfg {
		if err := config.SetValueAndSave(remoteName, key, value); err != nil {
			t.Fatalf("failed to set config key %q for remote %q: %v", key, remoteName, err)
		}
	}
}

func RemoveRemote(t testing.TB, remoteName string) {
	t.Helper()
	config.LoadedData().DeleteSection(remoteName)
	config.SaveConfig()
}

func obscureStr(s string) string {
	if s == "" {
		return s
	}
	result, err := obscure.Obscure(s)
	if err != nil {
		panic("failed to obscure: " + err.Error())
	}
	return result
}

// ObscureStr obscures a string using rclone's password obscuring.
func ObscureStr(s string) string {
	return obscureStr(s)
}

// EnsureS3CredentialsNonObscured ensures that MinIO S3 credentials are stored
// as plain text, since the S3 backend uses AWS SDK directly and doesn't use
// rclone's Reveal mechanism. Call this after ConfigureRemoteFromMap for S3 remotes.
func EnsureS3CredentialsNonObscured(t testing.TB, remoteName, accessKey, secretKey string) {
	t.Helper()
	config.FileSetValue(remoteName, "access_key_id", accessKey)
	config.FileSetValue(remoteName, "secret_access_key", secretKey)
	config.SaveConfig()
}

func S3Config(bucket, prefix string) map[string]string {
	return map[string]string{
		"type":              "s3",
		"provider":          "Minio",
		"endpoint":          "http://localhost:19000",
		"access_key_id":     "minioadmin",
		"secret_access_key": "minioadmin",
		"bucket":            bucket,
		"prefix":            prefix,
		"region":            "us-east-1",
	}
}

func S3ConfigR2(bucket, prefix string) map[string]string {
	return map[string]string{
		"type":              "s3",
		"provider":          "Cloudflare",
		"endpoint":          "http://localhost:19000",
		"access_key_id":     "minioadmin",
		"secret_access_key": "minioadmin",
		"bucket":            bucket,
		"prefix":            prefix,
	}
}

func SFTPPasswordConfig(path string) map[string]string {
	return map[string]string{
		"type":       "sftp",
		"host":       "localhost",
		"user":       "backup-user",
		"port":       "12222",
		"pass":       obscureStr("backup123"),
		"shell_type": "none",
		"path":       path,
	}
}

func SFTPKeyConfig(path string, keyFile string) map[string]string {
	return map[string]string{
		"type":       "sftp",
		"host":       "localhost",
		"user":       "backup-user",
		"port":       "12222",
		"key_file":   keyFile,
		"shell_type": "none",
		"path":       path,
	}
}

func SFTPKeyPassphraseConfig(path string, keyFile string) map[string]string {
	return map[string]string{
		"type":          "sftp",
		"host":          "localhost",
		"user":          "backup-user",
		"port":          "12222",
		"key_file":      keyFile,
		"key_file_pass": obscureStr("keypass123"),
		"shell_type":    "none",
		"path":          path,
	}
}

func WebDAVConfig(path string) map[string]string {
	return map[string]string{
		"type":   "webdav",
		"url":    "http://localhost:18082/",
		"vendor": "other",
		"user":   "webdav-user",
		"pass":   obscureStr("webdav123"),
		"path":   path,
	}
}

func WebDAVNextcloudConfig(path string) map[string]string {
	cfg := WebDAVConfig(path)
	cfg["vendor"] = "nextcloud"
	return cfg
}

func SMBConfig() map[string]string {
	return map[string]string{
		"type":   "smb",
		"host":   "localhost",
		"user":   "backup-user",
		"port":   "1445",
		"pass":   obscureStr("backup123"),
		"domain": "WORKGROUP",
	}
}
