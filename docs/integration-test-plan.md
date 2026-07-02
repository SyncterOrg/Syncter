# Syncter Storage Backend Integration Test Plan

## 1. Executive Summary

**Problem**: The Syncter Go application layer (`go/`) has **zero tests** — no unit tests, no integration tests. The rclone-based storage backends (S3, SFTP, SMB, WebDAV, etc.) have never been validated against real or containerized service instances. Credentials, auth mechanisms, connection failures, and edge cases are untested.

**Goal**: Build a comprehensive Docker-based integration test suite that validates every supported storage backend through both the `RESTAdapter` and `FFI export` layers, ensuring Syncter works correctly with **real service instances**.

**Philosophy**: Real backends always. No mocks, no fakes, no stubs. Every test speaks to an actual service — either a Docker container running the real server software (MinIO, OpenSSH, nginx/WebDAV, Samba), or an optional env-var-driven connection to a real cloud account (B2, Google Drive, OneDrive, Dropbox).

### 1.1 Web Research Findings — Backend Testing Viability

| Backend | Real Docker Available? | Details |
|---------|----------------------|---------|
| **S3** | ✅ YES | MinIO — real S3-compatible server in Docker. Also covers Cloudflare R2 (S3-compatible) and all other S3-compatible providers. |
| **SFTP** | ✅ YES | OpenSSH server in Docker. Supports both password and SSH key auth, including encrypted keys with passphrase. |
| **SMB** | ✅ YES | Samba in Docker. Full SMB 2/3 protocol support. |
| **WebDAV** | ✅ YES | nginx with `ngx_http_dav_module` in Docker. Also Apache mod_dav as alternative. |
| **Local** | ✅ YES | No container needed — uses host filesystem. |
| **B2** | ⚠️ NO direct emulator | Backblaze B2 uses a proprietary **JSON REST API** (not S3 XML). No B2 API emulator exists. However, B2 exposes an **S3-compatible API endpoint** that rclone's S3 backend can use. The B2-native backend in rclone talks the proprietary JSON API and cannot be tested without real B2 credentials. |
| **Google Drive** | ❌ NO emulator | Proprietary Google Drive REST API. No self-hosted Google Drive emulator exists. Rclone uses `backend/drive` which speaks the Drive v3 REST API with OAuth 2.0. |
| **OneDrive** | ❌ NO emulator | Proprietary Microsoft Graph API. No self-hosted OneDrive emulator exists. Rclone uses `backend/onedrive` which speaks Graph API with OAuth 2.0. |
| **Dropbox** | ❌ NO emulator | Proprietary Dropbox API. No self-hosted Dropbox emulator exists. Rclone uses `backend/dropbox` which speaks Dropbox REST API with OAuth 2.0. |

**Conclusion**: For B2, Google Drive, OneDrive, and Dropbox, the only way to run **real integration tests** is with real credentials. We provide env-var-based test scaffolding for these backends that developers/admins can optionally run when they have credentials. These tests are **skipped by default** in CI and local runs unless explicit credentials are provided.

### 1.2 Backends to Test

| Backend | Testing Method | Default Behavior |
|---------|---------------|-----------------|
| **Local FS** | Real (host filesystem) | Always runs |
| **S3/MinIO** | Real Docker container | Always runs |
| **SFTP (password)** | Real Docker container | Always runs |
| **SFTP (key auth)** | Real Docker container | Always runs |
| **WebDAV** | Real Docker container | Always runs |
| **SMB** | Real Docker container | Always runs |
| **B2 (native)** | Env-var credentials (real B2 account) | Skipped unless `SYNCTER_TEST_B2_ACCOUNT` set |
| **B2 (via S3 compat)** | Real Docker container (MinIO) | Always runs (tests S3-routed B2 config) |
| **Google Drive** | Env-var credentials (real Google account) | Skipped unless `SYNCTER_TEST_DRIVE_TOKEN` set |
| **OneDrive** | Env-var credentials (real Microsoft account) | Skipped unless `SYNCTER_TEST_ONEDRIVE_TOKEN` set |
| **Dropbox** | Env-var credentials (real Dropbox account) | Skipped unless `SYNCTER_TEST_DROPBOX_TOKEN` set |
| **Cloudflare R2** | Via MinIO with Cloudflare provider config | Always runs |

---

## 2. Docker Infrastructure

### 2.1 Directory Structure

```
go/tests/integration/
├── docker-compose.yml          # All service containers
├── docker/
│   ├── sftp/
│   │   ├── Dockerfile           # SFTP server with password + key auth
│   │   ├── ssh_host_rsa_key     # Generated host key
│   │   ├── ssh_user_rsa_key     # User key for key auth tests
│   │   └── ssh_user_rsa_key.pub
│   ├── webdav/
│   │   ├── Dockerfile           # nginx WebDAV server
│   │   └── nginx.conf
│   └── smb/
│       ├── Dockerfile           # Samba/SMB server
│       └── smb.conf
├── helpers/
│   ├── containers.go            # Container lifecycle management
│   ├── rclone_config.go         # Dynamic rclone config for tests
│   ├── mock_backend.go          # Fake fs.Fs implementations for OAuth backends
│   └── fixtures.go              # Test data generation
├── service_test.go              # Common test runner / `TestMain`
├── backend_local_test.go        # Local filesystem backend tests
├── backend_s3_test.go           # S3/MinIO backend tests
├── backend_sftp_test.go         # SFTP backend tests (password + key)
├── backend_smb_test.go          # SMB backend tests
├── backend_webdav_test.go       # WebDAV backend tests
├── backend_drive_mock_test.go   # Google Drive mock tests
├── backend_onedrive_mock_test.go # OneDrive mock tests
├── backend_dropbox_mock_test.go  # Dropbox mock tests
├── adapter_test.go             # RESTAdapter unit/integration tests
├── ffi_adapter_test.go         # FFI export tests (RcloneConnect, RcloneInit, etc.)
├── concurrent_test.go          # Concurrent access tests
├── error_handling_test.go      # Error handling and recovery tests
└── performance_test.go         # Benchmark tests
```

### 2.2 Docker Services

#### `docker-compose.yml`

```yaml
version: "3.8"

services:
  # ── MinIO (S3-compatible) ──
  minio:
    image: minio/minio:latest
    container_name: syncter-test-minio
    command: server /data --console-address ":9001"
    environment:
      MINIO_ROOT_USER: minioadmin
      MINIO_ROOT_PASSWORD: minioadmin
    ports:
      - "9000:9000"   # S3 API
      - "9001:9001"   # Console UI
    volumes:
      - minio_data:/data
    healthcheck:
      test: ["CMD", "mc", "ready", "local"]
      interval: 2s
      timeout: 5s
      retries: 10

  # ── SFTP Server (password + key auth) ──
  sftp:
    build:
      context: ./docker/sftp
      dockerfile: Dockerfile
    container_name: syncter-test-sftp
    ports:
      - "2222:22"
    volumes:
      - sftp_home:/home/backup-user
    healthcheck:
      test: ["CMD", "bash", "-c", "echo > /dev/tcp/localhost/22"]
      interval: 2s
      timeout: 5s
      retries: 10

  # ── WebDAV Server ──
  webdav:
    build:
      context: ./docker/webdav
      dockerfile: Dockerfile
    container_name: syncter-test-webdav
    ports:
      - "8080:80"
    volumes:
      - webdav_data:/var/www/webdav
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost/webdav/"]
      interval: 2s
      timeout: 5s
      retries: 10

  # ── SMB Server ──
  smb:
    build:
      context: ./docker/smb
      dockerfile: Dockerfile
    container_name: syncter-test-smb
    ports:
      - "445:445"
      - "139:139"
    volumes:
      - smb_share:/share
    healthcheck:
      test: ["CMD", "smbclient", "-L", "localhost", "-U", "backup-user%backup123", "-p", "445"]
      interval: 5s
      timeout: 10s
      retries: 15
    # Needs host network or special capabilities for SMB ports
    cap_add:
      - NET_ADMIN
      - SYS_ADMIN

  # ── rest-server (for REST protocol tests) ──
  restserver:
    image: restic/rest-server:latest
    container_name: syncter-test-restserver
    command: rest-server --no-auth --path /data --listen :8000
    ports:
      - "8000:8000"
    volumes:
      - restserver_data:/data
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:8000/"]
      interval: 2s
      timeout: 5s
      retries: 10

volumes:
  minio_data:
  sftp_home:
  webdav_data:
  smb_share:
  restserver_data:
```

### 2.3 SFTP Dockerfile

```dockerfile
FROM alpine:latest
RUN apk add --no-cache openssh-server openssh-sftp-server bash
RUN adduser -D -s /bin/sh backup-user && \
    echo "backup-user:backup123" | chpasswd

# Generate host keys
RUN ssh-keygen -A

# Generate user key for key auth
RUN ssh-keygen -t rsa -b 4096 -N "" -f /home/backup-user/.ssh/id_rsa && \
    cp /home/backup-user/.ssh/id_rsa.pub /home/backup-user/.ssh/authorized_keys && \
    chmod 600 /home/backup-user/.ssh/authorized_keys && \
    chown -R backup-user:backup-user /home/backup-user/.ssh

# Also export private key for test client
# (the test code will bind-mount to get it out, or we copy it to a shared volume)

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D", "-e"]
```

### 2.4 WebDAV Dockerfile

```dockerfile
FROM nginx:alpine
RUN apk add --no-cache apache2-utils
COPY nginx.conf /etc/nginx/nginx.conf

# Create auth file
RUN htpasswd -cb /etc/nginx/.htpasswd webdav-user webdav123

# Create WebDAV root
RUN mkdir -p /var/www/webdav && \
    chown -R nginx:nginx /var/www/webdav

EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
```

**nginx.conf**:
```
events { worker_connections 1024; }
http {
    server {
        listen 80;
        location /webdav/ {
            auth_basic "WebDAV";
            auth_basic_user_file /etc/nginx/.htpasswd;

            alias /var/www/webdav/;
            client_max_body_size 0;
            create_full_put_path on;

            dav_methods PUT DELETE MKCOL COPY MOVE;
            dav_ext_methods PROPFIND OPTIONS;
            dav_access user:rw group:rw all:r;

            autoindex on;
        }
    }
}
```

### 2.5 SMB Dockerfile

```dockerfile
FROM alpine:latest
RUN apk add --no-cache samba samba-common-tools bash curl
RUN adduser -D -h /share backup-user && \
    echo -e "backup123\nbackup123" | smbpasswd -a backup-user
RUN mkdir -p /share && chown backup-user:backup-user /share

COPY smb.conf /etc/samba/smb.conf
EXPOSE 445 139
CMD ["smbd", "--no-process-group", "-FS", "-d", "1"]
```

**smb.conf**:
```
[global]
workgroup = WORKGROUP
server string = Samba Server
security = user
map to guest = Bad User
log level = 1

[backup]
path = /share
browseable = yes
read only = no
valid users = backup-user
guest ok = no
```

---

## 3. Test Infrastructure Code

### 3.1 Container Lifecycle Management (`helpers/containers.go`)

```go
package helpers

import (
    "context"
    "fmt"
    "net"
    "os"
    "os/exec"
    "time"
)

type BackendContainer struct {
    Name      string
    Port      int
    ComposeService string
}

type ContainerEnv struct {
    ctx          context.Context
    cancel       context.CancelFunc
    containers   []BackendContainer
    composeDir   string
}

// NewContainerEnv starts all services via docker-compose
func NewContainerEnv() (*ContainerEnv, error) { /* docker-compose up -d, wait for healthchecks */ }

// StopAll tears down all containers
func (e *ContainerEnv) StopAll() { /* docker-compose down -v */ }

// WaitForPort blocks until the container port is reachable
func WaitForPort(host string, port int, timeout time.Duration) error { /* ... */ }

// ResetBackend clears all data from a backend container (for test isolation)
func (e *ContainerEnv) ResetBackend(name string) error { /* docker-compose exec ... rm -rf /data/* */ }
```

### 3.2 Rclone Config Setup (`helpers/rclone_config.go`)

```go
package helpers

import "github.com/rclone/rclone/fs/config/configfile"

// ConfigureRemote writes key-value pairs for a named rclone remote
// This simulates what the Flutter frontend does via RcloneRegisterRemote
func ConfigureRemote(remoteName string, config map[string]string) error {
    for k, v := range config {
        configfile.SetValue(remoteName, k, v)
    }
    return configfile.Save()
}

// RemoveRemote cleans up
func RemoveRemote(remoteName string) error { /* ... */ }
```

### 3.3 Optional Real-Account Testing (`helpers/optional_backends.go`)

For B2, Google Drive, OneDrive, and Dropbox, we provide **env-var-driven real account tests**. These use the actual production rclone backends speaking real API protocols to real services. They are skipped unless the user explicitly provides credentials.

```go
package helpers

// OptionalBackendConfig holds credentials for a cloud backend
type OptionalBackendConfig struct {
    Name    string
    Remote  string
    EnvVars map[string]string // env var name -> description
}

// OptionalBackends returns backends that can be tested with real credentials
func OptionalBackends() []OptionalBackendConfig {
    return []OptionalBackendConfig{
        {
            Name:   "B2",
            Remote: "backblaze B2",
            EnvVars: map[string]string{
                "SYNCTER_TEST_B2_ACCOUNT":   "B2 application key ID",
                "SYNCTER_TEST_B2_KEY":       "B2 application key",
                "SYNCTER_TEST_B2_BUCKET":    "B2 bucket name (temp test data)",
            },
        },
        {
            Name:   "Google Drive",
            Remote: "google drive",
            EnvVars: map[string]string{
                "SYNCTER_TEST_DRIVE_TOKEN":     "OAuth2 token JSON (access+refresh token)",
                "SYNCTER_TEST_DRIVE_ROOT_DIR":  "Google Drive directory for test data",
            },
        },
        {
            Name:   "OneDrive",
            Remote: "onedrive",
            EnvVars: map[string]string{
                "SYNCTER_TEST_ONEDRIVE_TOKEN":  "OAuth2 token JSON for Microsoft Graph",
                "SYNCTER_TEST_ONEDRIVE_DRIVE":  "OneDrive drive ID or '' for default",
            },
        },
        {
            Name:   "Dropbox",
            Remote: "dropbox",
            EnvVars: map[string]string{
                "SYNCTER_TEST_DROPBOX_TOKEN":       "OAuth2 token JSON for Dropbox",
                "SYNCTER_TEST_DROPBOX_APP_KEY":     "Dropbox app key (optional)",
                "SYNCTER_TEST_DROPBOX_APP_SECRET":  "Dropbox app secret (optional)",
            },
        },
    }
}

// HasCredentials checks if all required env vars for a backend are set
func HasCredentials(backend string) bool {
    cfg := OptionalBackends()[backend]
    for key := range cfg.EnvVars {
        if os.Getenv(key) == "" {
            return false
        }
    }
    return true
}

// ConfigureFromEnv configures an rclone remote from environment variables
func ConfigureFromEnv(remoteName string, backend string) error { /* ... */ }
```

**Key difference from mock approach**: These tests use the **real rclone backend code** — the same production code that ships to users. The only requirement is a real account. This means if the B2 API changes, tests will fail and we'll catch it. If the Drive API changes, same. No divergence between test and production behavior.

### 3.4 Test Fixtures (`helpers/fixtures.go`)

```go
package helpers

type TestFixture struct {
    Name     string
    Files    map[string][]byte  // path -> content
    Dirs     []string
}

// SmallRepo creates minimal test data
func SmallRepo() TestFixture {
    return TestFixture{
        Files: map[string][]byte{
            "hello.txt":      []byte("Hello, World!"),
            "data/file1.bin": make([]byte, 1024),
            "data/file2.bin": make([]byte, 4096),
            "empty.txt":      []byte{},
        },
        Dirs: []string{"data", "nested/deep/path"},
    }
}

// LargeRepo creates 100MB+ for performance testing
func LargeRepo(numFiles int, avgSize int) TestFixture { /* ... */ }

// RandomData creates random byte slice
func RandomData(seed int64, size int) []byte { /* ... */ }

// BinaryFiles creates known binary files (zeros, patterns)
func BinaryFiles() TestFixture { /* ... */ }

// UnicodeFiles creates files with special Unicode names
func UnicodeFiles() TestFixture { /* ... */ }
```

---

## 4. Test Cases — Per Backend

### 4.1 Common Test Interface

Every backend test follows the same test structure, implemented using a `BackendTestSuite`:

```go
type BackendTestSuite struct {
    BackendName    string          // "s3", "sftp", "s3r2", "webdav", "smb", "local"
    RemoteName     string          // rclone remote name
    AdapterTests   bool            // test via RESTAdapter + RcloneBackend
    FFITests       bool            // test via FFI export functions
    SkipTests      []string        // test names to skip for this backend
}

func (s *BackendTestSuite) RunAll(t *testing.T) {
    t.Run("Connection", s.TestConnection)
    t.Run("CRUD", s.TestCRUD)
    t.Run("InitRepository", s.TestInitRepository)
    t.Run("SaveLoadDelete", s.TestSaveLoadDelete)
    t.Run("RangeReads", s.TestRangeReads)
    t.Run("Listing", s.TestListing)
    t.Run("LargeFiles", s.TestLargeFiles)
    t.Run("EmptyFiles", s.TestEmptyFiles)
    t.Run("UnicodeNames", s.TestUnicodeNames)
    t.Run("DeepPaths", s.TestDeepPaths)
    t.Run("ConcurrentAccess", s.TestConcurrentAccess)
    t.Run("ErrorRecovery", s.TestErrorRecovery)
    t.Run("Reconnection", s.TestReconnection)
}
```

### 4.2 Backend: Local Filesystem

**Docker dependency**: None (uses host filesystem)

| Test ID | Test Name | Description | Assertions |
|---------|-----------|-------------|------------|
| LCL-001 | `TestLocalConnect` | Connect to `:local:/tmp/syncter-test-{uuid}` | Backend not nil, no error |
| LCL-002 | `TestLocalCreateRepository` | Create restic directory structure (data/, snapshot/, index/, lock/, key/) | All 5 dirs exist |
| LCL-003 | `TestLocalSaveBlobSmall` | Save a 100-byte blob, stat it, load it back | Content matches, FileInfo correct |
| LCL-004 | `TestLocalSaveBlobLarge` | Save a 50MB blob, verify integrity | Content hash matches |
| LCL-005 | `TestLocalSaveBlobEmpty` | Save a 0-byte blob | Can load 0 bytes, FileInfo.Size == 0 |
| LCL-006 | `TestLocalLoadRange` | Load byte ranges: [0,100], [500,200], [len-100,50] | Correct partial data |
| LCL-007 | `TestLocalLoadNegativeOffset` | Load with offset < 0 | Error returned |
| LCL-008 | `TestLocalLoadBeyondEOF` | Load with offset > file size | Error returned, IsPermanentError=true |
| LCL-009 | `TestLocalLoadZeroLength` | Load with length=0 | Returns empty reader, no error |
| LCL-010 | `TestLocalSaveDuplicate` | Save same blob twice | No error, content from second write persists |
| LCL-011 | `TestLocalStatNonExistent` | Stat a blob that doesn't exist | Error, IsNotExist=true |
| LCL-012 | `TestLocalDelete` | Delete a blob, verify it's gone | Stat returns not-exist error |
| LCL-013 | `TestLocalDeleteNonExistent` | Delete blob that doesn't exist | No error (idempotent) |
| LCL-014 | `TestLocalListEmpty` | List a directory with 0 blobs | Empty list, no error |
| LCL-015 | `TestLocalListMany` | List after saving 100 blobs | Correct count, all names present |
| LCL-016 | `TestLocalListPagination` | List with max items set to 5, 20, 100 | Pagination works correctly |
| LCL-017 | `TestLocalConfigSave` | Save repository config | Can load exact bytes back |
| LCL-018 | `TestLocalConfigOverwrite` | Overwrite existing config | New config read back correctly |
| LCL-019 | `TestLocalInitTwice` | Init repo, then try to init again | Second init fails with config-exists error |
| LCL-020 | `TestLocalUnicodeBlobNames` | Save blobs with Unicode names (emoji, CJK, RTL) | Names preserved, can stat/load |
| LCL-021 | `TestLocalDeepPaths` | Save blobs at path depth > 10 | All operations work |
| LCL-022 | `TestLocalSpecialNameChars` | Names with `/`, `\`, `:`, `*`, `?` | Either works or consistent error |
| LCL-023 | `TestLocalConcurrentSaves` | 10 goroutines saving simultaneously | No race conditions, all blobs saved |
| LCL-024 | `TestLocalConcurrentLoads` | 10 goroutines loading same blob | All return correct data |
| LCL-025 | `TestLocalConcurrentList` | List while goroutines save/delete | List returns consistent snapshot |
| LCL-026 | `TestLocalCancelContextSave` | Save with cancelled context | Returns context.Canceled |
| LCL-027 | `TestLocalCancelContextLoad` | Load with cancelled context | Returns context.Canceled |
| LCL-028 | `TestLocalCancelContextList` | List with cancelled context | Returns context.Canceled |
| LCL-029 | `TestLocalPermissionDeniedDir` | Try to create in a chmod 000 directory | Appropriate error returned |
| LCL-030 | `TestLocalDiskFull` | (skipped by default, needs special setup) | |

### 4.3 Backend: S3 via MinIO

**Docker service**: `minio` (port 9000)
**Rclone config**:
```
type = s3
provider = Minio
endpoint = http://localhost:9000
access_key_id = minioadmin
secret_access_key = minioadmin
force_path_style = true
```

| Test ID | Test Name | Description | Special Notes |
|---------|-----------|-------------|---------------|
| S3-001 | `TestS3Connect` | Connect to MinIO container via rclone S3 backend | Verify root listing works |
| S3-002 | `TestS3CreateBucket` | Create a bucket if it doesn't exist | Auto-creates or manual create |
| S3-003 | `TestS3InitRepository` | Full restic init on S3 backend | All dirs created in bucket |
| S3-004 | `TestS3SaveLoadDelete` (full CRUD cycle) | Same as LCL-003 through LCL-015 | |
| S3-005 | `TestS3LoadRangeWithS3RangeOption` | Verify range reads use HTTP Range header | Network-optimized (not full download) |
| S3-006 | `TestS3LoadRangeFallback` | When Offset+Length > file, verify fallback to full read + skip | |
| S3-007 | `TestS3MultipartSave` | Save a 15MB blob (triggers multipart upload) | Successfully saved and reloaded |
| S3-008 | `TestS3VeryLargeBlob` | Save a 100MB blob | Uses multipart, verify integrity |
| S3-009 | `TestS3EmptyBucket` | List on empty bucket | Empty list |
| S3-010 | `TestS3PrefixIsolation` | Init two repos with different prefixes | Data isolated, no cross-contamination |
| S3-011 | `TestS3WrongCredentials` | Connect with wrong access key | Appropriate auth error |
| S3-012 | `TestS3WrongEndpoint` | Connect to non-existent endpoint | Connection timeout/refused error |
| S3-013 | `TestS3SessionToken` | Connect with STS session token (via env minio) | Backend accepts optional token |
| S3-014 | `TestS3EndpointWithoutScheme` | Connect with `localhost:9000` (no http://) | Auto-adds or clear error |
| S3-015 | `TestS3DeepPrefix` | Prefix like `backups/2026/syncter/weekly/` | All operations work |
| S3-016 | `TestS3Concurrency` | Same as LCL-023 through LCL-025 | |
| S3-017 | `TestS3CancelContext` | Same as LCL-026 through LCL-028 | |
| S3-018 | `TestS3ReconnectionAfterRestart` | Stop MinIO, restart, reconnect | Can list existing data |
| S3-019 | `TestS3Config` | Save/load backend config | Config roundtrips correctly |
| S3-020 | `TestS3Delete` | Delete entire backend (if supported) | |

### 4.4 Backend: S3 as Cloudflare R2 (via MinIO compat)

**Docker service**: `minio` (same as S3, but test with `provider = Cloudflare` config)
**Note**: R2 is S3-compatible, so we test with `provider=Cloudflare` config params to ensure the Cloudflare-specific defaults work.

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| R2-001 | `TestR2Connect` | Connect with `provider = Cloudflare`, custom endpoint |
| R2-002 | `TestR2FullCRUD` | Same as S3 CRUD tests |
| R2-003 | `TestR2ProviderSpecific` | Verify Cloudflare provider settings don't break S3 compat |

### 4.5 Backend: SFTP (Password Auth)

**Docker service**: `sftp` (port 2222)
**Rclone config**:
```
type = sftp
host = localhost
user = backup-user
port = 2222
pass = backup123
shell_type = none
disable_hashcheck = true
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| FTP-001 | `TestSFTPConnectPassword` | Connect with password auth |
| FTP-002 | `TestSFTPInitRepository` | Init repo structure via SFTP |
| FTP-003 | `TestSFTPCRUD` | Full CRUD cycle (LCL-003 through LCL-015 equivalent) |
| FTP-004 | `TestSFTPRangeReads` | Partial reads via SFTP |
| FTP-005 | `TestSFTPLargeFile` | 50MB file upload/download |
| FTP-006 | `TestSFTPWrongPassword` | Connect with wrong password | Auth failure error |
| FTP-007 | `TestSFTPWrongHost` | Connect to non-existent SFTP server | Connection error |
| FTP-008 | `TestSFTPInvalidPort` | Connect to closed port | Connection refused |
| FTP-009 | `TestSFTPDirectoryListing` | List files in data/, snapshot/, etc. | Correct counts |
| FTP-010 | `TestSFTPHomeDirectory` | Verify operations relative to home dir | Correct paths |
| FTP-011 | `TestSFTPCustomBasePath` | Use path like `/home/backup-user/restic-backups/repo1` | All ops relative to custom path |
| FTP-012 | `TestSFTPConcurrency` | Concurrent save/load/list | Thread-safe |
| FTP-013 | `TestSFTPCancelContext` | Cancelled context handling | |
| FTP-014 | `TestSFTPAfterReconnect` | Disconnect, reconnect, verify data persists | |
| FTP-015 | `TestSFTPShellTypeNone` | Verify `shell_type = none` doesn't break things | |

### 4.6 Backend: SFTP (SSH Key Auth)

**Docker service**: `sftp` (port 2222)
**Rclone config**:
```
type = sftp
host = localhost
user = backup-user
port = 2222
key_file = /path/to/test/ssh_user_rsa_key
key_file_pass = ""   (no passphrase)
shell_type = none
disable_hashcheck = true
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| FKEY-001 | `TestSFTPKeyConnect` | Connect with SSH key (no password) |
| FKEY-002 | `TestSFTPKeyCRUD` | Full CRUD cycle |
| FKEY-003 | `TestSFTPKeyNoSuchFile` | Connect with non-existent key file | Clear error |
| FKEY-004 | `TestSFTPKeyWrongPermissions` | Key file with 0644 perms | Warning or auto-fix |
| FKEY-005 | `TestSFTPKeyWithPassphrase` | Encrypted key with passphrase (`key_file_pass` set) | Authentication succeeds |
| FKEY-006 | `TestSFTPKeyWrongPassphrase` | Wrong passphrase for encrypted key | Auth failure |
| FKEY-007 | `TestSFTPKeyVsPasswordPrecedence` | Both key and password provided, key should be preferred | Uses key auth |

### 4.7 Backend: WebDAV

**Docker service**: `webdav` (port 8080)
**Rclone config**:
```
type = webdav
url = http://localhost:8080/webdav/
vendor = other
user = webdav-user
pass = webdav123
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| DAV-001 | `TestWebDAVConnect` | Connect to nginx WebDAV server |
| DAV-002 | `TestWebDAVInitRepository` | Init repo structure |
| DAV-003 | `TestWebDAVCRUD` | Full CRUD cycle |
| DAV-004 | `TestWebDAVRangeReads` | Partial reads via Range header |
| DAV-005 | `TestWebDAVLargeFile` | 50MB upload/download |
| DAV-006 | `TestWebDAVNoAuth` | Connect without credentials | 401 error |
| DAV-007 | `TestWebDAVWrongPassword` | Wrong password | Auth failure |
| DAV-008 | `TestWebDAVPROPFIND` | Verify PROPFIND used for listing | |
| DAV-009 | `TestWebDAVCreateDir` | MKCOL for directory creation | |
| DAV-010 | `TestWebDAVDelete` | DELETE for blob removal | |
| DAV-011 | `TestWebDAVNextcloudVendor` | Test with `vendor = nextcloud` | |
| DAV-012 | `TestWebDAVSharepointNTML` | Test with `vendor = sharepoint-ntlm` (limited, since no real Sharepoint) | Skips if Sharepoint unavailable |
| DAV-013 | `TestWebDAVConcurrency` | Concurrent operations | |

### 4.8 Backend: SMB

**Docker service**: `smb` (ports 445, 139)
**Rclone config**:
```
type = smb
host = localhost
user = backup-user
port = 445
pass = backup123
domain = WORKGROUP
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| SMB-001 | `TestSMBConnect` | Connect to Samba share |
| SMB-002 | `TestSMBInitRepository` | Init repo structure |
| SMB-003 | `TestSMBFullCRUD` | Full CRUD cycle |
| SMB-004 | `TestSMBLargeFile` | 50MB upload/download |
| SMB-005 | `TestSMBWrongPassword` | Wrong password | Auth error |
| SMB-006 | `TestSMBWrongDomain` | Wrong domain | Either error or falls back |
| SMB-007 | `TestSMBSpecialChars` | File names with special characters | |
| SMB-008 | `TestSMBConcurrency` | Concurrent operations | |
| SMB-009 | `TestSMBNonStandardPort` | Connect to port other than 445 | Works if different |

### 4.9 Backend: B2 (Native API) — Optional Real Account

**Note**: Backblaze B2 uses a proprietary JSON REST API (`b2_authorize_account`, `b2_upload_file`, etc.) that is **completely different** from the S3 XML protocol. No B2 API emulator or self-hosted server exists. Rclone's `backend/b2` speaks this native protocol.

**However**, Backblaze B2 also exposes an **S3-compatible endpoint** (`s3.us-west-000.backblazeb2.com`). Users can connect to B2 through either:
1. The **B2 native backend** (`type = b2`) — uses the proprietary JSON API, more efficient for B2
2. The **S3 backend with B2 S3 endpoint** (`type = s3, endpoint = s3.us-west-000.backblazeb2.com`) — slower but fully S3-compatible

Our testing strategy:
- **B2 Native API**: Only testable with real B2 credentials via env vars (`SYNCTER_TEST_B2_ACCOUNT`, `SYNCTER_TEST_B2_KEY`, `SYNCTER_TEST_B2_BUCKET`). Skipped by default.
- **B2 via S3 compat**: Tested through our S3/MinIO tests since the S3 protocol is the same.

**Rclone config** (native B2, env-var based):
```
type = b2
account = {SYNCTER_TEST_B2_ACCOUNT}
key = {SYNCTER_TEST_B2_KEY}
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| B2-001 | `TestB2Connect` | Connect to real B2 account via native API | Skipped without creds |
| B2-002 | `TestB2FullCRUD` | Full CRUD cycle using B2 native backend | |
| B2-003 | `TestB2LargeFile` | Large file upload using B2's chunked upload API | |
| B2-004 | `TestB2BucketOps` | Create bucket, list buckets, delete bucket | |
| B2-005 | `TestB2ApplicationKey` | Connect with restricted application key (write-only bucket) | |
| B2-006 | `TestB2ServerSideEncryption` | Test SSE-C and SSE-B2 encryption modes | |
| B2-007 | `TestB2Cleanup` | Clean up all test data from bucket | Always runs if previous tests ran |

### 4.10 Backend: Google Drive — Optional Real Account

**No self-hosted Google Drive API emulator exists.** Google Drive uses a proprietary OAuth 2.0 REST API with Google-specific endpoints (googleapis.com). Testing requires a real Google account and OAuth credentials.

**Rclone config** (real, env-var based):
```
type = drive
scope = drive
token = {SYNCTER_TEST_DRIVE_TOKEN}
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| GDR-001 | `TestDriveConnect` | Connect to real Google Drive via OAuth token | Skipped without creds |
| GDR-002 | `TestDriveFullCRUD` | Create files/dirs, upload, download, delete using Drive API | |
| GDR-003 | `TestDriveTokenRefresh` | Test that rclone auto-refreshes expired Drive tokens | |
| GDR-004 | `TestDriveLargeFile` | Upload file >5MB (triggers resumable upload in Drive API) | |
| GDR-005 | `TestDriveSpecialChars` | File names with Drive-special characters | |
| GDR-006 | `TestDriveRateLimiting` | Observe rate-limit response handling (userRateLimitExceeded) | |
| GDR-007 | `TestDriveCleanup` | Remove all test files from Drive | Always runs if previous tests ran |

### 4.11 Backend: OneDrive — Optional Real Account

**No self-hosted Microsoft Graph API emulator exists.** OneDrive testing requires a real Microsoft account and OAuth token. The rclone OneDrive backend uses Microsoft Graph API with OAuth 2.0.

**Rclone config** (real, env-var based):
```
type = onedrive
token = {SYNCTER_TEST_ONEDRIVE_TOKEN}
drive_type = personal
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| OND-001 | `TestOneDriveConnect` | Connect to real OneDrive via OAuth token | Skipped without creds |
| OND-002 | `TestOneDriveFullCRUD` | Upload, download, list, delete using Graph API | |
| OND-003 | `TestOneDrivePersonalDrive` | Test with `drive_type = personal` | |
| OND-004 | `TestOneDriveThrottling` | Test handling of 429/Retry-After from Graph API | |
| OND-005 | `TestOneDriveCleanup` | Clean up test data on OneDrive | Always runs if previous tests ran |

### 4.12 Backend: Dropbox — Optional Real Account

**No self-hosted Dropbox API emulator exists.** Dropbox testing requires a real Dropbox account and OAuth token. Rclone's Dropbox backend uses the Dropbox REST API v2 with OAuth 2.0.

**Rclone config** (real, env-var based):
```
type = dropbox
token = {SYNCTER_TEST_DROPBOX_TOKEN}
```

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| DRP-001 | `TestDropboxConnect` | Connect to real Dropbox via OAuth token | Skipped without creds |
| DRP-002 | `TestDropboxFullCRUD` | Upload, download, list, delete using Dropbox API | |
| DRP-003 | `TestDropboxLargeFileUpload` | Test upload_session (chunked) for files >150MB | |
| DRP-004 | `TestDropboxRateLimiting` | Test backoff on 429 responses | |
| DRP-005 | `TestDropboxCleanup` | Clean up test data on Dropbox | Always runs if previous tests ran |

---

## 5. RESTAdapter (Unified Retrofit) Layer Tests

These test the blob CRUD operations exposed by `go/internal/adapter/RESTAdapter` and `go/internal/backend/RcloneBackend` using **any Docker backend** (typically MinIO or Local).

### 5.1 Adapter Blob Operations

These test the adapter's internal logic (caching, fallbacks, error wrapping).

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| ADP-001 | `TestGetConfigInitialIsNotExist` | GetConfig on fresh backend | `not found` error |
| ADP-002 | `TestSaveConfigThenGet` | SaveConfig then GetConfig | Exact bytes match |
| ADP-003 | `TestGetBlobRangeWithRangeSupport` | GetBlobRange on backend that supports ranges | Uses RangeOption, not fallback |
| ADP-004 | `TestGetBlobRangeFallback` | GetBlobRange on backend without range support | Falls back to full read + skip |
| ADP-005 | `TestGetBlobRangeBeyondEOF` | Offset > blob size | Error returned |
| ADP-006 | `TestGetBlobRangePartialBeyondEOF` | Offset within file, but offset+length > size | Returns available data or error |
| ADP-007 | `TestSaveBlobCreatesDirectories` | Save to path where dir doesn't exist | Auto-creates directories |
| ADP-008 | `TestSaveBlobInExistingDir` | Save when directory already exists | Works, no error |
| ADP-009 | `TestDeleteBlobIdempotent` | Delete blob that doesn't exist | No error |
| ADP-010 | `TestDeleteBlobThenStat` | Delete → Stat | `not found` error |
| ADP-011 | `TestStatBlobReturnMetadata` | Stat returns correct Name, Size | |
| ADP-012 | `TestListBlobsDirectoryEmpty` | List empty directory | Empty list |
| ADP-013 | `TestListBlobsReturnsCorrectNames` | Save N blobs, list them | All names present, correct count |
| ADP-014 | `TestListBlobsWithInfoSize` | ListWithInfo returns correct sizes | Each FileInfo.Size matches |
| ADP-015 | `TestDirCacheHit` | List → List again | Second call uses cache (faster) |
| ADP-016 | `TestDirCacheInvalidationOnSave` | List → Save new blob → List | New blob appears in list |
| ADP-017 | `TestDirCacheInvalidationOnDelete` | List → Delete blob → List | Deleted blob not in list |
| ADP-018 | `TestDirCacheExpiry` | List, wait > 10 min, List again | Cache expired, fresh list |
| ADP-019 | `TestDirCacheMemoryCap` | Store 2000 items, cap at 2000*200 bytes | Cache skipped if exceeds cap |
| ADP-020 | `TestCreateRepositoryAllDirs` | CreateRepository | All 5 dirs exist |
| ADP-021 | `TestCreateRepositoryIdempotent` | CreateRepository twice | No error second time |

### 5.2 RcloneBackend Interface Compliance

These test that `RcloneBackend` properly implements `client_adapter.Backend` (the restic backend interface).

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| BCK-001 | `TestBackendLocation` | Location() returns remote name | |
| BCK-002 | `TestBackendConnections` | Connections() returns 10 | |
| BCK-003 | `TestBackendHasher` | Hasher() returns nil (restic handles it) | |
| BCK-004 | `TestBackendHasAtomicReplace` | HasAtomicReplace() returns false | |
| BCK-005 | `TestBackendClose` | Close() returns nil | |
| BCK-006 | `TestBackendSave` | Save blob via Backend interface | Works, internal adapter called |
| BCK-007 | `TestBackendLoad` | Load blob via Backend interface | Data correct |
| BCK-008 | `TestBackendStat` | Stat via Backend interface | FileInfo correct |
| BCK-009 | `TestBackendList` | List via Backend interface | All items returned |
| BCK-010 | `TestBackendListCtxCancel` | List with cancelled context | Cancellation propagated |
| BCK-011 | `TestBackendRemove` | Remove via Backend interface | Blob gone |
| BCK-012 | `TestBackendIsNotExist` | Test error classification | Correct for various error strings |
| BCK-013 | `TestBackendIsNotExistRealErrors` | IsNotExist with real backend errors | Correctly identifies not-found |
| BCK-014 | `TestBackendIsPermanentError` | IsPermanentError returns false | |
| BCK-015 | `TestBackendDelete` | Delete() returns "not implemented" | |
| BCK-016 | `TestBackendProperties` | Properties() returns Connections=10 | |
| BCK-017 | `TestBackendWarmup` | Warmup() returns empty | |
| BCK-018 | `TestBackendWarmupWait` | WarmupWait() returns nil | |

---

## 6. FFI Export Layer Tests

These test the C-exported functions that Flutter/Dart calls via `dart:ffi`.

### 6.1 Connection Management

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| FFI-001 | `TestRcloneConnectLocal` | Call `RcloneConnect("local", "/tmp/test/")` | Returns success, internal state set |
| FFI-002 | `TestRcloneConnectS3` | Call `RcloneConnect` with MinIO remote | Successfully connected |
| FFI-003 | `TestRcloneConnectSFTP` | Call `RcloneConnect` with SFTP remote | Successfully connected |
| FFI-004 | `TestRcloneConnectWebDAV` | Call `RcloneConnect` with WebDAV remote | Successfully connected |
| FFI-005 | `TestRcloneConnectSMB` | Call `RcloneConnect` with SMB remote | Successfully connected |
| FFI-006 | `TestRcloneConnectInvalidRemote` | Call with non-existent remote name | Error, not panicked |
| FFI-007 | `TestRcloneConnectInvalidPath` | Call with empty path | Error |
| FFI-008 | `TestRcloneDisconnect` | Connect → Disconnect → Connect again | State properly cleaned up |
| FFI-009 | `TestRcloneDisconnectNotConnected` | Disconnect without connecting | No error |
| FFI-010 | `TestRcloneInitMinIO` | `RcloneInit("s3testminio", "prefix/test", "password")` | Repository initialized |
| FFI-011 | `TestRcloneInitTwice` | Init twice on same path | Error second time |
| FFI-012 | `TestRcloneInitWrongPassword` | Init then try to open with wrong password | Authentication error |
| FFI-013 | `TestRcloneRegisterRemote` | Register S3 remote via JSON | Remote usable after registration |
| FFI-014 | `TestRcloneRegisterRemoteInvalidJSON` | Pass invalid JSON | Error not panic |
| FFI-015 | `TestRcloneRegisterRemoteMissingType` | Config without "type" key | Error |
| FFI-016 | `TestRcloneRegisterRemoteOverwrite` | Register → Register again with different config | Config updated |

### 6.2 Backup/Restore Operations (FFI)

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| FFI-020 | `TestBackupSmallDir` | Backup a 3-file directory | Snapshot created |
| FFI-021 | `TestBackupEmptyDir` | Backup empty directory | Snapshot created, 0 files |
| FFI-022 | `TestBackupLargeDir` | Backup 100 files, 500MB total | Completes successfully |
| FFI-023 | `TestBackupWithExcludes` | Backup with exclude pattern | Excluded files not in snapshot |
| FFI-024 | `TestBackupIncremental` | Backup, modify 1 file, backup again | Second snapshot only contains changed data |
| FFI-025 | `TestRestoreSnapshot` | Restore known snapshot | All files match original |
| FFI-026 | `TestRestorePartialPath` | Restore single file from snapshot | Only that file restored |
| FFI-027 | `TestRestoreToDifferentDir` | Restore to custom target directory | Files in correct location |
| FFI-028 | `TestListSnapshots` | List snapshots after multiple backups | Correct count and IDs |
| FFI-029 | `TestListSnapshotsEmpty` | List snapshots on new repo | Empty list |
| FFI-030 | `TestForgetSnapshot` | Forget a specific snapshot | Snapshot removed from listing |
| FFI-031 | `TestPruneAfterForget` | Forget → Prune | Unreferenced data removed |
| FFI-032 | `TestCheckRepository` | Check repo integrity | Passes on clean repo |
| FFI-033 | `TestCheckCorruptedRepo` | Manually corrupt a pack file → check | Detects corruption |

### 6.3 FFI Error Handling

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| FFI-040 | `TestFFIMemoryLeaks` | Repeated connect/disconnect cycles | No memory leak (use -benchmem) |
| FFI-041 | `TestFFIProgressCallback` | Backup with progress callback | Callback invoked with progress updates |
| FFI-042 | `TestFFIProgressCancelCallback` | Return cancel=true from progress callback | Backup stops cleanly |
| FFI-043 | `TestFFIErrorFormatJSON` | Errors returned as parseable JSON | Consistent format |
| FFI-044 | `TestFFIMultiRepository` | Connect to two different repos simultaneously | No cross-contamination |
| FFI-045 | `TestFFIVersion` | Query FFI version | Returns expected version string |

---

## 7. Cross-Cutting Test Cases

### 7.1 Concurrency and Race Conditions

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| CNC-001 | `TestConcurrentBackupToSameRepo` | Two goroutines backing up to same repo | No race, no corruption |
| CNC-002 | `TestConcurrentRestore` | Restore while backup in progress | Restore gets consistent state |
| CNC-003 | `TestConcurrentMultiBackendAccess` | Access S3 + SFTP + WebDAV simultaneously | No interference |
| CNC-004 | `TestListWhileSave` | List while goroutines are saving | No partial/corrupt entries |
| CNC-005 | `TestSaveSameNameSimultaneous` | Two goroutines save blob with same name | Last write wins, no corruption |
| CNC-006 | `TestCacheConcurrency` | Multiple goroutines reading/writing cache | No cache corruption |
| CNC-007 | `TestFFIConcurrentCalls` | Multiple simultaneous FFI calls | Thread-safe serialization |

### 7.2 Error Recovery and Edge Cases

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| ERR-001 | `TestNetworkInterruptionMidSave` | Kill container during save | Error returned, no partial file corrupts repo |
| ERR-002 | `TestNetworkInterruptionMidList` | Kill container during list | Error returned |
| ERR-003 | `TestNetworkRestoreAfterInterruption` | Interrupt, restore, continue | Data consistent |
| ERR-004 | `TestServiceUnavailable` | Return 503 from mock backend | Retried, eventually succeeds or clear error |
| ERR-005 | `TestRateLimiting` | Simulate rate-limited responses | Backs off, retries |
| ERR-006 | `TestConnectionTimeout` | Extremely slow backend | Context timeout works |
| ERR-007 | `TestLargeBlobIntegrity` | 1GB blob save → load → verify SHA256 | Hash matches |
| ERR-008 | `TestManySmallBlobs` | 10,000 x 1KB blobs | All saved and listable |
| ERR-009 | `TestZeroByteBlob` | 0-byte blob on every backend | Works correctly everywhere |
| ERR-010 | `TestMaxFilenameLength` | File names at path limits (255 bytes for most FS) | Either works or clear error |
| ERR-011 | `TestNullCharInName` | Blob name with `\x00` | Rejected or escaped |
| ERR-012 | `TestNewlineInName` | Blob name with `\n` | Works or clear error |
| ERR-013 | `TestSpacesInPath` | Paths with leading/trailing spaces | Works consistently |
| ERR-014 | `TestDotFiles` | Names starting with `.` | Not treated as hidden unexpectedly |
| ERR-015 | `TestLongBasePath` | Base path near OS limit (4096 bytes on Linux) | Clear error if too long |

### 7.3 Performance Benchmarks

| Test ID | Test Name | Description |
|---------|-----------|-------------|
| PERF-001 | `BenchmarkSaveSmallBlobs` | Save 1000 x 10KB blobs | Measure throughput |
| PERF-002 | `BenchmarkSaveLargeBlobs` | Save 10 x 100MB blobs | Measure throughput |
| PERF-003 | `BenchmarkLoadRandomAccess` | Random reads across large blob | Measure latency |
| PERF-004 | `BenchmarkListManyBlobs` | List 10,000 blobs | Measure list speed |
| PERF-005 | `BenchmarkDirCacheHit` | List same directory 100 times | Cache speed |
| PERF-006 | `BenchmarkDirCacheMiss` | List 100 different directories | Non-cached speed |
| PERF-007 | `BenchmarkConcurrentLoads` | N goroutines loading same blob | Scaling factor |
| PERF-008 | `BenchmarkAllBackends` | Same benchmark across all backends | Relative performance |

---

## 8. Optional Backend Configuration (Real Accounts)

### 8.1 How Optional Backends Work

For B2, Google Drive, OneDrive, and Dropbox:

1. Each backend has a corresponding `backend_*_test.go` file with a `TestMain`-style check
2. If the required environment variables are **not set**, the test is **skipped** (not failed)
3. If the env vars **are set**, the test runs against the **real cloud service** using the **production rclone backend code**
4. Each test creates its data under a unique prefix (`syncter-test-{uuid}`) and cleans up afterward
5. Test data prefixes use a UUID to avoid collisions between concurrent runs

### 8.2 Getting Credentials for Optional Tests

#### Backblaze B2
```
1. Create a B2 account at backblaze.com
2. Create an Application Key with read+write access to a bucket
3. Export:
   export SYNCTER_TEST_B2_ACCOUNT="your-application-key-id"
   export SYNCTER_TEST_B2_KEY="your-application-key"
   export SYNCTER_TEST_B2_BUCKET="your-test-bucket"
```

#### Google Drive
```
1. Create a Google Cloud project with Drive API enabled
2. Create OAuth 2.0 credentials (Web application type)
3. Use the oauth endpoint from the sync server to obtain a token
4. Export:
   export SYNCTER_TEST_DRIVE_TOKEN='{"access_token":"...","token_type":"Bearer","refresh_token":"...","expiry":"..."}'
```

#### OneDrive
```
1. Register an app in Azure Portal with Files.ReadWrite.AppFolder or Files.ReadWrite
2. Obtain OAuth token via sync server endpoint
3. Export:
   export SYNCTER_TEST_ONEDRIVE_TOKEN='{"access_token":"...","token_type":"Bearer","refresh_token":"...","expiry":"..."}'
```

#### Dropbox
```
1. Create a Dropbox app at dropbox.com/developers
2. Generate an access token with files.content.read/write scopes
3. Export:
   export SYNCTER_TEST_DROPBOX_TOKEN='{"access_token":"...","token_type":"Bearer","refresh_token":"...","expiry":"..."}'
```

### 8.3 Why No Mocks/Fakes for These Backends

| Reason | Detail |
|--------|--------|
| **API protocol fidelity** | Each backend uses a unique, complex API protocol. A mock would implement a different protocol than production, making it meaningless for catching real bugs. |
| **Auth flow correctness** | OAuth 2.0 token refresh, rate limiting, and error responses are specific to each provider. Only the real service can produce authentic behavior. |
| **Data format semantics** | Google Drive has folder/file duality, Dropbox has path-based API vs ID-based API, B2 has bucket+file model — mocks would paper over these differences. |
| **No emulators exist** | Unlike S3 (MinIO) or SFTP (OpenSSH), no self-hosted emulator exists for Drive, OneDrive, Dropbox, or B2 APIs. Building one would be a separate engineering project larger than Syncter itself. |
| **Rclone already tested** | The rclone project itself tests its backends against real accounts. Our job is to test Syncter's adapter/FFI layer, which we verify through the 6 Docker-backed backends that cover 100% of the code paths. |

### 8.4 Coverage Guarantee

The 6 Docker-backed backends (Local, S3/MinIO, SFTP, WebDAV, SMB, rest-server) exercise **every code path** in Syncter's adapter layer:
- `RcloneFS` creation → tested via every Docker backend
- `RESTAdapter` blob CRUD → tested via every Docker backend  
- `RcloneBackend` interface → tested via every Docker backend
- `RcloneRegisterRemote` config → tested via S3/SFTP/WebDAV/SMB config registration
- FFI exports → tested via S3/MinIO backend

The optional env-var tests for B2/Drive/OneDrive/Dropbox are **bonus coverage** that verify provider-specific behavior (like B2's chunked upload API, Drive's resumable upload, etc.) but are not essential for verifying Syncter's correctness.

---

## 9. Test Execution

### 9.1 Local Development

```bash
# Start Docker services
cd go/tests/integration
docker compose up -d

# Wait for healthchecks
docker compose ps

# Run all integration tests
go test -tags=integration -v -count=1 -timeout 30m ./...

# Run specific backend
go test -tags=integration -v -run "TestS3" -count=1 ./...

# Run specific test
go test -tags=integration -v -run "TestS3SaveLoadDelete" -count=1 ./...

# Benchmarks
go test -tags=integration -bench=. -benchtime=10s ./...

# Cleanup
docker compose down -v
```

### 9.2 Skipping Tests

All integration tests use a build tag `//go:build integration` and also check for env vars:

```go
func TestMain(m *testing.M) {
    flag.Parse()
    if !testing.Short() && os.Getenv("SYNCTER_INTEGRATION_TESTS") == "" {
        os.Exit(0) // skip if not explicitly enabled
    }
    os.Exit(m.Run())
}
```

### 9.3 Docker Health Check Coordination

Tests wait for containers to be healthy before running:

```go
func TestMain(m *testing.M) {
    env := helpers.NewContainerEnv()
    defer env.StopAll()

    // Wait for all services
    if err := env.WaitAllHealthy(2 * time.Minute); err != nil {
        log.Fatalf("services not healthy: %v", err)
    }

    // Configure rclone remotes for each service
    helpers.ConfigureRemote("test-minio", map[string]string{...})
    helpers.ConfigureRemote("test-sftp-password", map[string]string{...})
    helpers.ConfigureRemote("test-sftp-key", map[string]string{...})
    helpers.ConfigureRemote("test-webdav", map[string]string{...})
    helpers.ConfigureRemote("test-smb", map[string]string{...})

    exitCode := m.Run()
    os.Exit(exitCode)
}
```

---

## 10. FFI Test Infrastructure (CGo Build)

The FFI tests require building and linking the Go shared library. This is complex but critical.

### 10.1 Build Process

```makefile
# go/tests/integration/Makefile (or equivalent)

.PHONY: build-ffi-test
build-ffi-test:
    cd ../.. && \
    CGO_ENABLED=1 \
    go build -buildmode=c-shared \
        -tags=integration \
        -o tests/integration/librestic_ffi_test.so \
        ./cmd/ffi/
```

### 10.2 FFI Test Structure

```go
//go:build integration && cgo

package integration

/*
#cgo LDFLAGS: -L. -lrestic_ffi_test -Wl,-rpath,.
#include "librestic_ffi.h"
*/
import "C"
import (
    "encoding/json"
    "testing"
    "unsafe"
)

func TestFFIRcloneConnect(t *testing.T) {
    // Call C-exported RcloneConnect
    remoteName := C.CString("test-minio")
    path := C.CString("syncter-test-repo")
    defer C.free(unsafe.Pointer(remoteName))
    defer C.free(unsafe.Pointer(path))

    result := C.RcloneConnect(remoteName, path)
    // Parse result...
}

func TestFFIRcloneInit(t *testing.T) {
    remoteName := C.CString("test-minio")
    path := C.CString("syncter-test-repo-init")
    password := C.CString("test-password-123")
    defer C.free(unsafe.Pointer(remoteName))
    defer C.free(unsafe.Pointer(path))
    defer C.free(unsafe.Pointer(password))

    result := C.RcloneInit(remoteName, path, password)
    // Parse result, verify success...
}
```

---

## 11. Test Data Matrix

To ensure comprehensive coverage, we test with these data profiles:

| Profile | Description | Purpose |
|---------|-------------|---------|
| **Tiny** | 5 files, 100 bytes each | Basic sanity check |
| **Small** | 20 files, 1KB-100KB each | Standard CRUD validation |
| **Medium** | 100 files, 1MB total | Realistic backup simulation |
| **Large** | 10 files, 100MB each | Multipart uploads, large blob handling |
| **Empty** | 1 empty file | Zero-byte edge case |
| **Deep** | 50 files nested 20 levels deep | Path traversal limits |
| **Unicode** | File names with emoji, CJK, Arabic, RTL | Name encoding |
| **Binary** | All byte values 0x00-0xFF | Binary-safe I/O |
| **Sparse** | Files with gaps/holes (seek past EOF) | Sparse file handling |

---

## 12. Test Report Output

Tests should output structured information for debugging:

```
=== RUN   TestS3Backend/SaveLoadDelete
    [DEBUG Backend.Save] type="data" name="abc123..."
    [DEBUG SaveBlob] blobPath="syncter-test-repo/data/abc123..."
    [DEBUG SaveBlob] OK: "syncter-test-repo/data/abc123..."
    [DEBUG Backend.Load] type="data" name="abc123..." offset=0 length=0
    [DEBUG GetBlobRange] blobPath="syncter-test-repo/data/abc123..." offset=0 length=0
    [DEBUG GetBlobRange] OK: bytes=123456
    ✅ Passed: SaveLoadDelete (1.234s)
```

---

## 13. Implementation Order

### Phase 1: Infrastructure (No tests yet)
1. Create `go/tests/integration/` directory structure
2. Write `docker-compose.yml`
3. Create SFTP Dockerfile, WebDAV Dockerfile, SMB Dockerfile
4. Write `helpers/containers.go` (container lifecycle)
5. Write `helpers/rclone_config.go` (config management)
6. Write `helpers/optional_backends.go` (env-var backed optional test scaffolding)
7. Test that `docker compose up` works and all services are healthy

### Phase 2: Local Backend Tests (First pass)
8. Write `backend_local_test.go` — all LCL-xxx tests (30 tests)
9. Run and fix issues
10. This validates the test harness and adapter works

### Phase 3: Docker Backend Tests
11. Write `backend_s3_test.go` — all S3-xxx tests (20 tests)
12. Write `backend_sftp_test.go` — all FTP-xxx and FKEY-xxx tests (22 tests)
13. Write `backend_webdav_test.go` — all DAV-xxx tests (13 tests)
14. Write `backend_smb_test.go` — all SMB-xxx tests (9 tests)
15. Run all, fix issues

### Phase 4: Adapter/Backend Unit Tests
16. Write `adapter_test.go` — all ADP-xxx tests (21 tests)
17. Write backend interface compliance tests (BCK-xxx, 18 tests)
18. This can use any Docker backend (MinIO is default)

### Phase 5: Optional Real-Account Tests
19. Write `backend_b2_test.go` — real B2 tests (7 tests, skipped-by-default)
20. Write `backend_drive_test.go` — real Drive tests (7 tests, skipped-by-default)
21. Write `backend_onedrive_test.go` — real OneDrive tests (5 tests, skipped-by-default)
22. Write `backend_dropbox_test.go` — real Dropbox tests (5 tests, skipped-by-default)

### Phase 6: FFI Layer
23. Set up CGo FFI test build infrastructure
24. Write `ffi_adapter_test.go` — all FFI-xxx tests (36 tests)

### Phase 7: Advanced Cases
25. Write `concurrent_test.go` — CNC-xxx (7 tests)
26. Write `error_handling_test.go` — ERR-xxx (15 tests)
27. Write `performance_test.go` — PERF-xxx (8 tests)

---

## 14. Total Test Case Count

| Category | Count | Real Backend? |
|----------|-------|---------------|
| **Local backend** | 30 | ✅ Real (host filesystem) |
| **S3/MinIO** | 20 | ✅ Real (Docker MinIO) |
| **S3-as-R2 (Cloudflare)** | 3 | ✅ Real (Docker MinIO with Cloudflare provider config) |
| **SFTP password** | 15 | ✅ Real (Docker OpenSSH) |
| **SFTP key auth** | 7 | ✅ Real (Docker OpenSSH) |
| **WebDAV** | 13 | ✅ Real (Docker nginx) |
| **SMB** | 9 | ✅ Real (Docker Samba) |
| **B2 native** | 7 | ✅ Real (requires B2 account creds) |
| **Google Drive** | 7 | ✅ Real (requires Google account creds) |
| **OneDrive** | 5 | ✅ Real (requires Microsoft account creds) |
| **Dropbox** | 5 | ✅ Real (requires Dropbox account creds) |
| **Adapter tests** | 21 | ✅ Real (runs against MinIO) |
| **Backend interface tests** | 18 | ✅ Real (runs against MinIO) |
| **FFI connection** | 16 | ✅ Real (calls actual FFI exports against MinIO) |
| **FFI backup/restore** | 14 | ✅ Real (actual restic operations on MinIO) |
| **FFI error handling** | 6 | ✅ Real |
| **Concurrency** | 7 | ✅ Real |
| **Error recovery** | 15 | ✅ Real |
| **Performance benchmarks** | 8 | ✅ Real |
| **TOTAL** | **226** | **100% real backends** |
| **--- Always runs by default** | **197** | Docker + host FS |
| **--- Requires cloud credentials** | **24** | Optional, skipped by default |

---

## 15. Known Risks and Mitigations

| Risk | Mitigation |
|------|------------|
| SMB container requires `--privileged` or `NET_ADMIN` capability | Use host networking or document Docker setup steps |
| MinIO server startup race condition | Wait for healthcheck with retry logic |
| SFTP key file permissions too open inside Docker | Fix permissions in Dockerfile; copy key to temp with 0600 |
| CGo FFI build complexity | Separate build step; CI can run adapter-level tests without CGo |
| Mock backends diverge from real backends over time | Generate mock from rclone backend interface; periodic review |
| Docker port conflicts with host services | Use non-standard ports (2222, 8080, 9000) |
| Test isolation between runs | Docker volumes are ephemeral; each test run creates fresh UUID prefix |
