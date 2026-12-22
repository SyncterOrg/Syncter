//go:build !js

package engine

import (
	"cmp"
	"context"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
	"github.com/restic/restic/pkg/client_adapter"
)

func TestBackendMatrix(t *testing.T) {
	if os.Getenv("SYNCTER_MATRIX") != "1" {
		t.Skip("set SYNCTER_MATRIX=1")
	}
	oldConfig := fsconfig.GetConfigPath()
	configPath := filepath.Join(t.TempDir(), "rclone.conf")
	if err := fsconfig.SetConfigPath(configPath); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = fsconfig.SetConfigPath(oldConfig) }()

	host := cmp.Or(os.Getenv("SYNCTER_MATRIX_HOST"), "127.0.0.1")
	suffix := fmt.Sprintf("matrix-%d", time.Now().UnixNano())
	cases := []struct {
		name   string
		remote string
		path   string
		config map[string]string
	}{
		{
			name:   "s3",
			remote: "matrix_s3",
			path:   "syncter-test/" + suffix,
			config: map[string]string{
				"type": "s3", "provider": "Other", "endpoint": "http://" + host + ":9000",
				"access_key_id": "test", "secret_access_key": "test", "region": "us-east-1",
				"force_path_style": "true",
			},
		},
		{
			name:   "sftp",
			remote: "matrix_sftp",
			path:   "files/" + suffix,
			config: map[string]string{
				"type": "sftp", "host": host, "port": "2222",
				"user": "syncter", "pass": "syncter-test-password",
			},
		},
		{
			name:   "webdav",
			remote: "matrix_webdav",
			path:   "files/" + suffix,
			config: map[string]string{
				"type": "webdav", "url": "http://" + host + ":8080",
				"vendor": "other", "user": "syncter", "pass": "syncter-test-password",
			},
		},
	}

	for _, test := range cases {
		t.Run(test.name, func(t *testing.T) {
			for key, value := range test.config {
				if key == "pass" {
					var err error
					value, err = obscure.Obscure(value)
					if err != nil {
						t.Fatal(err)
					}
				}
				if err := fsconfig.SetValueAndSave(test.remote, key, value); err != nil {
					t.Fatalf("config %s: %v", key, err)
				}
			}
			be, err := backend.NewRcloneBackend(context.Background(), test.remote, test.path)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := client_adapter.InitRepository(context.Background(), be, "matrix-password"); err != nil {
				t.Fatalf("init repository: %v", err)
			}
		})
	}
}
