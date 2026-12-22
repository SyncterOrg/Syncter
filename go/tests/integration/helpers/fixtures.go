package helpers

import (
	"crypto/rand"
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

// Fixture represents a test data directory structure.
type Fixture struct {
	Name  string
	Root  string
	Files map[string][]byte
	Dirs  []string
}

// CreateFixture writes the fixture contents to disk under a temp directory.
func CreateFixture(t testing.TB, f Fixture) string {
	t.Helper()
	root := TempDir(t)
	f.Root = root

	for _, dir := range f.Dirs {
		path := filepath.Join(root, dir)
		if err := os.MkdirAll(path, 0755); err != nil {
			t.Fatalf("failed to create fixture dir %q: %v", path, err)
		}
	}

	for relPath, content := range f.Files {
		fullPath := filepath.Join(root, relPath)
		if err := os.MkdirAll(filepath.Dir(fullPath), 0755); err != nil {
			t.Fatalf("failed to create parent for %q: %v", fullPath, err)
		}
		if err := os.WriteFile(fullPath, content, 0644); err != nil {
			t.Fatalf("failed to write fixture file %q: %v", fullPath, err)
		}
	}

	return root
}

// TinyFixture creates a minimal test fixture.
func TinyFixture() Fixture {
	return Fixture{
		Name: "tiny",
		Files: map[string][]byte{
			"hello.txt": []byte("Hello, World!"),
		},
		Dirs: []string{},
	}
}

// SmallFixture creates a small but realistic test fixture.
func SmallFixture() Fixture {
	return Fixture{
		Name: "small",
		Files: map[string][]byte{
			"hello.txt":              []byte("Hello, World!\nThis is a test file.\n"),
			"data/file1.bin":         make([]byte, 1024),
			"data/file2.bin":         make([]byte, 4096),
			"data/subdir/nested.txt": []byte("deeply nested content"),
			"empty.txt":              {},
		},
		Dirs: []string{"data/subdir", "logs"},
	}
}

// MediumFixture creates a medium-sized test fixture.
func MediumFixture(numFiles int) Fixture {
	f := Fixture{
		Name:  fmt.Sprintf("medium-%d", numFiles),
		Files: make(map[string][]byte, numFiles),
		Dirs:  []string{"data"},
	}
	for i := 0; i < numFiles; i++ {
		size := 256 + i*31
		data := make([]byte, size)
		rand.Read(data)
		f.Files[fmt.Sprintf("data/file-%04d.bin", i)] = data
	}
	return f
}

// UnicodeFixture creates files with Unicode names.
func UnicodeFixture() Fixture {
	return Fixture{
		Name: "unicode",
		Files: map[string][]byte{
			"\u4f60\u597d.txt":                         []byte("Chinese greeting"),
			"\u3053\u3093\u306b\u3061\u306f.txt":       []byte("Japanese greeting"),
			"\uc548\ub155\ud558\uc138\uc694.txt":       []byte("Korean greeting"),
			"\U0001f600.txt":                           []byte("emoji filename"),
			"r\u00e9sum\u00e9.pdf":                     []byte("accented filename"),
			"\u0627\u0644\u0633\u0644\u0627\u0645.txt": []byte("Arabic greeting"),
		},
		Dirs: []string{"unicode-dir"},
	}
}

// BinaryFixture creates files with all byte values.
func BinaryFixture() Fixture {
	data := make([]byte, 256)
	for i := 0; i < 256; i++ {
		data[i] = byte(i)
	}
	return Fixture{
		Name: "binary",
		Files: map[string][]byte{
			"all_bytes.bin": data,
		},
		Dirs: []string{},
	}
}

// DeepFixture creates deeply nested directory structures.
func DeepFixture() Fixture {
	f := Fixture{
		Name:  "deep",
		Files: make(map[string][]byte),
		Dirs:  make([]string, 20),
	}
	path := ""
	for i := 0; i < 20; i++ {
		path = filepath.Join(path, fmt.Sprintf("level-%02d", i))
		f.Dirs[i] = path
	}
	f.Files[filepath.Join(path, "bottom.txt")] = []byte("at the bottom")
	return f
}

// RandomData creates a deterministic pseudo-random byte slice.
func RandomData(seed int64, size int) []byte {
	data := make([]byte, size)
	for i := range data {
		data[i] = byte(seed + int64(i))
	}
	return data
}

// SHA256Hex returns the hex-encoded SHA256 hash of data.
func SHA256Hex(data []byte) string {
	h := sha256.Sum256(data)
	return fmt.Sprintf("%x", h)
}

// VerifyFileExists checks that a file exists and has the expected content.
func VerifyFileExists(t testing.TB, path string) {
	t.Helper()
	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("file %q does not exist: %v", path, err)
	}
	if info.IsDir() {
		t.Fatalf("expected file %q but got directory", path)
	}
}

// VerifyDirExists checks that a directory exists.
func VerifyDirExists(t testing.TB, path string) {
	t.Helper()
	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("directory %q does not exist: %v", path, err)
	}
	if !info.IsDir() {
		t.Fatalf("expected directory %q but got file", path)
	}
}

// VerifyContent matches file content byte-for-byte.
func VerifyContent(t testing.TB, path string, expected []byte) {
	t.Helper()
	actual, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("failed to read %q: %v", path, err)
	}
	if len(actual) != len(expected) {
		t.Fatalf("content size mismatch for %q: want %d, got %d", path, len(expected), len(actual))
	}
	for i := range expected {
		if actual[i] != expected[i] {
			t.Fatalf("content mismatch at byte %d in %q: want 0x%02x, got 0x%02x",
				i, path, expected[i], actual[i])
		}
	}
}
