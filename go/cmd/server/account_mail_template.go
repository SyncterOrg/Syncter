package main

import (
	"bytes"
	_ "embed"
	"encoding/base64"
	"html/template"
	"mime/multipart"
	"mime/quotedprintable"
	"net/mail"
	"net/textproto"
	"net/url"
	"slices"
	"strings"
	"time"

	"github.com/google/uuid"
)

//go:embed account_mail.html
var accountMailHTML string

// The logo travels inside each mail, so that opening one asks no server for a picture.
//
//go:embed account_mail_logo.png
var accountMailLogo []byte

var accountMailTemplate = template.Must(template.New("mail").Parse(accountMailHTML))

// accountMailTone is a role colour of DESIGN.md, for the light and the dark canvas.
type accountMailTone struct{ Light, Dark string }

var (
	mailToneDevice = accountMailTone{"#3468E8", "#7DB2FF"}
	mailToneCloud  = accountMailTone{"#2F7BF6", "#8AD1FF"}
	mailToneGreen  = accountMailTone{"#059669", "#6EE7B7"}
	mailToneAmber  = accountMailTone{"#F59E0B", "#FCD34D"}
	mailToneRose   = accountMailTone{"#E11D48", "#FDA4AF"}
	mailToneTeal   = accountMailTone{"#0D9488", "#5EEAD4"}
)

// accountMailLook is the headline and the colour of one mail.
type accountMailLook struct {
	Title string
	accountMailTone
}

// accountMailLooks has an entry for each code purpose, for the invite and for each
// alert kind.
var accountMailLooks = map[string]accountMailLook{
	accountOTPPurposeSignupVerify:    {"Confirm your email", mailToneDevice},
	accountOTPPurposeMFAEmail:        {"Your sign-in code", mailToneDevice},
	accountOTPPurposePasswordReset:   {"Reset your password", mailToneTeal},
	accountOTPPurposeStartOver:       {"Start over with new keys", mailToneTeal},
	accountOTPPurposeWorkspaceInvite: {"You are invited", mailToneDevice},

	alertNewDeviceSignIn:         {"New device signed in", mailToneDevice},
	alertPasswordChanged:         {"Password changed", mailToneAmber},
	alertRecoveryStarted:         {"Password reset started", mailToneTeal},
	alertRecoveryCancelled:       {"Password reset cancelled", mailToneGreen},
	alertRecoveryFinished:        {"Password was reset", mailToneTeal},
	alertTwoFactorChanged:        {"Two-factor sign-in changed", mailToneAmber},
	alertBackupKeyExported:       {"Backup key exported", mailToneAmber},
	alertFailedSignIns:           {"Failed sign-in attempts", mailToneRose},
	alertNewShare:                {"New share created", mailToneCloud},
	alertKeysHandedOver:          {"Keys sent to a new device", mailToneTeal},
	alertKeysStartedOver:         {"New keys were made", mailToneTeal},
	alertEarlierDevicesSignedOut: {"Earlier devices signed out", mailToneAmber},
	alertCompanySignInChanged:    {"Company sign-in changed", mailToneAmber},
	accountDeleteAlertKind:       {"Account deleted", mailToneRose},
}

type accountMailFact struct{ Label, Value string }

// accountMail is one mail. The HTML part is made from Body, so that both parts say the
// same: a line that is the Code or the Link is shown as such, the lines about the device,
// the city and the time become a table, and what comes after these is set apart.
type accountMail struct {
	Kind    string
	Subject string
	Body    string
	Code    string
	Link    string
}

func (m accountMail) html(to string) ([]byte, error) {
	look, ok := accountMailLooks[m.Kind]
	if !ok {
		look = accountMailLook{m.Subject, mailToneDevice}
	}
	view := struct {
		accountMail
		accountMailLook
		To, Server string
		Lead, Note []string
		Facts      []accountMailFact
	}{accountMail: m, accountMailLook: look, To: to}
	if base, err := accountPublicBaseURL(); err == nil {
		if address, err := url.Parse(base); err == nil {
			view.Server = address.Host
		}
	}
	after := false
	for line := range strings.Lines(m.Body) {
		line = strings.TrimSpace(line)
		label, value, _ := strings.Cut(line, ": ")
		switch {
		case line == "":
		case line == m.Code, line == m.Link:
			after = true
		case label == "Device", label == "Approximate city", label == "Time":
			view.Facts = append(view.Facts, accountMailFact{label, value})
			after = true
		case after:
			view.Note = append(view.Note, line)
		default:
			view.Lead = append(view.Lead, line)
		}
	}
	var out bytes.Buffer
	err := accountMailTemplate.Execute(&out, view)
	return out.Bytes(), err
}

// message is the whole mail: a plain text part, and an HTML part that comes with its logo.
// All of it is encoded, so a name in the text cannot add headers or parts.
func (m accountMail) message(from, to string) ([]byte, error) {
	page, err := m.html(to)
	if err != nil {
		return nil, err
	}
	domain := "localhost"
	if sender, err := mail.ParseAddress(from); err == nil {
		domain = sender.Address[strings.LastIndex(sender.Address, "@")+1:]
	}
	var out, rich bytes.Buffer
	withLogo := multipart.NewWriter(&rich)
	if err := accountMailTextPart(withLogo, "text/html", page); err != nil {
		return nil, err
	}
	logo, err := withLogo.CreatePart(textproto.MIMEHeader{
		"Content-Type":              {"image/png"},
		"Content-Transfer-Encoding": {"base64"},
		"Content-Disposition":       {`inline; filename="syncter.png"`},
		"Content-ID":                {"<logo>"},
	})
	if err != nil {
		return nil, err
	}
	for line := range slices.Chunk([]byte(base64.StdEncoding.EncodeToString(accountMailLogo)), 76) {
		if _, err := logo.Write(append(line, "\r\n"...)); err != nil {
			return nil, err
		}
	}
	if err := withLogo.Close(); err != nil {
		return nil, err
	}

	parts := multipart.NewWriter(&out)
	out.WriteString("From: " + from + "\r\n" +
		"To: " + to + "\r\n" +
		"Subject: " + accountMailSubject(m.Subject) + "\r\n" +
		"Date: " + time.Now().Format(time.RFC1123Z) + "\r\n" +
		"Message-ID: <" + uuid.NewString() + "@" + domain + ">\r\n" +
		"Auto-Submitted: auto-generated\r\n" +
		"MIME-Version: 1.0\r\n" +
		"Content-Type: multipart/alternative; boundary=" + parts.Boundary() + "\r\n\r\n")
	if err := accountMailTextPart(parts, "text/plain", []byte(m.Body+"\n")); err != nil {
		return nil, err
	}
	related, err := parts.CreatePart(textproto.MIMEHeader{
		"Content-Type": {`multipart/related; type="text/html"; boundary=` + withLogo.Boundary()},
	})
	if err != nil {
		return nil, err
	}
	if _, err := related.Write(rich.Bytes()); err != nil {
		return nil, err
	}
	if err := parts.Close(); err != nil {
		return nil, err
	}
	return out.Bytes(), nil
}

func accountMailTextPart(parts *multipart.Writer, kind string, body []byte) error {
	part, err := parts.CreatePart(textproto.MIMEHeader{
		"Content-Type":              {kind + "; charset=UTF-8"},
		"Content-Transfer-Encoding": {"quoted-printable"},
	})
	if err != nil {
		return err
	}
	encoder := quotedprintable.NewWriter(part)
	if _, err := encoder.Write(body); err != nil {
		return err
	}
	return encoder.Close()
}
