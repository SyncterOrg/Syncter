package drive

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// Preference keys in app_preferences.
const (
	PrefEnabled = "drive.enabled"
	PrefPort    = "drive.port"
	// PrefStopped changes each time the drive is turned off. A process that
	// serves sees from it that the secret is a new one.
	PrefStopped = "drive.stopped"
)

// followEvery is how often the process that serves reads the preference, which
// another process may have changed.
const followEvery = 10 * time.Second

// DriveUser is the Basic auth user name. The secret is the password.
const DriveUser = "syncter"

// Options wire the drive to the engine. Every field is required except List
// on a build that never reads backups.
type Options struct {
	DataDir string
	// Open returns a writable handle on the app database. The drive closes it
	// after each use.
	Open func() (*store.Store, error)
	// Key returns the password of a repository by its ID, when it is known.
	Key   func(repoID string) (string, bool)
	Files Files
	// Catalog overrides the database catalog; tests use it. Nil reads the app
	// database and the vault.
	Catalog Catalog
	// List reads one repository's snapshots with its password. unreadable
	// counts the snapshots that it had to leave out.
	List    func(ctx context.Context, repo store.Repository, password string) (snaps []Snapshot, unreadable int, err error)
	Secrets Secrets
	// WorkspaceBackup reports whether a backup belongs to a workspace. The
	// drive does not list those until it checks restore approval itself.
	WorkspaceBackup func(backupID string) bool
}

// Status is what the app shows about the drive. It never holds the secret.
type Status struct {
	Enabled     bool   `json:"enabled"`
	Name        string `json:"name"`
	Serving     bool   `json:"serving"`
	Address     string `json:"address,omitempty"`
	Port        int    `json:"port"`
	PortChanged bool   `json:"port_changed"`
	Waiting     bool   `json:"waiting"`
	LastError   string `json:"last_error,omitempty"`
	// UnreadableCount is how many backup versions the drive does not show,
	// because they cannot be read. It covers the backups opened so far.
	UnreadableCount int `json:"unreadable_count"`
}

// Drive runs the WebDAV server while the scheduler lock is held by this
// process. Start and Stop change the preference; the lease decides whether the
// server runs here.
type Drive struct {
	opts  Options
	files Files
	cat   Catalog

	// serveMu makes start and stop of the server one step at a time, so two
	// callers never both listen.
	serveMu     sync.Mutex
	mu          sync.Mutex
	lease       bool
	followEvery time.Duration
	followStop  chan struct{} // closed when the lease ends
	served      setting       // what the server was started with
	srv         *http.Server
	ln          net.Listener
	port        int
	portChanged bool
	lastErr     string
	secret      string // held in memory while serving; never returned
	// names are the first path segments the server accepts besides the root:
	// the drive name, and the name of the last mount until the next mount.
	names []string
	// snaps keeps each backup's snapshot list for a few seconds.
	snaps map[string]snapshotList
	// unreadable counts, by backup ID, the versions left out of its list.
	unreadable map[string]int
	// mountOS is the desktop side of Mount and Stop; tests replace it.
	mountOS mountFuncs
}

// mountFuncs are the platform's mount steps. dataDir holds the mount record.
type mountFuncs struct {
	mount   func(dataDir, secret string, port int, name string) (MountResult, error)
	unmount func(dataDir string) error
	// mounted returns the mount a record describes when the desktop still has it.
	// It reports false where mounting again gives the same mount.
	mounted func(st mountState, port int) (MountResult, bool)
}

// New returns a drive with the given wiring. Nothing runs until Start or a
// lease.
func New(opts Options) *Drive {
	d := &Drive{opts: opts, files: opts.Files, followEvery: followEvery}
	d.cat = opts.Catalog
	if d.cat == nil {
		d.cat = &storeCatalog{d: d}
	}
	d.mountOS = mountFuncs{mount: mountDrive, unmount: unmountDrive, mounted: mountedDrive}
	return d
}

// withStore runs fn with a database handle and closes it afterwards.
func (d *Drive) withStore(fn func(st *store.Store) error) error {
	st, err := d.opts.Open()
	if err != nil {
		return err
	}
	defer st.Close()
	return fn(st)
}

// enabled reads the preference.
func (d *Drive) enabled(st *store.Store) bool {
	v, err := st.Preference(PrefEnabled)
	return err == nil && v == "true"
}

// setting is the saved on or off, and the last time the drive was turned off.
type setting struct {
	enabled bool
	stopped string
}

// readSetting reads the setting. An error means unknown, not off.
func (d *Drive) readSetting() (setting, error) {
	var out setting
	err := d.withStore(func(st *store.Store) error {
		v, err := st.Preference(PrefEnabled)
		if err != nil && !errors.Is(err, store.ErrNotFound) {
			return err
		}
		out.enabled = v == "true"
		out.stopped, err = st.Preference(PrefStopped)
		if err != nil && !errors.Is(err, store.ErrNotFound) {
			return err
		}
		return nil
	})
	return out, err
}

// savedPort reads the preference, 0 when none is saved.
func savedPort(st *store.Store) int {
	v, err := st.Preference(PrefPort)
	if err != nil {
		return 0
	}
	n, err := strconv.Atoi(v)
	if err != nil || n <= 0 || n > 65535 {
		return 0
	}
	return n
}

// Status reports the drive now.
func (d *Drive) Status() (Status, error) {
	var out Status
	err := d.withStore(func(st *store.Store) error {
		out.Enabled = d.enabled(st)
		return nil
	})
	if err != nil {
		return Status{}, err
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	out.Serving = d.srv != nil
	out.Port = d.port
	out.PortChanged = d.portChanged
	out.LastError = d.lastErr
	for _, n := range d.unreadable {
		out.UnreadableCount += n
	}
	if out.Port == 0 {
		_ = d.withStore(func(st *store.Store) error {
			out.Port = savedPort(st)
			return nil
		})
	}
	out.Name, _ = d.Name()
	out.Waiting = out.Enabled && !out.Serving
	if out.Enabled && out.Port > 0 {
		out.Address = fmt.Sprintf("http://127.0.0.1:%d/", out.Port)
	}
	return out, nil
}

// Start turns the drive on. It makes a secret when none is stored, and serves
// when this process holds the lease.
func (d *Drive) Start() (Status, error) {
	err := d.withStore(func(st *store.Store) error {
		if st.ReadOnly {
			return errors.New("the database is read-only")
		}
		return nil
	})
	if err != nil {
		return Status{}, &Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	// The secret first: a process that serves makes its own when it reads "on"
	// and finds none.
	if _, ok, err := d.opts.Secrets.Load(); err != nil {
		return Status{}, &Error{Code: "SECRET_UNAVAILABLE", Message: "the drive secret could not be read"}
	} else if !ok {
		if _, err := d.newSecret(); err != nil {
			return Status{}, err
		}
	}
	err = d.withStore(func(st *store.Store) error { return st.SetPreference(PrefEnabled, "true") })
	if err != nil {
		return Status{}, &Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	d.mu.Lock()
	lease := d.lease
	d.mu.Unlock()
	if lease {
		if err := d.serve(); err != nil {
			d.setErr(err)
			return d.statusOrEmpty(), err
		}
	}
	return d.statusOrEmpty(), nil
}

// Stop turns the drive off: it stops serving, deletes the secret and removes
// the mount entries it made.
func (d *Drive) Stop() (Status, error) {
	err := d.withStore(func(st *store.Store) error {
		if st.ReadOnly {
			return errors.New("the database is read-only")
		}
		if err := st.SetPreference(PrefStopped, strconv.FormatInt(time.Now().UnixNano(), 10)); err != nil {
			return err
		}
		return st.SetPreference(PrefEnabled, "false")
	})
	if err != nil {
		return Status{}, &Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	// The desktop asks the server while it unmounts, so the server stops after that.
	if err := d.mountOS.unmount(d.opts.DataDir); err != nil {
		d.setErr(err)
	} else if err := removeMountState(d.opts.DataDir); err != nil {
		d.setErr(err)
	}
	d.stopServing()
	if err := d.opts.Secrets.Delete(); err != nil {
		return Status{}, &Error{Code: "SECRET_UNAVAILABLE", Message: "the drive secret could not be removed"}
	}
	d.mu.Lock()
	d.portChanged = false
	d.mu.Unlock()
	return d.statusOrEmpty(), nil
}

// SetLease records whether this process holds the scheduler lock. With the
// lease and the drive on, the server runs; without it, the server stops. While
// the lease is held, the server follows a change that another process makes.
func (d *Drive) SetLease(held bool) {
	d.mu.Lock()
	d.lease = held
	if held && d.followStop == nil {
		d.followStop = make(chan struct{})
		go d.follow(d.followStop)
	} else if !held && d.followStop != nil {
		close(d.followStop)
		d.followStop = nil
	}
	d.mu.Unlock()
	if !held {
		d.stopServing()
		return
	}
	if now, err := d.readSetting(); err == nil {
		d.apply(now)
	}
}

// follow applies each change of the setting until stop closes. An unchanged
// setting does nothing, so a start that failed does not ask the key store again
// and again.
func (d *Drive) follow(stop <-chan struct{}) {
	tick := time.NewTicker(d.followEvery)
	defer tick.Stop()
	var last setting
	known := false
	for {
		select {
		case <-stop:
			return
		case <-tick.C:
		}
		now, err := d.readSetting()
		if err != nil || known && now == last {
			continue
		}
		last, known = now, true
		d.apply(now)
	}
}

// apply makes the server match the setting. A drive that was off since the
// server started has a new secret, so the server starts again.
func (d *Drive) apply(now setting) {
	d.mu.Lock()
	outdated := d.srv != nil && d.served.stopped != now.stopped
	d.mu.Unlock()
	if !now.enabled || outdated {
		d.stopServing()
	}
	if !now.enabled {
		return
	}
	if err := d.serve(); err != nil {
		d.setErr(err)
	}
}

func (d *Drive) statusOrEmpty() Status {
	s, err := d.Status()
	if err != nil {
		return Status{LastError: err.Error()}
	}
	return s
}

func (d *Drive) setErr(err error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if err == nil {
		d.lastErr = ""
		return
	}
	d.lastErr = err.Error()
}

// newSecret makes a secret, stores it and returns it.
func (d *Drive) newSecret() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", &Error{Code: "SECRET_UNAVAILABLE", Message: "no randomness for the drive secret"}
	}
	secret := hex.EncodeToString(buf)
	if err := d.opts.Secrets.Save(secret); err != nil {
		return "", &Error{Code: "SECRET_UNAVAILABLE", Message: "the drive secret could not be saved"}
	}
	return secret, nil
}

// serve starts the server on the saved port, or a new free one when the saved
// port is taken, and saves the port it ends on.
func (d *Drive) serve() error {
	d.serveMu.Lock()
	defer d.serveMu.Unlock()
	d.mu.Lock()
	running, lease := d.srv != nil, d.lease
	d.mu.Unlock()
	if running || !lease {
		return nil
	}
	// Read before the secret, so a change in between is seen at the next look.
	now, err := d.readSetting()
	if err != nil {
		return &Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	if !now.enabled {
		return nil
	}
	secret, ok, err := d.opts.Secrets.Load()
	if err != nil {
		return &Error{Code: "SECRET_UNAVAILABLE", Message: "the drive secret could not be read"}
	}
	if !ok || secret == "" {
		// The value just saved, not a second read: an empty secret lets everyone in.
		if secret, err = d.newSecret(); err != nil {
			return err
		}
	}

	var want int
	_ = d.withStore(func(st *store.Store) error {
		want = savedPort(st)
		return nil
	})
	ln, changed, err := listenLoopback(want)
	if err != nil {
		return &Error{Code: "PORT_UNAVAILABLE", Message: "no free loopback port for the drive"}
	}
	port := ln.Addr().(*net.TCPAddr).Port
	if changed || want == 0 {
		if err := d.withStore(func(st *store.Store) error {
			return st.SetPreference(PrefPort, strconv.Itoa(port))
		}); err != nil {
			ln.Close()
			return &Error{Code: "STORE_ERROR", Message: err.Error()}
		}
	}

	srv := &http.Server{
		Handler:           authorize(secret, d.servedNames, fileHandler(d)),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       2 * time.Minute,
	}
	d.refreshNames()
	d.mu.Lock()
	d.srv, d.ln = srv, ln
	d.served = now
	d.port = port
	d.portChanged = changed && want != 0
	d.secret = secret
	d.lastErr = ""
	d.mu.Unlock()
	go func() { _ = srv.Serve(ln) }()
	return nil
}

// refreshNames sets the folder names the server accepts. It takes the drive
// name, and the name of the last mount while that mount is still the one the
// desktop has, so a rename does not break the mount until the next Mount.
func (d *Drive) refreshNames() {
	name, err := d.Name()
	if err != nil {
		return
	}
	names := []string{name}
	if st, ok, err := loadMountState(d.opts.DataDir); err == nil && ok && st.Name != "" && st.Name != name {
		names = append(names, st.Name)
	}
	d.mu.Lock()
	d.names = names
	d.mu.Unlock()
}

// servedNames returns the folder names the server accepts.
func (d *Drive) servedNames() []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	return append([]string(nil), d.names...)
}

// listenLoopback listens on the wanted port; when it is taken or unset, on a
// free port. changed reports a port other than the wanted one.
func listenLoopback(want int) (net.Listener, bool, error) {
	if want > 0 {
		if ln, err := net.Listen("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(want))); err == nil {
			return ln, false, nil
		}
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, false, err
	}
	return ln, true, nil
}

// stopServing closes the server and forgets the secret held in memory.
func (d *Drive) stopServing() {
	d.serveMu.Lock()
	defer d.serveMu.Unlock()
	d.mu.Lock()
	srv, ln := d.srv, d.ln
	d.srv, d.ln = nil, nil
	d.secret = ""
	d.mu.Unlock()
	if srv != nil {
		_ = srv.Close()
		// The server closes the port only once Serve has started. The next
		// start needs the same port, or the mount on the desktop breaks.
		_ = ln.Close()
	}
}

// Serving reports whether this process runs the server.
func (d *Drive) Serving() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.srv != nil
}

// Mount adds the drive to the desktop: the Finder mount on macOS, the mapped
// drive letter on Windows, the sidebar bookmarks on Linux.
func (d *Drive) Mount() (MountResult, error) {
	d.mu.Lock()
	secret := d.secret
	port := d.port
	serving := d.srv != nil
	d.mu.Unlock()
	if !serving {
		status, err := d.Status()
		if err != nil {
			return MountResult{}, err
		}
		if !status.Enabled {
			return MountResult{}, &Error{Code: "DRIVE_OFF", Message: "turn the drive on first"}
		}
		return MountResult{}, &Error{Code: "DRIVE_NOT_SERVING", Message: "the drive is not running in this app"}
	}
	name, err := d.Name()
	if err != nil {
		return MountResult{}, &Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	prev, hadPrev, err := loadMountState(d.opts.DataDir)
	if err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the mount record could not be read"}
	}
	key := mountKey(secret, port, name)
	if hadPrev && prev.Key == key {
		if res, ok := d.mountOS.mounted(prev, port); ok {
			return res, nil
		}
	}
	// A mount at an earlier address goes first. If it cannot be removed, the
	// new mount still goes on; the failure is reported in last_error.
	if hadPrev && prev.Key != key {
		if err := d.mountOS.unmount(d.opts.DataDir); err != nil {
			d.setErr(err)
		}
	}
	res, err := d.mountOS.mount(d.opts.DataDir, secret, port, name)
	if err != nil {
		return MountResult{}, err
	}
	if err := saveMountState(d.opts.DataDir, mountState{Name: name, Key: key, DriveLetter: res.DriveLetter, MountPoint: res.MountPoint}); err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the mount could not be recorded"}
	}
	d.refreshNames()
	return res, nil
}

// authorize admits a request that carries the secret as the Basic password
// or as the first path segment. The path form lets Windows WebClient map the
// drive, because its default setting does not send Basic over plain HTTP.
// Loopback host names only: this blocks DNS rebinding.
//
// The secret segment and a leading drive-name folder (/<name>/) are the prefix
// of the request: the root and the named folder address the same tree, and the
// answers repeat the prefix. names gives the accepted names when a request
// arrives.
func authorize(secret string, names func() []string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !loopbackHost(r.Host) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		accepted := names()
		strip := func(p string) string {
			if rest, ok := stripSecretPath(p, secret); ok {
				p = rest
			}
			return stripNamePath(p, accepted)
		}
		if _, pass, ok := r.BasicAuth(); !ok || !secretMatches(pass, secret) {
			if _, ok := stripSecretPath(r.URL.Path, secret); !ok {
				w.Header().Set("WWW-Authenticate", `Basic realm="Syncter", charset="UTF-8"`)
				http.Error(w, "unauthorized", http.StatusUnauthorized)
				return
			}
		}
		rest := strip(r.URL.Path)
		prefix := strings.TrimSuffix(strings.TrimSuffix(r.URL.Path, rest), "/")
		if !strings.HasPrefix(r.URL.Path, "/") {
			prefix = "" // OPTIONS *
		}
		r.URL.Path, r.URL.RawPath = prefix+rest, ""
		if dest := r.Header.Get("Destination"); dest != "" {
			r.Header.Set("Destination", rewriteDestination(dest, func(p string) string { return prefix + strip(p) }))
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), prefixKey{}, prefix)))
	})
}

type prefixKey struct{}

// prefixOf returns the part of the request path in front of the drive's tree.
func prefixOf(ctx context.Context) string {
	prefix, _ := ctx.Value(prefixKey{}).(string)
	return prefix
}

// stripNamePath removes a leading /<name> segment when name is one of names.
// Any other path comes back unchanged.
func stripNamePath(p string, names []string) string {
	for _, name := range names {
		prefix := "/" + name
		if p == prefix || strings.HasPrefix(p, prefix+"/") {
			rest := strings.TrimPrefix(p, prefix)
			if rest == "" {
				return "/"
			}
			return rest
		}
	}
	return p
}

func secretMatches(given, secret string) bool {
	return subtle.ConstantTimeCompare([]byte(given), []byte(secret)) == 1
}

// loopbackHost accepts the loopback address and localhost, with any port.
func loopbackHost(host string) bool {
	h := host
	if strings.HasPrefix(h, "[") {
		return false
	}
	if i := strings.LastIndex(h, ":"); i >= 0 {
		h = h[:i]
	}
	return h == "127.0.0.1" || h == "localhost"
}

// stripSecretPath removes a leading /<secret> segment. It reports false when
// the path does not start with the secret.
func stripSecretPath(p, secret string) (string, bool) {
	prefix := "/" + secret
	if p != prefix && !strings.HasPrefix(p, prefix+"/") {
		return "", false
	}
	rest := strings.TrimPrefix(p, prefix)
	if rest == "" {
		rest = "/"
	}
	return rest, true
}

// rewriteDestination applies rewrite to the decoded path of a MOVE or COPY
// destination URL, leaving the scheme and host as they were.
func rewriteDestination(dest string, rewrite func(string) string) string {
	u, err := url.Parse(dest)
	if err != nil || !strings.HasPrefix(u.Path, "/") {
		return dest
	}
	u.Path, u.RawPath = rewrite(u.Path), ""
	return u.String()
}
