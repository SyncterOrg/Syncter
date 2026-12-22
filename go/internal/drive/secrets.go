package drive

// Secrets keeps the drive secret in the platform's secure storage. The value
// is held only until the drive is turned off.
type Secrets interface {
	// Load returns the stored secret; ok is false when none is stored.
	Load() (secret string, ok bool, err error)
	Save(secret string) error
	Delete() error
}
