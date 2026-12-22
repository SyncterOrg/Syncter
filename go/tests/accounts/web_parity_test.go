package accounts

import (
	"go/ast"
	"go/parser"
	"go/token"
	"path/filepath"
	"reflect"
	"sort"
	"strconv"
	"strings"
	"testing"
)

// webNoTwin lists the desktop exports the web build does not have, with the
// reason. Every other desktop export must have a web twin.
var webNoTwin = map[string]string{
	"AccountTeamSync": "scheduler call in Go with no JSON input or output; the web build runs accountPass on its own schedule",
}

// webKeyDiff lists the field names a web twin does not share with its desktop
// export. The test fails when the actual difference is not exactly this list, so
// a new difference has to be written down here.
type webKeyDiff struct {
	inMissing, inExtra, outMissing, outExtra []string
	reason                                   string
}

var webDocumentedDiffs = map[string]webKeyDiff{
	"AccountOpenVault": {
		inMissing: []string{"vaultPath", "vaultKeyB64"}, outMissing: []string{"opened"},
		reason: "the web build has no vault file or vault key; the twin answers vault_not_open",
	},
	"AccountSignIn": {
		inExtra: []string{"deviceId"},
		reason:  "a browser signs in every session and names its last device entry, which the new one replaces; other devices stay signed in",
	},
}

// desktopAccountExports reads the desktop account exports from the engine's
// export_account*.go files: each Account* function, with its body.
func desktopAccountExports(t *testing.T) map[string]*ast.FuncDecl {
	t.Helper()
	files, err := filepath.Glob(filepath.Join("..", "..", "internal", "engine", "export_account*.go"))
	if err != nil || len(files) == 0 {
		t.Fatalf("no engine account export files found: %v", err)
	}
	out := map[string]*ast.FuncDecl{}
	for _, path := range files {
		if strings.HasSuffix(path, "_test.go") {
			continue
		}
		f := parseGo(t, path)
		for _, d := range f.Decls {
			fn, ok := d.(*ast.FuncDecl)
			if !ok || fn.Recv != nil || !strings.HasPrefix(fn.Name.Name, "Account") || fn.Body == nil {
				continue
			}
			out[fn.Name.Name] = fn
		}
	}
	return out
}

// webTwins reads the web build's account dispatch: each case clause that names
// an account method, with its body.
func webTwins(t *testing.T) map[string]*ast.CaseClause {
	t.Helper()
	files, err := filepath.Glob(filepath.Join("..", "..", "cmd", "wasm", "account*.go"))
	if err != nil || len(files) == 0 {
		t.Fatalf("no web account files found: %v", err)
	}
	out := map[string]*ast.CaseClause{}
	for _, path := range files {
		f := parseGo(t, path)
		ast.Inspect(f, func(n ast.Node) bool {
			cc, ok := n.(*ast.CaseClause)
			if !ok {
				return true
			}
			for _, e := range cc.List {
				lit, ok := e.(*ast.BasicLit)
				if !ok || lit.Kind != token.STRING {
					continue
				}
				name, err := strconv.Unquote(lit.Value)
				if err == nil && strings.HasPrefix(name, "account") {
					out[name] = cc
				}
			}
			return true
		})
	}
	return out
}

func parseGo(t *testing.T, path string) *ast.File {
	t.Helper()
	f, err := parser.ParseFile(token.NewFileSet(), path, nil, parser.ParseComments)
	if err != nil {
		t.Fatalf("parse %s: %v", path, err)
	}
	return f
}

// jsonKeys returns the json names of every struct field in node (the input
// struct) and the string keys of every map literal in node (the output map).
func jsonKeys(node ast.Node) (inputs, outputs map[string]bool) {
	inputs, outputs = map[string]bool{}, map[string]bool{}
	ast.Inspect(node, func(n ast.Node) bool {
		switch x := n.(type) {
		case *ast.StructType:
			for _, field := range x.Fields.List {
				if field.Tag == nil {
					continue
				}
				raw, err := strconv.Unquote(field.Tag.Value)
				if err != nil {
					continue
				}
				if name := strings.Split(reflect.StructTag(raw).Get("json"), ",")[0]; name != "" && name != "-" {
					inputs[name] = true
				}
			}
		case *ast.CompositeLit:
			if _, ok := x.Type.(*ast.MapType); !ok {
				return true
			}
			for _, elt := range x.Elts {
				kv, ok := elt.(*ast.KeyValueExpr)
				if !ok {
					continue
				}
				if lit, ok := kv.Key.(*ast.BasicLit); ok && lit.Kind == token.STRING {
					if key, err := strconv.Unquote(lit.Value); err == nil {
						outputs[key] = true
					}
				}
			}
		}
		return true
	})
	return inputs, outputs
}

// lowerFirst makes a desktop export's name the web method name.
func lowerFirst(name string) string {
	return strings.ToLower(name[:1]) + name[1:]
}

// setDiff returns the names in a that are not in b, sorted.
func setDiff(a, b map[string]bool) []string {
	out := []string{}
	for k := range a {
		if !b[k] {
			out = append(out, k)
		}
	}
	sort.Strings(out)
	return out
}

func sameList(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	x := append([]string(nil), a...)
	y := append([]string(nil), b...)
	sort.Strings(x)
	sort.Strings(y)
	return reflect.DeepEqual(x, y)
}

// TestWebTwinForEveryDesktopExport fails when a desktop account export has no
// web twin and is not on webNoTwin, or when the web build names a method the
// desktop does not have.
func TestWebTwinForEveryDesktopExport(t *testing.T) {
	desktop := desktopAccountExports(t)
	web := webTwins(t)
	if len(desktop) == 0 {
		t.Fatal("found no desktop account exports")
	}
	for name := range desktop {
		method := lowerFirst(name)
		if _, ok := web[method]; ok {
			continue
		}
		if _, documented := webNoTwin[name]; !documented {
			t.Errorf("desktop export %s has no web twin %q and is not on webNoTwin", name, method)
		}
	}
	known := map[string]bool{}
	for name := range desktop {
		known[lowerFirst(name)] = true
	}
	for method := range web {
		if !known[method] {
			t.Errorf("web method %q has no desktop export", method)
		}
	}
}

// TestWebFieldNamesMatchDesktop compares the input and output field names of
// each twin with its desktop export. Struct outputs share one Go type on both
// sides, so the check covers the input tags and the output map keys.
func TestWebFieldNamesMatchDesktop(t *testing.T) {
	desktop := desktopAccountExports(t)
	web := webTwins(t)
	for name, fn := range desktop {
		cc, ok := web[lowerFirst(name)]
		if !ok {
			continue
		}
		dIn, dOut := jsonKeys(fn.Body)
		wIn, wOut := jsonKeys(&ast.BlockStmt{List: cc.Body})
		diff := webDocumentedDiffs[name]
		check := func(side string, got, want []string) {
			if !sameList(got, want) {
				t.Errorf("%s %s field names differ: got %v, documented %v", name, side, got, want)
			}
		}
		check("input missing in web", setDiff(dIn, wIn), diff.inMissing)
		check("input extra in web", setDiff(wIn, dIn), diff.inExtra)
		check("output missing in web", setDiff(dOut, wOut), diff.outMissing)
		check("output extra in web", setDiff(wOut, dOut), diff.outExtra)
	}
	for name, diff := range webDocumentedDiffs {
		if _, ok := desktop[name]; !ok {
			t.Errorf("webDocumentedDiffs names %s, which is not a desktop export", name)
		}
		if diff.reason == "" {
			t.Errorf("webDocumentedDiffs[%s] has no reason", name)
		}
	}
}
