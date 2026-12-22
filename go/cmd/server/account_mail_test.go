package main

import (
	"bufio"
	"bytes"
	"io"
	"mime"
	"net"
	"net/mail"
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

// Names come from people. They must not add headers or a body of their own.
func TestNamesCannotChangeAMail(t *testing.T) {
	const name = "Hi\r\nContent-Type: text/html\r\n\r\n<a href=//e.example>Pay now</a>"
	invite := accountBuildInviteEmail("noreply@example.com", "person@example.com", "Ana", name, "https://sync.test/invite/TOKEN")
	head, _, _ := bytes.Cut(invite, []byte("\r\n\r\n"))
	parsed, err := mail.ReadMessage(bytes.NewReader(invite))
	if err != nil {
		t.Fatal(err)
	}
	if got := parsed.Header.Get("Content-Type"); got != "text/plain; charset=UTF-8" || bytes.Contains(head, []byte("text/html\r\n")) {
		t.Fatalf("content type = %q, headers:\n%s", got, head)
	}

	// Names in other scripts arrive readable.
	invite = accountBuildInviteEmail("noreply@example.com", "person@example.com", "José", "東京 & Söhne", "https://sync.test/invite/TOKEN")
	parsed, err = mail.ReadMessage(bytes.NewReader(invite))
	if err != nil {
		t.Fatal(err)
	}
	subject, err := new(mime.WordDecoder).DecodeHeader(parsed.Header.Get("Subject"))
	if err != nil || subject != "José invited you to 東京 & Söhne on Syncter" {
		t.Fatalf("subject = %q, err = %v", subject, err)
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
