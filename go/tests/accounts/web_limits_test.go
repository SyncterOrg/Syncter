package accounts

import (
	"os"
	"path/filepath"
	"regexp"
	"testing"
)

// The web build gives only its short questions to the storage a time limit. A
// limit on a check, a download or a list makes a large backup unusable: the
// work ends at the limit on every try.
func TestWebBuildLimitsOnlyShortCalls(t *testing.T) {
	files, err := filepath.Glob("../../cmd/wasm/*.go")
	if err != nil || len(files) == 0 {
		t.Fatalf("no web sources: %v", err)
	}
	allowed := map[string]bool{"connectContext": true, "connectFromJSON": true, "repositoryLayoutJSON": true}
	fn := regexp.MustCompile(`(?ms)^func (\w+)\(.*?^}`)
	limit := regexp.MustCompile(`connectContext\(|WithTimeout\(|WithDeadline\(`)
	for _, file := range files {
		src, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range fn.FindAllSubmatch(src, -1) {
			if name := string(m[1]); limit.Match(m[0]) && !allowed[name] {
				t.Errorf("%s: %s ends at a time limit", filepath.Base(file), name)
			}
		}
	}
}
