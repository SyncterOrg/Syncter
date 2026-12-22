package drive

import (
	"bytes"
	"encoding/xml"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// gtkEntry matches the GNOME Files bookmark line this drive wrote: a dav URL
// on loopback whose label is the drive name, whatever that name was. Other
// lines never match.
var gtkEntry = regexp.MustCompile(`^dav://syncter:[^@]*@127\.0\.0\.1:\d+/\S* .+$`)

// gtkBookmarkLine is the GNOME bookmark line for the drive, labelled with its name.
func gtkBookmarkLine(secret string, port int, name string) string {
	return davURL("dav", secret, port, name) + " " + name
}

// editGtkBookmarks adds the drive's line to a GNOME bookmarks file, or removes
// the drive's lines when line is empty. Lines of the drive under any earlier
// name go too. Every other line is kept as it is. A missing file is created
// with the line.
func editGtkBookmarks(path, line string) error {
	data, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	var kept []string
	for _, l := range strings.Split(strings.TrimSuffix(string(data), "\n"), "\n") {
		if l == "" || gtkEntry.MatchString(l) {
			continue
		}
		kept = append(kept, l)
	}
	if line != "" {
		kept = append(kept, line)
	}
	if len(kept) == 0 {
		if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	return writeTextFile(path, strings.Join(kept, "\n")+"\n")
}

// xbelEntry matches one KDE bookmark element with a webdav URL. The match is
// minimal so the next bookmark is never swallowed.
var xbelEntry = regexp.MustCompile(`(?s)[ \t]*<bookmark href="webdav://syncter:[^"]*">.*?</bookmark>\n?`)

// xbelBookmark is the KDE Dolphin place element for the drive, titled with its name.
func xbelBookmark(secret string, port int, name string) string {
	var b bytes.Buffer
	b.WriteString(`  <bookmark href="`)
	xml.EscapeText(&b, []byte(davURL("webdav", secret, port, name)))
	b.WriteString(`"><title>`)
	xml.EscapeText(&b, []byte(name))
	b.WriteString(`</title></bookmark>` + "\n")
	return b.String()
}

// editXbel adds the drive's element to the Dolphin places file, or removes the
// drive's elements when element is empty. Elements of the drive under any
// earlier name go too. Other elements are kept byte for byte. A missing file
// is created as a minimal XBEL document.
func editXbel(path, element string) error {
	data, err := os.ReadFile(path)
	missing := errors.Is(err, os.ErrNotExist)
	if err != nil && !missing {
		return err
	}
	text := string(data)
	if missing {
		text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<xbel version=\"1.0\">\n</xbel>\n"
	}
	// Remove only the drive's own elements: a webdav URL for this loopback
	// server, with the Syncter user.
	var out strings.Builder
	last := 0
	for _, loc := range xbelEntry.FindAllStringIndex(text, -1) {
		if !strings.Contains(text[loc[0]:loc[1]], "@127.0.0.1:") {
			continue
		}
		out.WriteString(text[last:loc[0]])
		last = loc[1]
	}
	out.WriteString(text[last:])
	text = out.String()

	if element != "" {
		end := strings.LastIndex(text, "</xbel>")
		if end < 0 {
			return fmt.Errorf("the Dolphin places file is damaged")
		}
		text = text[:end] + element + text[end:]
	}
	if missing && element == "" {
		return nil
	}
	return writeTextFile(path, text)
}

// writeTextFile writes text, creating the folder, through a temp file so a
// failed write leaves the old file.
func writeTextFile(path, text string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	return writeFileAtomic(path, []byte(text))
}
