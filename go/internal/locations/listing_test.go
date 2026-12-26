package locations

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	_ "github.com/rclone/rclone/backend/memory"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/object"
)

func localFolder(t *testing.T, files int) (Resolved, string) {
	t.Helper()
	dir := t.TempDir()
	for i := 0; i < files; i++ {
		if err := os.WriteFile(filepath.Join(dir, fmt.Sprintf("f%04d.txt", i)), nil, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Mkdir(filepath.Join(dir, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	r := Resolved{
		ID:      ID{Kind: KindLocal, Head: "home"},
		Backend: "local",
		Remote:  "local",
		Root:    dir,
	}
	return r, dir
}

// drain pulls a listing to its end and returns every batch's size and items.
func drain(t *testing.T, m *Listings, id string) (sizes []int, items []Item) {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for {
		batch, done, err := m.Next(id)
		if err != nil {
			t.Fatalf("Next: %v", err)
		}
		sizes = append(sizes, len(batch))
		items = append(items, batch...)
		if done {
			return sizes, items
		}
		if time.Now().After(deadline) {
			t.Fatal("listing did not finish")
		}
	}
}

func TestListFolderInBatches(t *testing.T) {
	r, _ := localFolder(t, 1200)
	m := &Listings{}
	res, err := m.Start(StartOptions{Key: r.ID.Format()}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	sizes, items := drain(t, m, res.ListingID)
	if len(items) != 1201 {
		t.Fatalf("got %d items, want 1201", len(items))
	}
	for _, n := range sizes {
		if n > BatchMax {
			t.Errorf("batch of %d exceeds %d", n, BatchMax)
		}
	}
	if len(sizes) < 3 {
		t.Errorf("expected at least 3 calls for 1201 items, got batches %v", sizes)
	}
	seen := map[string]bool{}
	for _, it := range items {
		if seen[it.ID] {
			t.Fatalf("duplicate item %s", it.ID)
		}
		seen[it.ID] = true
		if !strings.HasPrefix(it.ID, "local:home/") {
			t.Fatalf("item ID %q lost its Location", it.ID)
		}
		if it.IsFolder && it.Name != "sub" {
			t.Errorf("unexpected folder %q", it.Name)
		}
	}
	if _, _, err := m.Next(res.ListingID); codeOf(err) != "LISTING_NOT_FOUND" {
		t.Errorf("Next after the last batch: %v", err)
	}
}

func TestListFolderNotRecursive(t *testing.T) {
	r, dir := localFolder(t, 2)
	if err := os.WriteFile(filepath.Join(dir, "sub", "deep.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	m := &Listings{}
	res, err := m.Start(StartOptions{Key: "k"}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	_, items := drain(t, m, res.ListingID)
	for _, it := range items {
		if strings.Contains(it.Path, "/") {
			t.Errorf("non-recursive listing returned nested %q", it.Path)
		}
	}
	rec, err := m.Start(StartOptions{Key: "k2"}, ListFolder(r, true))
	if err != nil {
		t.Fatal(err)
	}
	_, all := drain(t, m, rec.ListingID)
	found := false
	for _, it := range all {
		if it.Path == "sub/deep.txt" && it.ID == "local:home/sub/deep.txt" {
			found = true
		}
	}
	if !found {
		t.Error("recursive listing missed sub/deep.txt")
	}
}

func TestListFolderItemFields(t *testing.T) {
	r, dir := localFolder(t, 1)
	if err := os.WriteFile(filepath.Join(dir, "doc.pdf"), []byte("12345"), 0o644); err != nil {
		t.Fatal(err)
	}
	m := &Listings{}
	res, _ := m.Start(StartOptions{Key: "f"}, ListFolder(r, false))
	_, items := drain(t, m, res.ListingID)
	for _, it := range items {
		if it.Name != "doc.pdf" {
			continue
		}
		if it.Size != 5 || it.IsFolder || it.Modified == "" || it.MIME != "application/pdf" {
			t.Errorf("doc.pdf item = %+v", it)
		}
		return
	}
	t.Fatal("doc.pdf missing")
}

func TestListFolderMemoryRemote(t *testing.T) {
	ctx := context.Background()
	f, err := fs.NewFs(ctx, ":memory:bucket")
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 1100; i++ {
		name := fmt.Sprintf("obj%04d.bin", i)
		info := object.NewStaticObjectInfo(name, time.Now(), 3, true, nil, nil)
		if _, err := f.Put(ctx, strings.NewReader("abc"), info); err != nil {
			t.Fatal(err)
		}
	}
	r := Resolved{ID: ID{Kind: KindConn, Head: ConnectionToken(":memory")}, Backend: "memory", Remote: ":memory", Root: "bucket"}
	m := &Listings{}
	res, err := m.Start(StartOptions{Key: "mem"}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	sizes, items := drain(t, m, res.ListingID)
	if len(items) != 1100 {
		t.Fatalf("got %d items from memory remote (batches %v)", len(items), sizes)
	}
	for _, n := range sizes {
		if n > BatchMax {
			t.Errorf("batch of %d exceeds %d", n, BatchMax)
		}
	}
}

func TestCacheHitAndRefresh(t *testing.T) {
	r, dir := localFolder(t, 3)
	m := &Listings{}
	first, err := m.Start(StartOptions{Key: r.ID.Format(), Cache: true}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	_, items := drain(t, m, first.ListingID)
	if first.Cached {
		t.Fatal("first listing reported cached")
	}

	// A file added after the listing is not seen from the cache.
	if err := os.WriteFile(filepath.Join(dir, "late.txt"), nil, 0o644); err != nil {
		t.Fatal(err)
	}
	hit, err := m.Start(StartOptions{Key: r.ID.Format(), Cache: true}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	if !hit.Cached {
		t.Fatal("second listing was not served from cache")
	}
	if !hit.ListedAt.Equal(first.ListedAt) {
		t.Errorf("listed_at = %v, want %v", hit.ListedAt, first.ListedAt)
	}
	_, cached := drain(t, m, hit.ListingID)
	if len(cached) != len(items) {
		t.Errorf("cache returned %d items, want %d", len(cached), len(items))
	}

	fresh, err := m.Start(StartOptions{Key: r.ID.Format(), Cache: true, Refresh: true}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	if fresh.Cached {
		t.Fatal("refresh was served from cache")
	}
	_, now := drain(t, m, fresh.ListingID)
	if len(now) != len(items)+1 {
		t.Errorf("refresh returned %d items, want %d", len(now), len(items)+1)
	}
}

func TestCancelMidListing(t *testing.T) {
	m := &Listings{}
	produce := func(ctx context.Context, emit func(Item)) error {
		for i := 0; i < 100000; i++ {
			select {
			case <-ctx.Done():
				return ctx.Err()
			default:
			}
			emit(Item{ID: fmt.Sprintf("local:home/%d", i), Name: fmt.Sprint(i)})
			if i%50 == 0 {
				time.Sleep(time.Millisecond)
			}
		}
		return nil
	}
	res, err := m.Start(StartOptions{Key: "slow"}, produce)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := m.Next(res.ListingID); err != nil {
		t.Fatalf("first batch: %v", err)
	}
	m.Cancel(res.ListingID)
	if _, _, err := m.Next(res.ListingID); codeOf(err) != "LISTING_NOT_FOUND" {
		t.Errorf("Next after cancel: %v", err)
	}
	m.Cancel(res.ListingID) // second cancel is a no-op
	m.Cancel("unknown")
}

func TestCancelDuringWait(t *testing.T) {
	m := &Listings{}
	block := make(chan struct{})
	defer close(block)
	res, err := m.Start(StartOptions{Key: "stuck"}, func(ctx context.Context, emit func(Item)) error {
		select {
		case <-ctx.Done():
		case <-block:
		}
		return ctx.Err()
	})
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		time.Sleep(20 * time.Millisecond)
		m.Cancel(res.ListingID)
	}()
	if _, _, err := m.Next(res.ListingID); codeOf(err) != "LISTING_NOT_FOUND" && codeOf(err) != "CANCELLED" {
		t.Errorf("Next while cancelled: %v", err)
	}
}

func TestIdleListingDropped(t *testing.T) {
	clock := time.Date(2026, 12, 19, 10, 0, 0, 0, time.UTC)
	m := &Listings{Now: func() time.Time { return clock }}
	res, err := m.Start(StartOptions{Key: "idle"}, func(ctx context.Context, emit func(Item)) error {
		<-ctx.Done()
		return ctx.Err()
	})
	if err != nil {
		t.Fatal(err)
	}
	clock = clock.Add(IdleTimeout + time.Second)
	if _, _, err := m.Next(res.ListingID); codeOf(err) != "LISTING_NOT_FOUND" {
		t.Errorf("Next after idle timeout: %v", err)
	}
}

func TestListingErrorReportedWithLastBatch(t *testing.T) {
	r := Resolved{ID: ID{Kind: KindLocal, Head: "home", Rel: "missing"}, Backend: "local", Remote: "local", Root: t.TempDir()}
	m := &Listings{}
	res, err := m.Start(StartOptions{Key: "missing", Cache: true}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	for {
		_, done, err := m.Next(res.ListingID)
		if done {
			if codeOf(err) != "NOT_FOUND" {
				t.Errorf("missing folder: code %q (%v)", codeOf(err), err)
			}
			break
		}
		if err != nil {
			t.Fatalf("error before the last batch: %v", err)
		}
	}
	// A failed listing is not cached.
	again, err := m.Start(StartOptions{Key: "missing", Cache: true}, ListFolder(r, false))
	if err != nil {
		t.Fatal(err)
	}
	if again.Cached {
		t.Error("failed listing was cached")
	}
}

func TestPanicInAListingIsItsError(t *testing.T) {
	m := &Listings{}
	res, err := m.Start(StartOptions{Key: "k", Cache: true}, func(_ context.Context, emit func(Item)) error {
		emit(Item{Name: "a"})
		panic("cannot read top-secret-value")
	})
	if err != nil {
		t.Fatal(err)
	}
	_, done, err := m.Next(res.ListingID)
	if le := ReadError(err); !done || le.Code != crash.Code || le.Message != crash.Message {
		t.Fatalf("done %v, error %v", done, err)
	}
}

func TestNoWayToHomeServer(t *testing.T) {
	dial := func(ip string, errno syscall.Errno) error {
		return fmt.Errorf("couldn't connect: %w", &net.OpError{
			Op: "dial", Net: "tcp", Addr: &net.TCPAddr{IP: net.ParseIP(ip), Port: 22}, Err: os.NewSyscallError("connect", errno),
		})
	}
	for _, c := range []struct {
		err  error
		want bool
	}{
		{dial("192.168.1.10", syscall.EHOSTUNREACH), true},
		{dial("fe80::1", syscall.EHOSTUNREACH), true},
		{dial("203.0.113.7", syscall.EHOSTUNREACH), false},
		{dial("192.168.1.10", syscall.ECONNREFUSED), false},
		{&net.DNSError{Name: "nas.local", IsNotFound: true}, true},
		{&net.DNSError{Name: "nas.example.com", IsNotFound: true}, false},
		{errors.New("no route to host"), false},
	} {
		if got := noWayToHomeServer(c.err); got != c.want {
			t.Errorf("noWayToHomeServer(%v) = %v, want %v", c.err, got, c.want)
		}
	}
}
