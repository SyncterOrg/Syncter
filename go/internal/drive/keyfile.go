package drive

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// keyFileName is the one private key file on Linux, shared with the app's
// background key. Its values are a JSON object; the app writes the same file.
const keyFileName = "syncter-background-key.json"

// secretKey is this value's key in the shared file.
const secretKey = "syncter.drive.secret"

// keyFileSecrets keeps the secret in the shared key file. The write takes the
// same record lock on <file>.lock that the app takes, so a read-merge-write
// by either side keeps the other's values.
type keyFileSecrets struct {
	dir string
	// lock takes the record lock on f and returns its release.
	lock func(f *os.File) (func(), error)
}

func (s keyFileSecrets) path() string { return filepath.Join(s.dir, keyFileName) }

func (s keyFileSecrets) Load() (string, bool, error) {
	values, err := readKeyFile(s.path())
	if err != nil {
		return "", false, err
	}
	raw, ok := values[secretKey]
	if !ok {
		return "", false, nil
	}
	var secret string
	if err := json.Unmarshal(raw, &secret); err != nil || secret == "" {
		return "", false, errors.New("the drive secret is damaged")
	}
	return secret, true, nil
}

func (s keyFileSecrets) Save(secret string) error {
	value, err := json.Marshal(secret)
	if err != nil {
		return err
	}
	return s.update(func(values map[string]json.RawMessage) {
		values[secretKey] = value
	})
}

func (s keyFileSecrets) Delete() error {
	return s.update(func(values map[string]json.RawMessage) {
		delete(values, secretKey)
	})
}

// update reads the shared file under its lock, applies change and replaces
// the file atomically. A file that cannot be parsed is left as it is.
func (s keyFileSecrets) update(change func(map[string]json.RawMessage)) error {
	if err := os.MkdirAll(s.dir, 0o700); err != nil {
		return err
	}
	lock, err := os.OpenFile(s.path()+".lock", os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return err
	}
	defer lock.Close()
	unlock, err := s.lock(lock)
	if err != nil {
		return err
	}
	defer unlock()

	values, err := readKeyFile(s.path())
	if err != nil {
		return err
	}
	change(values)
	if len(values) == 0 {
		err := os.Remove(s.path())
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		return nil
	}
	data, err := json.Marshal(values)
	if err != nil {
		return err
	}
	return writeFileAtomic(s.path(), data)
}

// readKeyFile returns the shared file's values. A missing file is empty; a
// file that is not a JSON object is an error, never empty.
func readKeyFile(path string) (map[string]json.RawMessage, error) {
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return map[string]json.RawMessage{}, nil
	}
	if err != nil {
		return nil, fmt.Errorf("read key file: %w", err)
	}
	values := map[string]json.RawMessage{}
	if err := json.Unmarshal(data, &values); err != nil {
		return nil, errors.New("the key file is damaged")
	}
	if values == nil {
		values = map[string]json.RawMessage{}
	}
	return values, nil
}
