package account

// Alert is a security alert as this device lists it. RefID is the handover id
// for alerts about a key handover, and it is the target of "This wasn't me".
type Alert struct {
	ID         string `json:"id"`
	Kind       string `json:"kind"`
	DeviceName string `json:"deviceName"`
	City       string `json:"city"`
	RefID      string `json:"refId,omitempty"`
	CreatedAt  string `json:"createdAt"`
	Read       bool   `json:"read"`
}

// AlertList is the alert list for this device, newest first.
type AlertList struct {
	Alerts      []Alert `json:"alerts"`
	UnreadCount int     `json:"unreadCount"`
}

// Alerts lists the alerts this device has not caused.
func (s *Service) Alerts() (AlertList, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out AlertList
	if err := s.authed("GET", "/accounts/alerts", nil, &out); err != nil {
		return AlertList{}, err
	}
	if out.Alerts == nil {
		out.Alerts = []Alert{}
	}
	return out, nil
}

// MarkAlertsRead marks the given alerts read on this device. An empty list
// marks every listed alert read. It returns how many changed.
func (s *Service) MarkAlertsRead(ids []string) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if ids == nil {
		ids = []string{}
	}
	var resp struct {
		Marked int `json:"marked"`
	}
	if err := s.authed("POST", "/accounts/alerts/read", map[string][]string{"ids": ids}, &resp); err != nil {
		return 0, err
	}
	return resp.Marked, nil
}

// ReportBackupKeyExport tells the server that a backup key left Syncter. The
// server cannot see exports, so the app reports each one it makes.
func (s *Service) ReportBackupKeyExport() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.authed("POST", "/accounts/alerts/backup-key-export", nil, nil)
}
