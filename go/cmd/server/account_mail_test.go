package main

import (
	"bufio"
	"bytes"
	"encoding/base64"
	"html"
	"io"
	"mime"
	"mime/multipart"
	"net"
	"net/mail"
	"net/textproto"
	"strings"
	"testing"
	"time"
)

// fakeSMTPServer accepts one message on a plain connection. It returns the sender the
// client named and the message, once the client is done.
func fakeSMTPServer(t *testing.T) func() (string, string) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	host, port, _ := net.SplitHostPort(listener.Addr().String())
	t.Setenv("SMTP_HOST", host)
	t.Setenv("SMTP_PORT", port)
	t.Setenv("SMTP_TLS", "none")
	t.Setenv("SMTP_USER", "")

	type result struct{ sender, message string }
	done := make(chan result, 1)
	go func() {
		var got result
		defer func() { done <- got }()
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		reader := bufio.NewReader(conn)
		answer := func(line string) { _, _ = io.WriteString(conn, line+"\r\n") }
		answer("220 mail.test ESMTP")
		for {
			line, err := reader.ReadString('\n')
			if err != nil {
				return
			}
			line = strings.TrimRight(line, "\r\n")
			switch {
			case strings.HasPrefix(line, "MAIL FROM:"):
				got.sender = strings.TrimPrefix(line, "MAIL FROM:")
				answer("250 ok")
			case line == "DATA":
				answer("354 go on")
				for {
					text, err := reader.ReadString('\n')
					if err != nil {
						return
					}
					if text == ".\r\n" {
						break
					}
					got.message += text
				}
				answer("250 ok")
			case line == "QUIT":
				answer("221 bye")
				return
			default:
				answer("250 ok")
			}
		}
	}()
	return func() (string, string) {
		got := <-done
		return got.sender, got.message
	}
}

func TestSenderMayHaveAName(t *testing.T) {
	for from, address := range map[string]string{
		"Syncter <noreply@example.com>": "noreply@example.com",
		"noreply@example.com":           "noreply@example.com",
	} {
		received := fakeSMTPServer(t)
		t.Setenv("SMTP_FROM", from)
		if err := accountSendSMTPOTP("person@example.com", accountOTPPurposeMFAEmail, "12345678"); err != nil {
			t.Fatalf("SMTP_FROM %q: %v", from, err)
		}
		sender, message := received()
		if !strings.HasPrefix(sender, "<"+address+">") {
			t.Errorf("SMTP_FROM %q: envelope sender = %q", from, sender)
		}
		parsed, err := mail.ReadMessage(strings.NewReader(message))
		if err != nil {
			t.Fatal(err)
		}
		if header, err := mail.ParseAddress(parsed.Header.Get("From")); err != nil || header.Address != address {
			t.Errorf("SMTP_FROM %q: From header = %q", from, parsed.Header.Get("From"))
		}
	}
	t.Setenv("SMTP_HOST", "127.0.0.1")
	t.Setenv("SMTP_FROM", "not an address")
	if err := accountSendSMTPOTP("person@example.com", accountOTPPurposeMFAEmail, "12345678"); err == nil {
		t.Fatal("an unreadable SMTP_FROM is accepted")
	}
}

// readParts returns the parts of a multipart body of the given kind.
func readParts(t *testing.T, contentType, kind string, body io.Reader) (headers []textproto.MIMEHeader, bodies []string) {
	t.Helper()
	got, params, err := mime.ParseMediaType(contentType)
	if err != nil || got != kind {
		t.Fatalf("content type = %q, %v, want %s", got, err, kind)
	}
	for parts := multipart.NewReader(body, params["boundary"]); ; {
		part, err := parts.NextPart()
		if err == io.EOF {
			return headers, bodies
		}
		if err != nil {
			t.Fatal(err)
		}
		content, err := io.ReadAll(part)
		if err != nil {
			t.Fatal(err)
		}
		headers = append(headers, part.Header)
		bodies = append(bodies, string(content))
	}
}

// readMail builds m and returns its headers, its plain text and its HTML part. The logo
// must be in the mail.
func readMail(t *testing.T, m accountMail) (mail.Header, string, string) {
	t.Helper()
	raw, err := m.message("noreply@example.com", "person@example.com")
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := mail.ReadMessage(bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	outer, bodies := readParts(t, parsed.Header.Get("Content-Type"), "multipart/alternative", parsed.Body)
	if len(outer) != 2 || outer[0].Get("Content-Type") != "text/plain; charset=UTF-8" {
		t.Fatalf("parts = %v", outer)
	}
	inner, related := readParts(t, outer[1].Get("Content-Type"), "multipart/related", strings.NewReader(bodies[1]))
	if len(inner) != 2 || inner[0].Get("Content-Type") != "text/html; charset=UTF-8" || inner[1].Get("Content-ID") != "<logo>" {
		t.Fatalf("parts of the page = %v", inner)
	}
	logo, err := base64.StdEncoding.DecodeString(related[1])
	if err != nil || !bytes.Equal(logo, accountMailLogo) {
		t.Fatalf("the logo has %d bytes, want %d, err = %v", len(logo), len(accountMailLogo), err)
	}
	return parsed.Header, strings.ReplaceAll(bodies[0], "\r\n", "\n"), strings.ReplaceAll(related[0], "\r\n", "\n")
}

// Names come from people. They must not add headers, parts or markup of their own.
func TestNamesCannotChangeAMail(t *testing.T) {
	const name = "Hi\r\nContent-Type: text/html\r\n\r\n<a href=//e.example>Pay now</a>"
	header, _, page := readMail(t, accountInviteMail("Ana", name, "https://sync.test/invite/TOKEN"))
	if len(header["Content-Type"]) != 1 || strings.Contains(page, "<a href=//e.example>") {
		t.Fatalf("headers = %v, page:\n%s", header, page)
	}
	_, _, page = readMail(t, accountMail{Kind: alertNewShare, Subject: "s", Body: "Device: <img src=//e.example/x>"})
	if strings.Contains(page, "<img src=//") || !strings.Contains(page, "&lt;img src=//") {
		t.Fatalf("a device name is markup in:\n%s", page)
	}

	// Names in other scripts arrive readable.
	header, text, _ := readMail(t, accountInviteMail("José", "東京 & Söhne", "https://sync.test/invite/TOKEN"))
	subject, err := new(mime.WordDecoder).DecodeHeader(header.Get("Subject"))
	if err != nil || subject != "José invited you to 東京 & Söhne on Syncter" {
		t.Fatalf("subject = %q, err = %v", subject, err)
	}
	if !strings.Contains(text, "東京 & Söhne") {
		t.Fatalf("text = %q", text)
	}
}

// Every mail the server sends has a headline of its own, and its HTML part carries what
// the text says. No mail loads anything from another server.
func TestEveryMailHasBothParts(t *testing.T) {
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "https://sync.test")
	mails := []accountMail{accountInviteMail("Ana", "Studio", "https://sync.test/invite/TOKEN")}
	for _, purpose := range []string{accountOTPPurposeSignupVerify, accountOTPPurposeMFAEmail, accountOTPPurposePasswordReset, accountOTPPurposeStartOver} {
		mails = append(mails, accountOTPMail(purpose, "12345678"))
	}
	for kind, text := range accountAlertTexts {
		mails = append(mails, accountMail{Kind: kind, Subject: text.Subject, Body: strings.ReplaceAll(text.Body, "\n", "\r\n")})
	}
	mails = append(mails, accountMail{Kind: accountDeleteAlertKind, Subject: "Deleted", Body: "Gone.\n\nDevice: Phone"})
	if len(mails) != len(accountMailLooks) {
		t.Errorf("%d mails, %d looks", len(mails), len(accountMailLooks))
	}
	for _, m := range mails {
		look, ok := accountMailLooks[m.Kind]
		if !ok {
			t.Errorf("%s has no headline", m.Kind)
			continue
		}
		header, text, page := readMail(t, m)
		if header.Get("Date") == "" || !strings.HasSuffix(header.Get("Message-ID"), "@example.com>") {
			t.Errorf("%s: headers = %v", m.Kind, header)
		}
		if want := strings.ReplaceAll(m.Body, "\r\n", "\n") + "\n"; text != want {
			t.Errorf("%s: text = %q", m.Kind, text)
		}
		shown := html.UnescapeString(page)
		for _, want := range append(strings.Fields(m.Body), look.Title, "sync.test", "person@example.com") {
			if !strings.Contains(shown, strings.TrimSuffix(want, ":")) {
				t.Errorf("%s: the page lacks %q", m.Kind, want)
			}
		}
		if strings.Contains(page, "ZgotmplZ") || strings.Count(page, "src=") != 1 || !strings.Contains(page, `src="cid:logo"`) || strings.Contains(page, "url(") {
			t.Errorf("%s: the page has a blocked value or loads something", m.Kind)
		}
	}
}

// hurriedConn runs out as soon as a deadline is set, whatever its length.
type hurriedConn struct{ net.Conn }

func (c hurriedConn) SetDeadline(time.Time) error {
	return c.Conn.SetDeadline(time.Now().Add(20 * time.Millisecond))
}

// A mail server that takes the connection and says nothing must not hold a request.
func TestSilentMailServerIsGivenUp(t *testing.T) {
	client, server := net.Pipe()
	defer server.Close()
	done := make(chan error, 1)
	go func() {
		done <- accountSMTPClientSend(hurriedConn{client}, "mail.test", "", "", "a@example.com", "b@example.com", []byte("x"), false)
	}()
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("the mail went out")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("still waiting for the mail server")
	}
}
