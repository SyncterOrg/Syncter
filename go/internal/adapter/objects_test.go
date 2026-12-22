package adapter

import (
	"bytes"
	"context"
	"errors"
	"io"
	"math/rand"
	"sync/atomic"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fstest/mockobject"
)

func TestParallelRangeReaderReturnsExactRangeInOrder(t *testing.T) {
	content := make([]byte, 1000)
	rand.New(rand.NewSource(1)).Read(content)
	obj := mockobject.New("pack").WithContent(content, mockobject.SeekModeNone)

	for _, tc := range []struct{ offset, length, chunk int64 }{
		{0, 1000, 64},   // many chunks, last one short
		{37, 500, 100},  // unaligned start
		{900, 100, 100}, // exactly one chunk
		{10, 7, 3},      // tiny chunks
	} {
		rd := openParallel(context.Background(), obj, tc.offset, tc.length, tc.chunk, 3)
		got, err := io.ReadAll(rd)
		_ = rd.Close()
		if err != nil {
			t.Fatalf("%+v: %v", tc, err)
		}
		if want := content[tc.offset : tc.offset+tc.length]; !bytes.Equal(got, want) {
			t.Fatalf("%+v: got %d bytes, want %d (content differs)", tc, len(got), len(want))
		}
	}
}

type failingObject struct {
	*mockobject.ContentMockObject
	opens  atomic.Int32
	panics bool
}

func (o *failingObject) Open(ctx context.Context, options ...fs.OpenOption) (io.ReadCloser, error) {
	if o.opens.Add(1) == 2 {
		if o.panics {
			panic("boom")
		}
		return nil, errors.New("boom")
	}
	return o.ContentMockObject.Open(ctx, options...)
}

func TestParallelRangeReaderReportsChunkErrors(t *testing.T) {
	obj := &failingObject{ContentMockObject: mockobject.New("pack").WithContent(make([]byte, 100), mockobject.SeekModeNone)}
	// One chunk in flight at a time, so the second request is the second chunk.
	rd := openParallel(context.Background(), obj, 0, 100, 10, 1)
	defer rd.Close()
	if _, err := io.ReadAll(rd); err == nil || err.Error() != "boom" {
		t.Fatalf("want chunk error, got %v", err)
	}
}

func TestObjectCacheIsBounded(t *testing.T) {
	var c objectCache
	for i := 0; i < objectCacheLimit+10; i++ {
		c.put(mockobject.New(string(rune('a'+i%26)) + "/" + string(rune(i))))
	}
	if n := len(c.objects); n > objectCacheLimit {
		t.Fatalf("cache holds %d objects, limit %d", n, objectCacheLimit)
	}
}

func TestParallelRangeReaderReportsAPanic(t *testing.T) {
	obj := &failingObject{panics: true, ContentMockObject: mockobject.New("pack").WithContent(make([]byte, 100), mockobject.SeekModeNone)}
	rd := openParallel(context.Background(), obj, 0, 100, 10, 1)
	defer rd.Close()
	if _, err := io.ReadAll(rd); !errors.Is(err, crash.Err) {
		t.Fatalf("error = %v", err)
	}
}
