package main

import (
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/recoverykms"
)

// recoveryKMSProvider lazily loads the deployment KMS from the environment. The
// private key is deliberately not a field on SyncServer so that adding Cloud
// Recovery does not require changing main.go's server construction. Every
// recovery handler calls (s *SyncServer).recoveryKMS and fails closed when it
// returns an error.
//
// A future production deployment should replace recoverykms.NewFromEnv with a
// PKCS#11/HSM-backed client while keeping this provider seam. The HSM client
// would never expose private key bytes to this process.
var recoveryKMSProvider = struct {
	mu     sync.Mutex
	loaded bool
	kms    *recoverykms.KMS
	err    error
}{}

// recoveryKMS returns the configured KMS or an error. It never generates a key
// when RECOVERY_KMS_PRIVATE_KEY_B64 is absent: silently rotating to a new key
// would strand every existing escrow blob.
func (s *SyncServer) recoveryKMS() (*recoverykms.KMS, error) {
	recoveryKMSProvider.mu.Lock()
	defer recoveryKMSProvider.mu.Unlock()

	if !recoveryKMSProvider.loaded {
		kms, err := recoverykms.NewFromEnv()
		recoveryKMSProvider.kms = kms
		recoveryKMSProvider.err = err
		recoveryKMSProvider.loaded = true
	}

	if recoveryKMSProvider.kms == nil {
		if recoveryKMSProvider.err != nil {
			return nil, recoveryKMSProvider.err
		}
		return nil, recoverykms.ErrKeyNotConfigured
	}
	return recoveryKMSProvider.kms, nil
}

// installRecoveryKMSForTest replaces the global KMS provider for a test and
// returns a restore function. Passing nil models an unavailable KMS. Tests must
// call the restore function (usually via t.Cleanup) so packages do not leak
// keys or configuration between tests.
func installRecoveryKMSForTest(kms *recoverykms.KMS) (restore func()) {
	recoveryKMSProvider.mu.Lock()
	previous := struct {
		loaded bool
		kms    *recoverykms.KMS
		err    error
	}{
		loaded: recoveryKMSProvider.loaded,
		kms:    recoveryKMSProvider.kms,
		err:    recoveryKMSProvider.err,
	}

	recoveryKMSProvider.loaded = true
	recoveryKMSProvider.kms = kms
	recoveryKMSProvider.err = nil
	if kms == nil {
		recoveryKMSProvider.err = recoverykms.ErrKeyNotConfigured
	}
	recoveryKMSProvider.mu.Unlock()

	return func() {
		recoveryKMSProvider.mu.Lock()
		recoveryKMSProvider.loaded = previous.loaded
		recoveryKMSProvider.kms = previous.kms
		recoveryKMSProvider.err = previous.err
		recoveryKMSProvider.mu.Unlock()
	}
}

// resetRecoveryKMSForTest clears the cached provider so the next call re-reads
// the environment. Useful for exercising the missing-key path.
func resetRecoveryKMSForTest() {
	recoveryKMSProvider.mu.Lock()
	recoveryKMSProvider.loaded = false
	recoveryKMSProvider.kms = nil
	recoveryKMSProvider.err = nil
	recoveryKMSProvider.mu.Unlock()
}
