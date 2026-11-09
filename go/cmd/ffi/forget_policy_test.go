//go:build !js

package main

import (
	"testing"

	"github.com/restic/restic/pkg/client_adapter"
)

func TestValidateExpirePolicy(t *testing.T) {
	tests := []struct {
		name    string
		policy  client_adapter.ExpirePolicy
		wantErr bool
	}{
		{
			name:    "all zero is rejected",
			policy:  client_adapter.ExpirePolicy{},
			wantErr: true,
		},
		{
			name:    "last only is valid",
			policy:  client_adapter.ExpirePolicy{Last: 1},
			wantErr: false,
		},
		{
			name:    "daily only is valid",
			policy:  client_adapter.ExpirePolicy{Daily: 7},
			wantErr: false,
		},
		{
			name: "full policy is valid",
			policy: client_adapter.ExpirePolicy{
				Last:    5,
				Hourly:  24,
				Daily:   7,
				Weekly:  4,
				Monthly: 6,
				Yearly:  2,
			},
			wantErr: false,
		},
		{
			name:    "negative count keeps all and is valid",
			policy:  client_adapter.ExpirePolicy{Last: -1},
			wantErr: false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			err := validateExpirePolicy(tt.policy)
			if tt.wantErr && err == nil {
				t.Fatalf("validateExpirePolicy(%+v) = nil, want error", tt.policy)
			}
			if !tt.wantErr && err != nil {
				t.Fatalf("validateExpirePolicy(%+v) = %v, want nil", tt.policy, err)
			}
		})
	}
}
