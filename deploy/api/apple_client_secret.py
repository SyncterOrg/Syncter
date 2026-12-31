#!/usr/bin/env python3
"""Print a new APPLE_CLIENT_SECRET for Sign in with Apple. It is valid for 180 days.

  deploy/api/apple_client_secret.py <AuthKey.p8> <key ID> <team ID> <client ID>

Apple allows six months at most, so make a new one before that. Needs openssl. The key
file stays outside of Git, and the output is a secret too: send it into the server's
.env, not to the screen (docs/sync-server.md, "Sign in with Apple").
"""

import base64
import json
import subprocess
import sys
import time


def encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def plain_signature(der: bytes) -> bytes:
    """openssl writes r and s as ASN.1 numbers, a token wants 32 bytes for each."""
    out, at = b"", 2
    for _ in range(2):
        size = der[at + 1]
        number = int.from_bytes(der[at + 2 : at + 2 + size], "big")
        out += number.to_bytes(32, "big")
        at += 2 + size
    return out


def main() -> None:
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    key_file, key_id, team_id, client_id = sys.argv[1:]
    now = int(time.time())
    claims = {
        "iss": team_id,
        "iat": now,
        "exp": now + 180 * 24 * 3600,
        "aud": "https://appleid.apple.com",
        "sub": client_id,
    }
    parts = [{"alg": "ES256", "kid": key_id}, claims]
    text = ".".join(encode(json.dumps(p, separators=(",", ":")).encode()) for p in parts)
    der = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", key_file],
        input=text.encode(),
        stdout=subprocess.PIPE,
        check=True,
    ).stdout
    print(f"{text}.{encode(plain_signature(der))}")


if __name__ == "__main__":
    main()
