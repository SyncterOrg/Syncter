// Package locations maps the Location IDs the Files browser uses to engine
// addresses. The UI holds only IDs and relative paths; rclone remote names,
// absolute repository paths and keys stay inside the engine.
package locations

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/url"
	"regexp"
	"strings"
)

// Kind is the type of a Location.
type Kind string

const (
	KindLocal Kind = "local"
	KindConn  Kind = "conn"
	KindSnap  Kind = "snap"
	KindPair  Kind = "pair"
)

// Error carries a stable code for the app next to the message.
type Error struct {
	Code    string
	Message string
}

func (e *Error) Error() string { return e.Message }

func failf(code, format string, args ...any) *Error {
	return &Error{Code: code, Message: fmt.Sprintf(format, args...)}
}

// ID is a parsed Location ID. Rel is the cleaned path inside the Location,
// "/"-separated, empty for the Location root.
type ID struct {
	Kind     Kind
	Head     string // local place key, connection token, repository token or pair ID
	Snapshot string // snap only: restic snapshot ID (hex)
	Side     string // pair only: "a" or "b"
	Rel      string
}

var snapshotIDPattern = regexp.MustCompile(`^[0-9a-fA-F]{1,64}$`)

// Parse reads a Location ID such as conn:<token>/Photos/2026.jpg. Segments
// are percent-encoded, so a name that contains "/" or "%" survives.
func Parse(raw string) (ID, error) {
	kind, rest, ok := strings.Cut(raw, ":")
	if !ok {
		return ID{}, failf("INVALID_LOCATION", "location ID needs a kind, for example local:home")
	}
	id := ID{Kind: Kind(kind)}
	switch id.Kind {
	case KindLocal, KindConn, KindSnap, KindPair:
	default:
		return ID{}, failf("INVALID_LOCATION", "unknown location kind %q", kind)
	}

	segs := strings.Split(rest, "/")
	head, err := decodeName(segs[0])
	if err != nil {
		return ID{}, err
	}
	if head == "" {
		return ID{}, failf("INVALID_LOCATION", "location ID %q has no id", kind+":")
	}
	id.Head = head
	segs = segs[1:]

	switch id.Kind {
	case KindSnap:
		if len(segs) == 0 {
			return ID{}, failf("INVALID_LOCATION", "snap: needs a snapshot ID after the repository")
		}
		snap, err := decodeName(segs[0])
		if err != nil {
			return ID{}, err
		}
		if !snapshotIDPattern.MatchString(snap) {
			return ID{}, failf("INVALID_LOCATION", "snapshot ID must be 1 to 64 hex characters")
		}
		id.Snapshot = snap
		segs = segs[1:]
	case KindPair:
		if len(segs) == 0 {
			return ID{}, failf("INVALID_LOCATION", "pair: needs a side, a or b, after the pair ID")
		}
		side, err := decodeName(segs[0])
		if err != nil {
			return ID{}, err
		}
		if side != "a" && side != "b" {
			return ID{}, failf("INVALID_LOCATION", "pair side must be a or b")
		}
		id.Side = side
		segs = segs[1:]
	}

	rel, err := cleanRel(segs)
	if err != nil {
		return ID{}, err
	}
	id.Rel = rel
	return id, nil
}

// Format returns the canonical text of id.
func (id ID) Format() string {
	var b strings.Builder
	b.WriteString(string(id.Kind))
	b.WriteString(":")
	b.WriteString(url.PathEscape(id.Head))
	if id.Kind == KindSnap {
		b.WriteString("/")
		b.WriteString(id.Snapshot)
	}
	if id.Kind == KindPair {
		b.WriteString("/")
		b.WriteString(id.Side)
	}
	if id.Rel != "" {
		for _, seg := range strings.Split(id.Rel, "/") {
			b.WriteString("/")
			b.WriteString(url.PathEscape(seg))
		}
	}
	return b.String()
}

// WithRel returns id moved to rel (already cleaned).
func (id ID) WithRel(rel string) ID {
	id.Rel = rel
	return id
}

// decodeName unescapes one segment of a Location ID. Names cannot hold a
// separator or NUL, so those fail here.
func decodeName(seg string) (string, error) {
	v, err := url.PathUnescape(seg)
	if err != nil {
		return "", failf("INVALID_LOCATION", "bad escape in location ID")
	}
	if strings.ContainsAny(v, "/\\\x00") {
		return "", failf("INVALID_LOCATION", "location ID segment holds a separator")
	}
	return v, nil
}

// cleanRel decodes and cleans the path segments of an ID. ".." is an escape
// attempt and fails, even when it arrives percent-encoded.
func cleanRel(segs []string) (string, error) {
	var kept []string
	for _, seg := range segs {
		name, err := decodeName(seg)
		if err != nil {
			return "", err
		}
		switch name {
		case "", ".":
			continue
		case "..":
			return "", failf("PATH_ESCAPE", "path may not leave its location")
		}
		kept = append(kept, name)
	}
	return strings.Join(kept, "/"), nil
}

// JoinRel appends a name to a cleaned relative path.
func JoinRel(rel, name string) string {
	if rel == "" {
		return name
	}
	return rel + "/" + name
}

// ConnectionToken is the opaque ID of a connection, derived from its rclone
// remote name so the name itself never crosses the engine boundary.
func ConnectionToken(remote string) string {
	return token("conn\x00" + remote)
}

// RepositoryToken is the opaque ID of a connected repository.
func RepositoryToken(remote, path string) string {
	return token("repo\x00" + remote + "\x00" + path)
}

func token(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:8])
}
