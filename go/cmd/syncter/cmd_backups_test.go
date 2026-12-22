package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

const backupsListData = `{"backups":[
 {"id":"repo-other","name":"Photos","ownerDeviceId":"d2","ownerDeviceName":"Work laptop","storage":"","lastStatus":{"at":1766200000000,"size":10,"result":"ok"},"thisDevice":false,"workspaceId":""},
 {"id":"repo-mine","name":"Docs","ownerDeviceId":"d1","ownerDeviceName":"","storage":"conn-1","lastStatus":null,"thisDevice":true,"workspaceId":""}
]}`

// The table lists this device's backups first, then the other devices' under
// their own heading.
func TestBackupsTableGroupsThisDeviceFirst(t *testing.T) {
	var out bytes.Buffer
	if err := renderBackups(&out, json.RawMessage(backupsListData), false); err != nil {
		t.Fatal(err)
	}
	text := out.String()
	mine := strings.Index(text, "This device")
	others := strings.Index(text, "On other devices")
	if mine < 0 || others < 0 || mine > others {
		t.Fatalf("headings out of order:\n%s", text)
	}
	if !strings.Contains(text[mine:others], "Docs") || strings.Contains(text[mine:others], "Photos") {
		t.Fatalf("this device section wrong:\n%s", text)
	}
	if !strings.Contains(text[others:], "Photos") || !strings.Contains(text[others:], "Work laptop") {
		t.Fatalf("other device section wrong:\n%s", text)
	}
	if !strings.Contains(text, "never") {
		t.Fatalf("a backup without a run should say never:\n%s", text)
	}
}

// --json prints the export's data, with the same backups.
func TestBackupsJSONPrintsExportData(t *testing.T) {
	var out bytes.Buffer
	if err := renderBackups(&out, json.RawMessage(backupsListData), true); err != nil {
		t.Fatal(err)
	}
	var got struct {
		Backups []map[string]any `json:"backups"`
	}
	if err := json.Unmarshal(out.Bytes(), &got); err != nil {
		t.Fatalf("json output: %v\n%s", err, out.String())
	}
	if len(got.Backups) != 2 || got.Backups[0]["ownerDeviceName"] != "Work laptop" {
		t.Fatalf("json backups = %v, want the export's rows in order", got.Backups)
	}
}

func TestBackupsEmptyList(t *testing.T) {
	var out bytes.Buffer
	if err := renderBackups(&out, json.RawMessage(`{"backups":[]}`), false); err != nil {
		t.Fatal(err)
	}
	if strings.TrimSpace(out.String()) != "No backups in your account." {
		t.Fatalf("empty list output = %q", out.String())
	}
}
