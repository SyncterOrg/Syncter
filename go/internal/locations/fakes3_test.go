package locations

import (
	"bytes"
	"crypto/md5"
	"encoding/hex"
	"encoding/xml"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	fsconfig "github.com/rclone/rclone/fs/config"
)

// fakeS3 is the part of the S3 API rclone uses for small objects, in memory.
// Keys are "<bucket>/<key>"; a key ending in "/" is a folder marker, as on
// real object stores.
type fakeS3 struct {
	mu      sync.Mutex
	objects map[string][]byte
}

func newFakeS3(t *testing.T) (*fakeS3, *httptest.Server) {
	t.Helper()
	f := &fakeS3{objects: map[string][]byte{}}
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return f, srv
}

// fakeS3Remote registers an rclone s3 remote that talks to srv.
func fakeS3Remote(t *testing.T, name, endpoint string) {
	t.Helper()
	for k, v := range map[string]string{
		"type": "s3", "provider": "Other", "endpoint": endpoint,
		"access_key_id": "test", "secret_access_key": "test", "region": "us-east-1",
		"env_auth": "false", "force_path_style": "true", "no_check_bucket": "true",
	} {
		fsconfig.FileSetValue(name, k, v)
	}
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(name) })
}

// keys returns the stored keys of a bucket, sorted, without the bucket name.
func (f *fakeS3) keys(bucket string) []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	var out []string
	for k := range f.objects {
		if b, key, _ := strings.Cut(k, "/"); b == bucket {
			out = append(out, key)
		}
	}
	sort.Strings(out)
	return out
}

func (f *fakeS3) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	bucket, key, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, "/"), "/")
	stored := bucket + "/" + key
	f.mu.Lock()
	defer f.mu.Unlock()
	switch {
	case r.Method == http.MethodHead && key == "":
		w.WriteHeader(http.StatusOK)
	case r.Method == http.MethodGet && key == "":
		f.list(w, bucket, r.URL.Query().Get("prefix"), r.URL.Query().Get("delimiter"))
	case r.Method == http.MethodPost && r.URL.RawQuery == "delete=":
		f.deleteMany(w, r, bucket)
	case r.Method == http.MethodPut && r.Header.Get("X-Amz-Copy-Source") != "":
		src, _ := url.PathUnescape(r.Header.Get("X-Amz-Copy-Source"))
		body, ok := f.objects[strings.TrimPrefix(src, "/")]
		if !ok {
			writeS3Error(w, http.StatusNotFound, "NoSuchKey")
			return
		}
		f.objects[stored] = body
		fmt.Fprint(w, `<CopyObjectResult><ETag>"x"</ETag></CopyObjectResult>`)
	case r.Method == http.MethodPut:
		body, _ := io.ReadAll(r.Body)
		f.objects[stored] = body
		sum := md5.Sum(body)
		w.Header().Set("ETag", `"`+hex.EncodeToString(sum[:])+`"`)
		w.WriteHeader(http.StatusOK)
	case r.Method == http.MethodHead:
		body, ok := f.objects[stored]
		if !ok {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Length", fmt.Sprint(len(body)))
		w.Header().Set("Last-Modified", time.Now().UTC().Format(http.TimeFormat))
		w.WriteHeader(http.StatusOK)
	case r.Method == http.MethodGet:
		body, ok := f.objects[stored]
		if !ok {
			writeS3Error(w, http.StatusNotFound, "NoSuchKey")
			return
		}
		w.Write(body)
	case r.Method == http.MethodDelete:
		delete(f.objects, stored)
		w.WriteHeader(http.StatusNoContent)
	default:
		writeS3Error(w, http.StatusNotImplemented, "NotImplemented")
	}
}

func writeS3Error(w http.ResponseWriter, status int, code string) {
	w.WriteHeader(status)
	fmt.Fprintf(w, `<Error><Code>%s</Code></Error>`, code)
}

func (f *fakeS3) list(w http.ResponseWriter, bucket, prefix, delim string) {
	type content struct {
		Key          string `xml:"Key"`
		LastModified string `xml:"LastModified"`
		ETag         string `xml:"ETag"`
		Size         int64  `xml:"Size"`
		StorageClass string `xml:"StorageClass"`
	}
	type common struct {
		Prefix string `xml:"Prefix"`
	}
	var res struct {
		XMLName  xml.Name  `xml:"ListBucketResult"`
		Name     string    `xml:"Name"`
		Prefix   string    `xml:"Prefix"`
		KeyCount int       `xml:"KeyCount"`
		Max      int       `xml:"MaxKeys"`
		Trunc    bool      `xml:"IsTruncated"`
		Contents []content `xml:"Contents"`
		Common   []common  `xml:"CommonPrefixes"`
	}
	res.Name, res.Prefix, res.Max = bucket, prefix, 1000
	seen := map[string]bool{}
	now := time.Now().UTC().Format("2006-01-02T15:04:05.000Z")
	for k, body := range f.objects {
		b, key, _ := strings.Cut(k, "/")
		if b != bucket || !strings.HasPrefix(key, prefix) {
			continue
		}
		if rest := strings.TrimPrefix(key, prefix); delim != "" && strings.Contains(rest, delim) {
			p := prefix + rest[:strings.Index(rest, delim)+len(delim)]
			if !seen[p] {
				seen[p] = true
				res.Common = append(res.Common, common{Prefix: p})
			}
			continue
		}
		res.Contents = append(res.Contents, content{Key: key, LastModified: now, ETag: `"x"`, Size: int64(len(body)), StorageClass: "STANDARD"})
	}
	res.KeyCount = len(res.Contents) + len(res.Common)
	w.Header().Set("Content-Type", "application/xml")
	out, _ := xml.Marshal(res)
	w.Write(append([]byte(xml.Header), out...))
}

func (f *fakeS3) deleteMany(w http.ResponseWriter, r *http.Request, bucket string) {
	var req struct {
		Objects []struct {
			Key string `xml:"Key"`
		} `xml:"Object"`
	}
	body, _ := io.ReadAll(r.Body)
	if err := xml.Unmarshal(body, &req); err != nil {
		writeS3Error(w, http.StatusBadRequest, "MalformedXML")
		return
	}
	var out bytes.Buffer
	out.WriteString(`<DeleteResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">`)
	for _, o := range req.Objects {
		delete(f.objects, bucket+"/"+o.Key)
		fmt.Fprintf(&out, `<Deleted><Key>%s</Key></Deleted>`, xmlEscape(o.Key))
	}
	out.WriteString(`</DeleteResult>`)
	w.Write(out.Bytes())
}

func xmlEscape(s string) string {
	var b bytes.Buffer
	_ = xml.EscapeText(&b, []byte(s))
	return b.String()
}
