//go:build !js

package engine

import "testing"

func TestValidateRestoreRequest(t *testing.T) {
	valid := restoreRequest{
		SnapshotID:  "abc",
		Destination: "/tmp/restore",
		Overwrite:   "if-changed",
	}
	if err := validateRestoreRequest(valid); err != nil {
		t.Fatalf("valid request rejected: %v", err)
	}

	cases := []struct {
		name string
		req  restoreRequest
		code string
	}{
		{
			name: "missing destination",
			req:  restoreRequest{SnapshotID: "abc"},
			code: "INVALID_INPUT",
		},
		{
			name: "bad overwrite",
			req: restoreRequest{
				SnapshotID: "abc", Destination: "/tmp/restore", Overwrite: "sometimes",
			},
			code: "INVALID_OVERWRITE",
		},
		{
			name: "delete without confirm",
			req: restoreRequest{
				SnapshotID: "abc", Destination: "/tmp/restore", Delete: true,
			},
			code: "CONFIRM_DELETE_REQUIRED",
		},
		{
			name: "delete at root",
			req: restoreRequest{
				SnapshotID: "abc", Destination: "/", Delete: true, ConfirmDelete: true,
			},
			code: "UNSAFE_DESTINATION",
		},
	}
	for _, test := range cases {
		t.Run(test.name, func(t *testing.T) {
			err := validateRestoreRequest(test.req)
			if err == nil || restoreValidationCode(err) != test.code {
				t.Fatalf("error = %v, code = %q; want %q", err, restoreValidationCode(err), test.code)
			}
		})
	}
}
