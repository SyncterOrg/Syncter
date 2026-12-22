package main

import (
	"encoding/json"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// TestDispatchTableMatchesFFIExports asserts the dispatch table covers
// exactly the engine functions exported by cmd/ffi.
func TestDispatchTableMatchesFFIExports(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "ffi", "exports.go"))
	if err != nil {
		t.Fatalf("read exports: %v", err)
	}
	exportRe := regexp.MustCompile(`^//export\s+(\w+)`)
	exports := map[string]bool{}
	for _, line := range strings.Split(string(raw), "\n") {
		if m := exportRe.FindStringSubmatch(line); m != nil {
			exports[m[1]] = true
		}
	}
	delete(exports, "FreeCString")
	delete(exports, "SyncterHoldAppLock")

	for name := range methods {
		if !exports[name] {
			t.Errorf("method %q has no //export in cmd/ffi", name)
		}
		delete(exports, name)
	}
	for name := range exports {
		t.Errorf("//export %q is missing from the dispatch table", name)
	}
	if len(methods) != 238 {
		t.Errorf("dispatch table has %d methods, want 238", len(methods))
	}
}

// TestDispatchZeroArgMethod runs a zero-argument method through the
// dispatcher; RcloneGetBackupProgress is safe without a connection.
func TestDispatchZeroArgMethod(t *testing.T) {
	raw, err := dispatchMethod("RcloneGetBackupProgress", "")
	if err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	var env struct {
		Success bool `json:"success"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("envelope: %v", err)
	}
	if !env.Success {
		t.Fatalf("success = false: %s", raw)
	}
}

// TestDispatchRejectsWrongStringArity checks that a 3-string method given 2
// strings fails with a clear error.
func TestDispatchRejectsWrongStringArity(t *testing.T) {
	_, err := dispatchMethod("RcloneListDirByBackup", `["a","b"]`)
	if err == nil {
		t.Fatal("expected an error")
	}
	if !strings.Contains(err.Error(), "3") {
		t.Errorf("error %q should mention the expected arity of 3", err)
	}
}

// TestDispatchJSONMethodRejectsArray checks that a JSON-object method given
// an array fails with a clear error.
func TestDispatchJSONMethodRejectsArray(t *testing.T) {
	_, err := dispatchMethod("RcloneBackupAdvancedByBackup", `["x"]`)
	if err == nil {
		t.Fatal("expected an error")
	}
	if !strings.Contains(err.Error(), "JSON object") {
		t.Errorf("error %q should say a JSON object is required", err)
	}
}

// TestDispatchRefusesSecretReplies checks that the CLI cannot run a method whose reply
// can carry a recovery key.
func TestDispatchRefusesSecretReplies(t *testing.T) {
	_, err := dispatchMethod("AccountConfirmEmail", `{"code":"123456"}`)
	if err == nil || !strings.Contains(err.Error(), "one-time secret") {
		t.Fatalf("AccountConfirmEmail error = %v", err)
	}
	_, err = dispatchMethod("AccountRenewRecoveryKey", `{}`)
	if err == nil || !strings.Contains(err.Error(), "one-time secret") {
		t.Fatalf("AccountRenewRecoveryKey error = %v", err)
	}
	_, err = dispatchMethod("AccountStartOver", `{"code":"123456"}`)
	if err == nil || !strings.Contains(err.Error(), "one-time secret") {
		t.Fatalf("AccountStartOver error = %v", err)
	}
	for _, method := range []string{"AccountSignIn", "AccountSignInMFA", "VaultCreateLocal", "VaultConvertPasswordVault", "VaultRenewRecoveryKey"} {
		_, err = dispatchMethod(method, `{}`)
		if err == nil || !strings.Contains(err.Error(), "one-time secret") {
			t.Fatalf("%s error = %v", method, err)
		}
	}
}

// TestMergeRepoTargetSkipsAccountMethods checks that -r never fills repository
// fields into account methods.
func TestMergeRepoTargetSkipsAccountMethods(t *testing.T) {
	got, err := mergeRepoTarget("AccountStatus", `{"x":1}`, &repoSession{})
	if err != nil {
		t.Fatalf("merge: %v", err)
	}
	if got != `{"x":1}` {
		t.Fatalf("merged account params = %s", got)
	}
}

// removedPasswordExports are the exports that took a restic password, by name.
// Their ID-based twins replace them on every public surface.
var removedPasswordExports = []string{
	"ResticCheck", "ResticCheckAdvanced", "RcloneListDir", "RcloneExtractFile",
	"RcloneExtractFileWithProgress", "RcloneExtractSelection", "RcloneRestore",
	"RcloneRestoreAdvanced", "RcloneBackup", "RcloneBackupAdvanced", "RcloneInit",
	"RcloneGetRepoStats", "RcloneForgetSnapshots", "RcloneForgetByPolicy",
	"RclonePrepareRepository", "RcloneGetSnapshot", "RcloneGetSnapshotSummariesBatch",
	"ResticRepairIndex", "ResticPrune", "ResticPruneAdvanced", "ResticListKeys",
	"ResticAddKey", "ResticRemoveKey", "ResticRepairSnapshots", "ResticCopy",
	"RcloneDiffSnapshots", "RcloneRewriteSnapshot", "ResticUnlock",
	"RcloneExportSnapshotArchive", "ResticUpgradeRepositoryLayout",
}

// passwordExceptions are the public calls that still take a secret the person
// types, and not a restic password: a backup key typed once to connect a backup,
// the local WebDAV server's password, and the vault conversion of a password
// vault. Account calls take account passwords and are exempt by prefix in
// passwordFieldViolations.
var passwordExceptions = map[string]bool{
	"KeyStoreConnectBackup":     true,
	"WebDAVStart":               true,
	"VaultConvertPasswordVault": true,
}

// passwordFieldViolations returns the names of engine request fields that
// decode a "password", "source_password" or "destination_password" key, for the
// engine function behind each public method. It reads the engine source, so it
// sees the request structs the function decodes directly. It does not follow
// calls to other engine functions, so it is a guard, not a proof.
func passwordFieldViolations(t *testing.T, entries map[string]string) []string {
	t.Helper()
	fset := token.NewFileSet()
	pkgs, err := parser.ParseDir(fset, filepath.Join("..", "..", "internal", "engine"),
		func(fi os.FileInfo) bool { return !strings.HasSuffix(fi.Name(), "_test.go") }, 0)
	if err != nil {
		t.Fatalf("parse engine: %v", err)
	}
	funcs := map[string]*ast.FuncDecl{}
	types := map[string]*ast.TypeSpec{}
	for _, pkg := range pkgs {
		for _, file := range pkg.Files {
			for _, decl := range file.Decls {
				switch d := decl.(type) {
				case *ast.FuncDecl:
					if d.Recv == nil {
						funcs[d.Name.Name] = d
					}
				case *ast.GenDecl:
					for _, spec := range d.Specs {
						if ts, ok := spec.(*ast.TypeSpec); ok {
							types[ts.Name.Name] = ts
						}
					}
				}
			}
		}
	}
	forbidden := map[string]bool{"password": true, "source_password": true, "destination_password": true}
	var out []string
	for method, name := range entries {
		if passwordExceptions[method] || strings.HasPrefix(method, "Account") {
			continue
		}
		fd := funcs[name]
		if fd == nil {
			t.Errorf("engine has no function %s for %s", name, method)
			continue
		}
		for _, field := range fd.Type.Params.List {
			for _, ident := range field.Names {
				if strings.Contains(strings.ToLower(ident.Name), "password") {
					out = append(out, method+" parameter "+ident.Name)
				}
			}
		}
		ast.Inspect(fd.Body, func(n ast.Node) bool {
			id, ok := n.(*ast.Ident)
			if !ok {
				return true
			}
			ts := types[id.Name]
			if ts == nil {
				return true
			}
			st, ok := ts.Type.(*ast.StructType)
			if !ok {
				return true
			}
			for _, f := range st.Fields.List {
				if f.Tag == nil {
					continue
				}
				tag, err := strconv.Unquote(f.Tag.Value)
				if key := reflect.StructTag(tag).Get("json"); err == nil && forbidden[key] {
					out = append(out, method+" decodes "+id.Name+" field "+key)
				}
			}
			return true
		})
	}
	return out
}

// engineFuncName returns the engine function a dispatch entry calls.
func engineFuncName(fn any) string {
	full := runtime.FuncForPC(reflect.ValueOf(fn).Pointer()).Name()
	return full[strings.LastIndex(full, ".")+1:]
}

// TestPasswordSurfaceIsGone checks that no public surface takes a restic
// password: the call table, the FFI exports and the engine request structs of
// the table's methods. The exceptions are listed in passwordExceptions.
func TestPasswordSurfaceIsGone(t *testing.T) {
	// The scanner must see a known password reader, or the check below proves nothing.
	if len(passwordFieldViolations(t, map[string]string{"ResticCheckAdvanced": "ResticCheckAdvanced"})) == 0 {
		t.Fatal("password scan found nothing in ResticCheckAdvanced")
	}
	for _, name := range removedPasswordExports {
		if _, ok := methods[name]; ok {
			t.Errorf("removed export %s is still in the call table", name)
		}
	}
	entries := map[string]string{}
	for name, m := range methods {
		entries[name] = engineFuncName(m.fn)
	}
	if v := passwordFieldViolations(t, entries); len(v) > 0 {
		t.Errorf("call table methods take a password:\n%s", strings.Join(v, "\n"))
	}

	raw, err := os.ReadFile(filepath.Join("..", "ffi", "exports.go"))
	if err != nil {
		t.Fatalf("read exports: %v", err)
	}
	exportRe := regexp.MustCompile(`^//export\s+(\w+)`)
	removed := map[string]bool{}
	for _, name := range removedPasswordExports {
		removed[name] = true
	}
	for _, line := range strings.Split(string(raw), "\n") {
		if m := exportRe.FindStringSubmatch(line); m != nil && removed[m[1]] {
			t.Errorf("FFI still exports %s", m[1])
		}
	}
	if !strings.Contains(string(raw), "func ResticCheckByBackup(backupID *C.char)") {
		t.Errorf("FFI lost the ID-based ResticCheckByBackup export")
	}
	if strings.Contains(string(raw), "password *C.char") {
		t.Errorf("an FFI export still takes a password argument")
	}
}

// TestCLIPasswordMethodsRefused checks the removed methods fail as unknown
// methods, which is what `syncter call <method>` shows for them.
func TestCLIPasswordMethodsRefused(t *testing.T) {
	for _, name := range []string{"ResticCheckAdvanced", "RcloneListDir", "RcloneInit"} {
		_, err := dispatchMethod(name, `{}`)
		if err == nil || !strings.Contains(err.Error(), "unknown method") {
			t.Errorf("%s error = %v, want unknown method", name, err)
		}
	}
}

// TestRepoTargetCarriesBackupIDNotPassword checks the -r target: the repository
// is named by its backup ID, and no request built from it carries a password.
func TestRepoTargetCarriesBackupIDNotPassword(t *testing.T) {
	s := &repoSession{Repo: store.Repository{ID: "backup-1", Path: "/repo"}, Remote: "local"}
	target := s.target()
	if target["backupId"] != "backup-1" || target["path"] != "/repo" || target["remote"] != "local" {
		t.Fatalf("target = %v", target)
	}
	if _, ok := target["password"]; ok {
		t.Fatalf("target carries a password: %v", target)
	}
	got, err := mergeRepoTarget("ResticCheckAdvancedByBackup", `{"read_data":false}`, s)
	if err != nil {
		t.Fatalf("merge: %v", err)
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(got), &obj); err != nil {
		t.Fatalf("merged params: %v", err)
	}
	if obj["backupId"] != "backup-1" || obj["path"] != "/repo" {
		t.Fatalf("merged params = %s", got)
	}
	if _, ok := obj["password"]; ok {
		t.Fatalf("merged params carry a password: %s", got)
	}
}

// TestRepoFlagRunsStatsThroughBackupID runs a command with -r on a repository
// whose key sits in the vault. The command reaches the engine by backup ID and
// prints the repository's stats; nothing on the way carries the key.
func TestRepoFlagRunsStatsThroughBackupID(t *testing.T) {
	newSandboxDB(t)
	useDeviceKeyStore(t)
	t.Setenv("SYNCTER_VAULT_PASSWORD", "")
	if _, err := engine.CreateDeviceKeyVault(appdirs.VaultPath()); err != nil {
		t.Fatalf("create vault: %v", err)
	}
	if _, err := engine.OpenDeviceKeyVault(appdirs.VaultPath()); err != nil {
		t.Fatalf("open vault: %v", err)
	}
	const id = "cli-twin-repo"
	repoPath := filepath.Join(t.TempDir(), "repo")
	if _, err := session.ParseEnvelope(engine.RcloneInitForBackup("", repoPath, id)); err != nil {
		t.Fatalf("init repository: %v", err)
	}
	st, err := store.Open(appdirs.DatabasePath())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	if err := st.UpsertRepository(store.Repository{ID: id, Name: "twin", Path: repoPath, Type: "local"}); err != nil {
		t.Fatalf("add repository row: %v", err)
	}
	st.Close()

	stdout, err := runCLI(t, "stats", "-r", "twin", "--json")
	if err != nil {
		t.Fatalf("stats -r: %v", err)
	}
	var stats map[string]any
	if err := json.Unmarshal([]byte(stdout), &stats); err != nil || len(stats) == 0 {
		t.Fatalf("stats output %q is not a JSON object: %v", stdout, err)
	}
	if strings.Contains(stdout, "password") {
		t.Fatalf("stats output names a password: %s", stdout)
	}
}
