package main

import (
	"crypto/tls"
	"errors"
	"fmt"
	"mime"
	"net"
	"net/mail"
	"net/smtp"
	"os"
	"strconv"
	"strings"
	"time"
)

// accountSMTPTimeout bounds one whole exchange with the mail server, so a server that
// stops answering cannot hold a request open.
const accountSMTPTimeout = 30 * time.Second

// accountSendSMTPOTP sends the OTP using the SMTP_* environment variables.
// SMTP_TLS accepts "starttls"/"tls"/"true" (default, STARTTLS is required),
// "ssl"/"implicit" (TLS from connect), or "none"/"false"/"plain".
// Credentials and OTP values are never logged.
func accountSendSMTPOTP(to, purpose, code string) error {
	return accountSendSMTPMail(to, func(from string) []byte {
		return accountBuildOTPEmail(from, to, purpose, code)
	})
}

// accountSendSMTPMail sends one message built for the configured sender. SMTP_FROM
// may be a plain address or a name with an address, such as
// "Syncter <no-reply@example.com>".
func accountSendSMTPMail(to string, build func(from string) []byte) error {
	host := strings.TrimSpace(os.Getenv("SMTP_HOST"))
	if host == "" {
		return errors.New("SMTP_HOST is not configured")
	}
	from := strings.TrimSpace(os.Getenv("SMTP_FROM"))
	if from == "" {
		from = strings.TrimSpace(os.Getenv("SMTP_USER"))
	}
	if from == "" {
		return errors.New("SMTP_FROM is not configured")
	}
	sender, err := mail.ParseAddress(from)
	if err != nil {
		return errors.New("SMTP_FROM is not an email address")
	}
	if strings.ContainsAny(to, "\r\n") {
		return errors.New("invalid mail address")
	}

	mode := strings.ToLower(strings.TrimSpace(os.Getenv("SMTP_TLS")))
	switch mode {
	case "", "true", "tls":
		mode = "starttls"
	case "ssl":
		mode = "implicit"
	}
	port := strings.TrimSpace(os.Getenv("SMTP_PORT"))
	if port == "" {
		if mode == "implicit" {
			port = "465"
		} else {
			port = "587"
		}
	}
	if _, err := strconv.Atoi(port); err != nil {
		return fmt.Errorf("invalid SMTP_PORT")
	}

	user := strings.TrimSpace(os.Getenv("SMTP_USER"))
	password := os.Getenv("SMTP_PASS")
	addr := net.JoinHostPort(host, port)
	message := build(sender.String())

	switch mode {
	case "implicit":
		dialer := &net.Dialer{Timeout: 10 * time.Second}
		conn, err := tls.DialWithDialer(dialer, "tcp", addr, &tls.Config{
			ServerName: host,
			MinVersion: tls.VersionTLS12,
		})
		if err != nil {
			return fmt.Errorf("connect smtp: %w", err)
		}
		return accountSMTPClientSend(conn, host, user, password, sender.Address, to, message, false)
	case "none", "false", "plain":
		conn, err := net.DialTimeout("tcp", addr, 10*time.Second)
		if err != nil {
			return fmt.Errorf("connect smtp: %w", err)
		}
		return accountSMTPClientSend(conn, host, user, password, sender.Address, to, message, false)
	case "starttls":
		conn, err := net.DialTimeout("tcp", addr, 10*time.Second)
		if err != nil {
			return fmt.Errorf("connect smtp: %w", err)
		}
		return accountSMTPClientSend(conn, host, user, password, sender.Address, to, message, true)
	default:
		return fmt.Errorf("invalid SMTP_TLS mode %q", mode)
	}
}

func accountSMTPClientSend(conn net.Conn, host, user, password, from, to string, message []byte, requireStartTLS bool) error {
	defer conn.Close()
	if err := conn.SetDeadline(time.Now().Add(accountSMTPTimeout)); err != nil {
		return fmt.Errorf("smtp deadline: %w", err)
	}

	client, err := smtp.NewClient(conn, host)
	if err != nil {
		return fmt.Errorf("create smtp client: %w", err)
	}
	defer client.Close()

	if requireStartTLS {
		if ok, _ := client.Extension("STARTTLS"); !ok {
			return errors.New("smtp server does not support STARTTLS")
		}
		if err := client.StartTLS(&tls.Config{ServerName: host, MinVersion: tls.VersionTLS12}); err != nil {
			return fmt.Errorf("smtp starttls: %w", err)
		}
	}
	if user != "" {
		if ok, _ := client.Extension("AUTH"); ok {
			if err := client.Auth(smtp.PlainAuth("", user, password, host)); err != nil {
				return fmt.Errorf("smtp auth: %w", err)
			}
		}
	}
	if err := client.Mail(from); err != nil {
		return fmt.Errorf("smtp mail: %w", err)
	}
	if err := client.Rcpt(to); err != nil {
		return fmt.Errorf("smtp rcpt: %w", err)
	}
	writer, err := client.Data()
	if err != nil {
		return fmt.Errorf("smtp data: %w", err)
	}
	if _, err := writer.Write(message); err != nil {
		_ = writer.Close()
		return fmt.Errorf("smtp write: %w", err)
	}
	if err := writer.Close(); err != nil {
		return fmt.Errorf("smtp close data: %w", err)
	}
	if err := client.Quit(); err != nil {
		return fmt.Errorf("smtp quit: %w", err)
	}
	return nil
}

// accountMailSubject encodes a subject for the mail header. Text with accents or
// control characters, which can come from a workspace name, is escaped.
func accountMailSubject(subject string) string {
	return mime.QEncoding.Encode("utf-8", subject)
}

func accountOTPSubject(purpose string) string {
	switch purpose {
	case accountOTPPurposeEmailVerify, accountOTPPurposeSignupVerify:
		return "Verify your Syncter email"
	case accountOTPPurposePasswordReset:
		return "Reset your Syncter sign-in password"
	case accountOTPPurposeMFAEmail:
		return "Your Syncter sign-in code"
	case accountOTPPurposeStartOver:
		return "Start over with your Syncter keys"
	default:
		return "Your Syncter verification code"
	}
}

// accountInviteLink is the https link an invite email carries. Email clients
// block custom schemes, so the link opens on the server's public address. The
// token is never logged.
func accountInviteLink(token string) (string, error) {
	base, err := accountPublicBaseURL()
	if err != nil {
		return "", err
	}
	return base + "/invite/" + token, nil
}

// accountInviteExpiryDays is how long an invite email's link works.
const accountInviteExpiryDays = 7

// accountInviteSubject names the inviter and the workspace.
func accountInviteSubject(inviter, workspace string) string {
	return inviter + " invited you to " + workspace + " on Syncter"
}

// accountInviteBody is the text of a workspace invite email.
func accountInviteBody(inviter, workspace, link string) string {
	return inviter + " invited you to join the " + workspace + " workspace on Syncter. " +
		"Open the invite to accept: " + link + ". " +
		"The invite expires in 7 days. If you weren't expecting it, you can ignore this email."
}

func accountBuildInviteEmail(from, to, inviter, workspace, link string) []byte {
	return []byte(
		"From: " + from + "\r\n" +
			"To: " + to + "\r\n" +
			"Subject: " + accountMailSubject(accountInviteSubject(inviter, workspace)) + "\r\n" +
			"MIME-Version: 1.0\r\n" +
			"Content-Type: text/plain; charset=UTF-8\r\n" +
			"Content-Transfer-Encoding: 8bit\r\n" +
			"\r\n" +
			accountInviteBody(inviter, workspace, link) + "\r\n",
	)
}

// accountSendSMTPInvite sends a workspace invite with the SMTP_* settings.
func accountSendSMTPInvite(to, inviter, workspace, token string) error {
	link, err := accountInviteLink(token)
	if err != nil {
		return err
	}
	return accountSendSMTPMail(to, func(from string) []byte {
		return accountBuildInviteEmail(from, to, inviter, workspace, link)
	})
}

func accountOTPIntro(purpose string) string {
	switch purpose {
	case accountOTPPurposeEmailVerify, accountOTPPurposeSignupVerify:
		return "Use this code to verify your Syncter email address:"
	case accountOTPPurposePasswordReset:
		return "Use this code to reset your Syncter sign-in password:"
	case accountOTPPurposeMFAEmail:
		return "Use this code to finish signing in to Syncter:"
	case accountOTPPurposeStartOver:
		return "Use this code to start over with new Syncter keys. Your old keys are kept. " +
			"Backups made with them need your old recovery key to open again:"
	default:
		return "Your Syncter verification code is:"
	}
}

func accountBuildOTPEmail(from, to, purpose, code string) []byte {
	subject := accountOTPSubject(purpose)
	body := accountOTPIntro(purpose) + "\r\n\r\n" +
		code + "\r\n\r\n" +
		accountOTPExpiryNote(purpose) +
		"If you did not request this, you can ignore this email.\r\n"
	return []byte(
		"From: " + from + "\r\n" +
			"To: " + to + "\r\n" +
			"Subject: " + accountMailSubject(subject) + "\r\n" +
			"MIME-Version: 1.0\r\n" +
			"Content-Type: text/plain; charset=UTF-8\r\n" +
			"Content-Transfer-Encoding: 8bit\r\n" +
			"\r\n" +
			body,
	)
}

// accountOTPExpiryNote says how long the code in an email works.
func accountOTPExpiryNote(purpose string) string {
	return "This code expires in 10 minutes and can be used once.\r\n"
}
