package main

import (
	"crypto/tls"
	"errors"
	"fmt"
	"log"
	"net"
	"net/mail"
	"net/smtp"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

// recoveryOTPMessage is the only payload the recovery service is allowed to
// email. It contains no request token, magic link, escrow blob, or vault key.
type recoveryOTPMessage struct {
	To           string
	OTP          string
	DelayHours   int
	ExecuteAfter time.Time
	RequestID    string
}

type recoveryEmailSender interface {
	SendRecoveryOTP(message recoveryOTPMessage) error
}

// recoveryEmailProvider allows tests to inject a deterministic sender or a
// failing sender. Production uses the SMTP/dev sender below.
var recoveryEmailProvider struct {
	mu       sync.RWMutex
	override recoveryEmailSender
}

func activeRecoveryEmailSender() recoveryEmailSender {
	recoveryEmailProvider.mu.RLock()
	defer recoveryEmailProvider.mu.RUnlock()
	if recoveryEmailProvider.override != nil {
		return recoveryEmailProvider.override
	}
	return smtpRecoveryEmailSender{}
}

func installRecoveryEmailSenderForTest(sender recoveryEmailSender) (restore func()) {
	recoveryEmailProvider.mu.Lock()
	previous := recoveryEmailProvider.override
	recoveryEmailProvider.override = sender
	recoveryEmailProvider.mu.Unlock()
	return func() {
		recoveryEmailProvider.mu.Lock()
		recoveryEmailProvider.override = previous
		recoveryEmailProvider.mu.Unlock()
	}
}

func sendRecoveryOTPEmail(message recoveryOTPMessage) error {
	return activeRecoveryEmailSender().SendRecoveryOTP(message)
}

// recoveryEnvironment mirrors the process-wide APP_ENV convention already used
// by deployment scripts. Only explicitly non-production values may expose an
// OTP in logs or in-memory test capture.
func recoveryEnvironment() string {
	return strings.ToLower(strings.TrimSpace(os.Getenv("APP_ENV")))
}

func recoveryIsDevelopmentEnvironment() bool {
	switch recoveryEnvironment() {
	case "dev", "development", "test", "testing":
		return true
	default:
		return false
	}
}

// recoveryCapturedEmail is a dev/test-only capture used by integration tests to
// obtain the OTP without an SMTP server. It is never populated in production.
type recoveryCapturedEmail struct {
	To           string
	OTP          string
	DelayHours   int
	ExecuteAfter time.Time
	RequestID    string
	CapturedAt   time.Time
}

var recoveryDevCapture struct {
	mu       sync.Mutex
	messages []recoveryCapturedEmail
}

// smtpRecoveryEmailSender sends mail with the standard library SMTP client. In
// dev/test it logs and captures instead of requiring SMTP configuration.
type smtpRecoveryEmailSender struct{}

func (smtpRecoveryEmailSender) SendRecoveryOTP(message recoveryOTPMessage) error {
	if recoveryIsDevelopmentEnvironment() {
		if err := captureRecoveryDevEmail(message); err != nil {
			return err
		}
		// This log line is deliberately gated on non-production APP_ENV. Never
		// log an OTP on a production deployment.
		log.Printf("[recovery] dev/test OTP request=%s otp=%s; SMTP delivery skipped", message.RequestID, message.OTP)
		return nil
	}
	return sendRecoveryOTPSMTP(message)
}

func captureRecoveryDevEmail(message recoveryOTPMessage) error {
	recoveryDevCapture.mu.Lock()
	defer recoveryDevCapture.mu.Unlock()
	recoveryDevCapture.messages = append(recoveryDevCapture.messages, recoveryCapturedEmail{
		To:           message.To,
		OTP:          message.OTP,
		DelayHours:   message.DelayHours,
		ExecuteAfter: message.ExecuteAfter,
		RequestID:    message.RequestID,
		CapturedAt:   time.Now().UTC(),
	})
	// Bound test-only memory growth.
	const maxCaptured = 1000
	if len(recoveryDevCapture.messages) > maxCaptured {
		recoveryDevCapture.messages = append([]recoveryCapturedEmail(nil), recoveryDevCapture.messages[len(recoveryDevCapture.messages)-maxCaptured:]...)
	}
	return nil
}

func recoveryDevCaptureSnapshotForTest() []recoveryCapturedEmail {
	recoveryDevCapture.mu.Lock()
	defer recoveryDevCapture.mu.Unlock()
	return append([]recoveryCapturedEmail(nil), recoveryDevCapture.messages...)
}

func resetRecoveryDevCaptureForTest() {
	recoveryDevCapture.mu.Lock()
	recoveryDevCapture.messages = nil
	recoveryDevCapture.mu.Unlock()
}

type recoverySMTPConfig struct {
	Host        string
	Port        string
	Username    string
	Password    string
	FromHeader  string
	FromAddress string
	TLSMode     string
}

const (
	recoverySMTPTLSStartTLS = "starttls"
	recoverySMTPTLSImplicit = "implicit"
	recoverySMTPTLSNone     = "none"
)

func loadRecoverySMTPConfig() (recoverySMTPConfig, error) {
	config := recoverySMTPConfig{
		Host:     strings.TrimSpace(os.Getenv("SMTP_HOST")),
		Port:     strings.TrimSpace(os.Getenv("SMTP_PORT")),
		Username: strings.TrimSpace(os.Getenv("SMTP_USER")),
		Password: os.Getenv("SMTP_PASS"),
	}
	if config.Host == "" {
		return config, errors.New("SMTP_HOST is not configured")
	}

	tlsMode := strings.ToLower(strings.TrimSpace(os.Getenv("SMTP_TLS")))
	switch tlsMode {
	case "", "starttls", "true":
		tlsMode = recoverySMTPTLSStartTLS
	case "implicit", "tls", "ssl":
		tlsMode = recoverySMTPTLSImplicit
	case "none", "false", "off", "plain":
		tlsMode = recoverySMTPTLSNone
	default:
		return config, fmt.Errorf("unsupported SMTP_TLS mode %q", tlsMode)
	}
	config.TLSMode = tlsMode

	if config.Port == "" {
		if tlsMode == recoverySMTPTLSImplicit {
			config.Port = "465"
		} else {
			config.Port = "587"
		}
	}
	portNumber, err := strconv.Atoi(config.Port)
	if err != nil || portNumber < 1 || portNumber > 65535 {
		return config, errors.New("SMTP_PORT must be a number between 1 and 65535")
	}
	if config.Username != "" && tlsMode == recoverySMTPTLSNone && !isLoopbackRecoverySMTPHost(config.Host) {
		return config, errors.New("SMTP_USER requires SMTP_TLS=starttls or implicit unless the relay is loopback")
	}

	fromHeader := strings.TrimSpace(os.Getenv("SMTP_FROM"))
	if fromHeader == "" {
		return config, errors.New("SMTP_FROM is not configured")
	}
	fromAddress, err := mail.ParseAddress(fromHeader)
	if err != nil || strings.ContainsAny(fromHeader, "\r\n") {
		return config, errors.New("SMTP_FROM is not a valid address")
	}
	config.FromHeader = fromHeader
	config.FromAddress = fromAddress.Address
	return config, nil
}

func sendRecoveryOTPSMTP(message recoveryOTPMessage) error {
	config, err := loadRecoverySMTPConfig()
	if err != nil {
		return fmt.Errorf("recovery SMTP configuration: %w", err)
	}

	recipient, err := mail.ParseAddress(strings.TrimSpace(message.To))
	if err != nil || strings.ContainsAny(message.To, "\r\n") {
		return errors.New("recovery recipient is not a valid email address")
	}
	if !isRecoveryOTP(message.OTP) {
		return errors.New("recovery OTP is malformed")
	}

	rawMessage, err := buildRecoveryEmail(config, recipient.Address, message)
	if err != nil {
		return err
	}

	address := net.JoinHostPort(config.Host, config.Port)
	dialer := &net.Dialer{Timeout: 10 * time.Second}

	if config.TLSMode == recoverySMTPTLSImplicit {
		conn, err := tls.DialWithDialer(dialer, "tcp", address, &tls.Config{
			ServerName: config.Host,
			MinVersion: tls.VersionTLS12,
		})
		if err != nil {
			return fmt.Errorf("recovery SMTP TLS dial: %w", err)
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
		client, err := smtp.NewClient(conn, config.Host)
		if err != nil {
			return fmt.Errorf("recovery SMTP client: %w", err)
		}
		defer client.Close()
		return deliverRecoverySMTP(client, config, recipient.Address, rawMessage)
	}

	conn, err := dialer.Dial("tcp", address)
	if err != nil {
		return fmt.Errorf("recovery SMTP dial: %w", err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(30 * time.Second))

	client, err := smtp.NewClient(conn, config.Host)
	if err != nil {
		return fmt.Errorf("recovery SMTP client: %w", err)
	}
	defer client.Close()

	if config.TLSMode == recoverySMTPTLSStartTLS {
		if supported, _ := client.Extension("STARTTLS"); !supported {
			return errors.New("recovery SMTP server does not support STARTTLS")
		}
		if err := client.StartTLS(&tls.Config{
			ServerName: config.Host,
			MinVersion: tls.VersionTLS12,
		}); err != nil {
			return fmt.Errorf("recovery SMTP STARTTLS: %w", err)
		}
	}

	return deliverRecoverySMTP(client, config, recipient.Address, rawMessage)
}

func deliverRecoverySMTP(client *smtp.Client, config recoverySMTPConfig, recipient string, rawMessage []byte) error {
	if config.Username != "" {
		auth := smtp.PlainAuth("", config.Username, config.Password, config.Host)
		if err := client.Auth(auth); err != nil {
			return fmt.Errorf("recovery SMTP auth: %w", err)
		}
	}
	if err := client.Mail(config.FromAddress); err != nil {
		return fmt.Errorf("recovery SMTP MAIL FROM: %w", err)
	}
	if err := client.Rcpt(recipient); err != nil {
		return fmt.Errorf("recovery SMTP RCPT TO: %w", err)
	}
	writer, err := client.Data()
	if err != nil {
		return fmt.Errorf("recovery SMTP DATA: %w", err)
	}
	if _, err := writer.Write(rawMessage); err != nil {
		_ = writer.Close()
		return fmt.Errorf("recovery SMTP body: %w", err)
	}
	if err := writer.Close(); err != nil {
		return fmt.Errorf("recovery SMTP body close: %w", err)
	}
	if err := client.Quit(); err != nil {
		return fmt.Errorf("recovery SMTP QUIT: %w", err)
	}
	return nil
}

func buildRecoveryEmail(config recoverySMTPConfig, recipient string, message recoveryOTPMessage) ([]byte, error) {
	if message.ExecuteAfter.IsZero() {
		return nil, errors.New("recovery email requires an execute-after time")
	}
	var builder strings.Builder
	builder.WriteString("From: " + config.FromHeader + "\r\n")
	builder.WriteString("To: " + recipient + "\r\n")
	builder.WriteString("Subject: Your Syncter recovery code\r\n")
	builder.WriteString("Date: " + time.Now().UTC().Format(time.RFC1123Z) + "\r\n")
	builder.WriteString("MIME-Version: 1.0\r\n")
	builder.WriteString("Content-Type: text/plain; charset=UTF-8\r\n")
	builder.WriteString("Content-Transfer-Encoding: 8bit\r\n")
	builder.WriteString("\r\n")
	builder.WriteString("A Cloud Recovery request was made for your Syncter account.\r\n\r\n")
	builder.WriteString("Your verification code is:\r\n\r\n")
	builder.WriteString("  " + message.OTP + "\r\n\r\n")
	builder.WriteString("The code expires in 10 minutes and can be used once.\r\n\r\n")
	builder.WriteString(fmt.Sprintf(
		"Recovery cannot complete before %s (%d hours after the request). The waiting period cannot be shortened.\r\n\r\n",
		message.ExecuteAfter.UTC().Format(time.RFC1123),
		message.DelayHours,
	))
	builder.WriteString("If you did not request recovery, cancel it from any signed-in Syncter device. Never share this code.\r\n")
	return []byte(builder.String()), nil
}

func isRecoveryOTP(value string) bool {
	if len(value) != 8 {
		return false
	}
	for _, character := range value {
		if character < '0' || character > '9' {
			return false
		}
	}
	return true
}

func isLoopbackRecoverySMTPHost(host string) bool {
	if strings.EqualFold(strings.TrimSpace(host), "localhost") {
		return true
	}
	ip := net.ParseIP(strings.TrimSpace(host))
	return ip != nil && ip.IsLoopback()
}
