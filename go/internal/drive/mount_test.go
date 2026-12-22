package drive

import (
	"net/url"
	"testing"
)

func TestDavURLCarriesUserAndSecret(t *testing.T) {
	cases := map[string]string{
		"http": "http://syncter:s3cret@127.0.0.1:49231/Syncter/",
		"dav":  "dav://syncter:s3cret@127.0.0.1:49231/Syncter/",
	}
	for scheme, want := range cases {
		if got := davURL(scheme, "s3cret", 49231, "Syncter"); got != want {
			t.Errorf("davURL(%s) = %q, want %q", scheme, got, want)
		}
	}
}

func TestPlainAddressHasNoSecret(t *testing.T) {
	if got := plainAddress(49231); got != "http://127.0.0.1:49231/" {
		t.Fatalf("plainAddress = %q", got)
	}
	if u, err := url.Parse(plainAddress(1)); err != nil || u.User != nil {
		t.Fatalf("address carries user info: %v", err)
	}
}

// TestMountOffIsRefusedWithoutTouchingTheDesktop checks the guard that runs
// before any mount step; no mount runs in tests.
func TestMountOffIsRefusedWithoutTouchingTheDesktop(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	_, err := d.Mount()
	de, ok := err.(*Error)
	if !ok || de.Code != "DRIVE_OFF" {
		t.Fatalf("Mount with drive off = %v", err)
	}
}

func TestMountNotServingIsRefused(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	_, err := d.Mount()
	de, ok := err.(*Error)
	if !ok || de.Code != "DRIVE_NOT_SERVING" {
		t.Fatalf("Mount without the lease = %v", err)
	}
}
