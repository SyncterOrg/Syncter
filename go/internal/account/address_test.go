package account

import (
	"errors"
	"testing"
)

// stubLookup returns fixed addresses for host names and fails for others.
func stubLookup(table map[string][]string) func(string) ([]string, error) {
	return func(host string) ([]string, error) {
		if addrs, ok := table[host]; ok {
			return addrs, nil
		}
		return nil, errors.New("no such host")
	}
}

// TestServerAddressRules covers the rules: https always, http only for this
// machine or a private network, and a host name only when it resolves there.
func TestServerAddressRules(t *testing.T) {
	s := NewService(nil)
	s.lookupHost = stubLookup(map[string][]string{
		"nas.lan":      {"192.168.1.5"},
		"mixed.lan":    {"192.168.1.5", "93.184.216.34"},
		"example.com":  {"93.184.216.34"},
		"two.lan":      {"10.0.0.2", "10.0.0.3"},
		"ipv6.lan":     {"fd00::7"},
		"localhost.lo": {"127.0.0.1"},
	})
	ok := []string{
		"https://syncter.example.com",
		"https://syncter.example.com/",
		"http://localhost:8080",
		"http://127.0.0.1:8080",
		"http://127.5.6.7",
		"http://[::1]:8080",
		"http://10.1.2.3",
		"http://172.16.0.1",
		"http://172.31.255.254",
		"http://192.168.1.10",
		"http://[fd12:3456::1]",
		"http://169.254.10.10",
		"http://[fe80::1]",
		"http://nas.lan:8080",
		"http://two.lan",
		"http://ipv6.lan",
	}
	for _, raw := range ok {
		if _, err := s.serverRoot(raw); err != nil {
			t.Errorf("serverRoot(%q) = %v, want accepted", raw, err)
		}
	}
	insecure := []string{
		"http://example.com",
		"http://8.8.8.8",
		"http://172.32.0.1",
		"http://192.169.1.1",
		"http://mixed.lan",
		"http://unknown.lan",
		"http://[2001:db8::1]",
	}
	for _, raw := range insecure {
		_, err := s.serverRoot(raw)
		mustErr(t, err, "server_url_insecure")
	}
	for _, raw := range []string{"ftp://nas.lan", "syncter.example.com", "https://", "", "  "} {
		_, err := s.serverRoot(raw)
		mustErr(t, err, "server_url_invalid")
	}
}

// TestSignInRefusesPublicPlainHTTP checks that the address is refused before any
// request reaches the server.
func TestSignInRefusesPublicPlainHTTP(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	s.lookupHost = stubLookup(map[string][]string{"example.com": {"93.184.216.34"}})
	_, err := s.SignUp(SignUpInput{Email: "person@example.com", Password: testPassword, DeviceName: "Test Mac", ServerURL: "http://example.com"})
	mustErr(t, err, "server_url_insecure")
	_, err = s.SignIn(SignInInput{Email: "person@example.com", Password: testPassword, DeviceName: "Test Mac", ServerURL: "http://8.8.8.8"})
	mustErr(t, err, "server_url_insecure")
}

// TestStatusReportsInsecureTransport checks the flag Settings uses to warn.
func TestStatusReportsInsecureTransport(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, s, "person@example.com")
	st, err := s.Status()
	mustOK(t, err)
	if !st.InsecureTransport {
		t.Fatal("local http server not reported as insecure transport")
	}
}
