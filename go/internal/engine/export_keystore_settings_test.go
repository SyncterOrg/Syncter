//go:build !js

package engine

import (
	"reflect"
	"testing"
)

// The app writes the settings of a backup with its exclude rules as an object. They
// come back as they were sent, and so do the forms other writers use.
func TestBackupSettingsKeepTheExcludeRulesAsSent(t *testing.T) {
	statusTestVault(t)
	const rest = `"name":"Docs","connection":"","workspaceId":"","path":"/backups/docs","sourceFolders":["/home/me/Docs"],` +
		`"schedule":{"trigger":"scheduled","cronExpression":"0 9 * * *"},"retention":{"keepLast":10,"keepDaily":7},` +
		`"storageType":"local","storageName":"local"`
	for name, rules := range map[string]string{
		"app":     `,"excludeRules":{"entries":[{"kind":"path","value":"/home/me/Docs/a & b"},{"kind":"pattern","value":"*.<tmp>"}],"follow_gitignore":true,"follow_stignore":null}`,
		"list":    `,"excludeRules":["*.tmp"]`,
		"null":    `,"excludeRules":null`,
		"missing": ``,
	} {
		sent := `{` + rest + rules + `}`
		if out := KeyStoreBackupSettingsPut(`{"backupId":"backup-` + name + `","settings":` + sent + `}`); !envelopeOK(out) {
			t.Fatalf("%s: settings put: %s", name, out)
		}
		data, _ := keyTestEnvelope(t, KeyStoreBackupSettingsGet(`{"backupId":"backup-`+name+`"}`))["data"].(map[string]any)
		got, _ := data["settings"].(map[string]any)
		want := keyTestEnvelope(t, sent)
		for _, field := range []string{"excludeRules", "schedule", "retention", "sourceFolders", "path", "name"} {
			if !reflect.DeepEqual(got[field], want[field]) {
				t.Errorf("%s: %s = %v, want %v", name, field, got[field], want[field])
			}
		}
	}
}
