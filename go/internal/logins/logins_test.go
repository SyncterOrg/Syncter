package logins

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	_ "github.com/rclone/rclone/backend/webdav"
	"github.com/rclone/rclone/fs/config/obscure"
)

func TestSectionHidesATypedPasswordOnce(t *testing.T) {
	// Letters and digits of this length also read as rclone's hidden form.
	const typed = "Zk4vT9sQ2mLx8RbN1cWd7HpY"
	login := map[string]string{
		"type": "webdav", "url": "https://files.example.invalid", "pass": typed,
		keystore.LoginRemoteName: "dav", HostKey: "line",
	}
	section, err := Section(login)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := obscure.Reveal(section["pass"]); err != nil || got != typed {
		t.Errorf("rclone reads the password as %q, %v", got, err)
	}
	if len(section) != 3 || section["url"] != login["url"] {
		t.Errorf("section = %v", section)
	}
	if login["pass"] != typed {
		t.Error("the stored login was changed")
	}
	if _, err := Section(map[string]string{"type": "nothing"}); err == nil {
		t.Error("an unknown storage type was accepted")
	}
}

func TestSame(t *testing.T) {
	a := map[string]string{"type": "webdav", "url": "https://Files.example.invalid/", "user": "u", "pass": "one"}
	b := map[string]string{"type": "webdav", "url": "https://files.example.invalid", "user": "u", "pass": "two"}
	if !Same(a, b) {
		t.Error("a new password made it another login")
	}
	b["user"] = "somebody else"
	if Same(a, b) {
		t.Error("two people have the same login")
	}
}
