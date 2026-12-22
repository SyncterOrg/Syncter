package account

import (
	"context"
	"net"
	"net/url"
	"strings"
	"time"
)

// lookupTimeout bounds the name lookup for a plain-http address.
const lookupTimeout = 5 * time.Second

// serverRoot checks a server address and returns it without a trailing slash.
// https is always accepted. http is accepted only for addresses on this
// machine or a private network, where the traffic never leaves the building.
func (s *Service) serverRoot(raw string) (string, error) {
	root := strings.TrimRight(strings.TrimSpace(raw), "/")
	u, err := url.Parse(root)
	if err != nil || u.Host == "" {
		return "", fail("server_url_invalid")
	}
	switch u.Scheme {
	case "https":
		return root, nil
	case "http":
		if s.plainHTTPAllowed(u.Hostname()) {
			return root, nil
		}
		return "", fail("server_url_insecure")
	}
	return "", fail("server_url_invalid")
}

// plainHTTPAllowed reports whether http to host stays on this machine or a
// private network. A host name counts only when every address it resolves to
// is private.
func (s *Service) plainHTTPAllowed(host string) bool {
	if host == "" {
		return false
	}
	// shortcut: the name is resolved once per sign-in, not on every request; a
	// name that moves to a public address later is not caught until the next sign-in.
	if host == "localhost" {
		return true
	}
	if ip := net.ParseIP(host); ip != nil {
		return privateAddress(ip)
	}
	addrs, err := s.lookupHost(host)
	if err != nil || len(addrs) == 0 {
		return false
	}
	for _, a := range addrs {
		ip := net.ParseIP(a)
		if ip == nil || !privateAddress(ip) {
			return false
		}
	}
	return true
}

// privateAddress covers loopback (127/8, ::1), RFC 1918 and fc00::/7, and
// link-local (169.254/16, fe80::/10).
func privateAddress(ip net.IP) bool {
	return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast()
}

// systemLookup resolves a host name with the system resolver.
func systemLookup(host string) ([]string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), lookupTimeout)
	defer cancel()
	return net.DefaultResolver.LookupHost(ctx, host)
}

// insecureTransport reports whether a stored server address uses plain http.
func insecureTransport(root string) bool {
	return strings.HasPrefix(root, "http://")
}
