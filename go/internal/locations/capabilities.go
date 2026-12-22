package locations

// Caps says what a Location allows. The app shows only the actions that are
// set here; the engine checks them again on every call.
type Caps struct {
	Read          bool `json:"read"`
	Write         bool `json:"write"`
	Rename        bool `json:"rename"`
	Move          bool `json:"move"`
	Delete        bool `json:"delete"`
	DeleteForever bool `json:"delete_forever"`
	ServerCopy    bool `json:"server_copy"`
	SystemTrash   bool `json:"system_trash"`
	OwnTrash      bool `json:"own_trash"`
	Versioning    bool `json:"versioning"`
	PublicLink    bool `json:"public_link"`
	NeedsNetwork  bool `json:"needs_network"`
}

// Action is one thing a person does to a Location.
type Action string

const (
	ActionRead   Action = "read"
	ActionWrite  Action = "write"
	ActionRename Action = "rename"
	ActionMove   Action = "move"
	ActionDelete Action = "delete"
	ActionShare  Action = "share"
)

// CapabilitiesOf returns the capability row of a resolved Location.
func CapabilitiesOf(r Resolved) Caps {
	var c Caps
	switch {
	case r.ID.Kind == KindSnap:
		// Backups are read-only: restore is the only way out.
		c = Caps{Read: true, NeedsNetwork: r.Remote != "local"}
	case r.Remote == "local":
		c = Caps{Read: true, Write: true, Rename: true, Move: true, Delete: true, SystemTrash: true}
	default:
		c = remoteCaps(r.Backend)
	}
	c.DeleteForever = c.Delete && !c.SystemTrash && !c.OwnTrash && !c.Versioning
	return c
}

// remoteCaps is the table for connections, by rclone backend type. An
// unlisted type is read-only until someone checks what it can do.
func remoteCaps(backend string) Caps {
	full := Caps{Read: true, Write: true, Rename: true, Move: true, Delete: true, NeedsNetwork: true}
	switch backend {
	case "s3":
		full.ServerCopy, full.PublicLink = true, true
	case "b2":
		full.ServerCopy, full.PublicLink, full.Versioning = true, true, true
	case "drive", "onedrive", "dropbox":
		full.ServerCopy, full.PublicLink, full.OwnTrash, full.Versioning = true, true, true, true
	case "sftp", "smb", "ftp", "webdav":
		// No server-side copy and no trash: a delete is permanent.
	default:
		return Caps{Read: true, NeedsNetwork: true}
	}
	return full
}

// PolicyHook checks workspace policy on top of the capability row. Until
// workspaces exist, every action the row allows is allowed.
var PolicyHook = func(action Action, r Resolved) error { return nil }

// Check returns nil when the Location allows action and policy allows it too.
func Check(action Action, r Resolved) error {
	c := CapabilitiesOf(r)
	allowed := false
	switch action {
	case ActionRead:
		allowed = c.Read
	case ActionWrite:
		allowed = c.Write
	case ActionRename:
		allowed = c.Rename
	case ActionMove:
		allowed = c.Move
	case ActionDelete:
		allowed = c.Delete
	case ActionShare:
		allowed = c.PublicLink
	default:
		return failf("INVALID_INPUT", "unknown action %q", action)
	}
	if !allowed {
		return failf("CAPABILITY_DENIED", "this location does not allow %s", action)
	}
	return PolicyHook(action, r)
}
