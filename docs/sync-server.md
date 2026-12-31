# Sync Server

The sync server lives in [`go/cmd/server/`](../go/cmd/server).

It uses:

- SQLite via Gorm, or PostgreSQL through `DATABASE_URL`
- JWT-based auth
- account and workspace key bundles, locked on the devices; the server cannot open them

## What the server owns

- account signup, sign-in, and session refresh, bound to each device
- social sign-in with Google, Apple, Microsoft and GitHub
- one-click OAuth brokering with the server's own apps
- file shares, locked on the sharing device
- embedded web asset serving

## What the server does not own

- running backups
- running restores
- direct repository access for the native app

Those operations stay in the FFI and Wasm adapter layer.

## Main route groups

From [`main.go`](../go/cmd/server/main.go):

- `/api/v1/accounts/*` (sign-in, sessions, devices, keys, social sign-in)
- `/api/v1/auth/mfa*` (second factor)
- `/api/v1/workspaces*`
- `/api/v1/oauth/*`
- `/api/v1/shares*`
- `/api/v1/health`

Every other path serves the embedded web app. The server has no route that opens
files or backups on the machine it runs on.

## Accounts, devices and sessions

Sign-in lives under `/api/v1/accounts/*`. Every access token carries a device
id; a token without one is refused as `Invalid token`.

- **Sign-in key.** Email users derive a sign-in key from their password on the
  device with Argon2id. `POST /api/v1/accounts/kdf` returns the salt and the
  parameters for an email. Unknown emails get stable, made-up values, so the
  endpoint does not reveal accounts. The server stores a bcrypt hash of the
  sign-in key. No password reaches the server in this flow.
- **Sign-up** (`POST /api/v1/accounts/signup`) registers the first device in
  the same call. The account starts unverified. A 6-digit code is emailed; it
  is confirmed at `POST /api/v1/accounts/email/confirm`.
- **Second devices.** An unverified account cannot sign in on another device.
- **First proof of an address.** Anybody can sign up with somebody else's address.
  When a password reset or a company sign-in proves the address of an account that
  never confirmed it, everything set up before that stops opening the account: all
  earlier devices are signed out (`session_ended`, nothing is wiped), social
  sign-ins whose provider did not verify the address are unlinked, and the
  authenticator and the tap step are turned off, unless the reset also passed the
  authenticator or a backup code. The devices keep their local backups and keys. Key
  bundles are never touched. The account gets the alert
  `earlier_devices_signed_out`.
- **A wipe needs a stored record.** `device_wipe_required` is answered only when the
  database says that another device signed this one out, or that its account was
  deleted. A device the server does not know gets `session_ended`: the database may
  have been lost or restored from an older backup. The device then keeps its keys, and
  the person signs in again. A database error answers 500 (`session_check_failed`, or
  `sign_in_failed` at sign-in), and the device tries again later.
- **Devices of a deleted account.** The deletion keeps one `DeletedDevice` row for each
  device that may still have keys: a SHA-256 hash of the random device ID and the date.
  It has no address, no name and no account ID. The clean-up removes it after 180 days.
  A session lasts at most 30 days after its last use, but a computer that was off for
  months still asks the server when it starts, and is then told to wipe itself.
- **A server that lost data gets it back from the devices.** After `session_ended` a
  device keeps its keys, and its backups go on. When the person signs in again, the
  device merges the keys it has into the account's key bundle, and the newest change of
  each entry wins. Backup keys of a workspace that the server no longer knows move into
  the personal bundle. When the account itself is gone, the person creates it again with
  the same address, on such a device or on another one. The devices take the new account
  as their own because the server and the address are the same. A copy without unsent
  changes that the server last confirmed more than 30 days ago is merged only when the
  server is behind it or the account was created again: it could bring back entries that
  were deleted meanwhile.
- **Sessions.** Access tokens last 15 minutes and carry the device id. Refresh
  tokens work only with the device's Ed25519 signing key: the device asks for a
  challenge (`POST /api/v1/accounts/session/challenge`), signs it and sends
  the signature with its refresh token to `POST /api/v1/accounts/session/refresh`.
  Challenges last 60 seconds and are stored in the database, so several server
  instances can share one database. Each challenge works once, and each refresh
  token is replaced on use. A refresh token stays valid for 30 days after its
  last use. Only hashes of refresh tokens and challenges are stored.
- **Retries and reuse.** A token that was just replaced still works for one minute, for
  the same device only. A retry after a lost response gets a fresh pair, and so does a
  second program on the device that renews at the same moment. The minute counts from
  the replacement, so using the token again does not prolong it, and every use needs the
  device's signature like any other renewal. Using a replaced token after that ends the
  device's session: its refresh tokens are cleared, its access token fails with
  `session_ended`, and the device must sign in again. Nothing is wiped and no alert is
  sent.
- **Sign out this device.** `POST /api/v1/accounts/session/sign-out` ends the
  session of the device that calls it and deletes that device's copy of the key
  bundle. The device clears its own keys. It is not marked for wipe, and no keys
  or storage logins are replaced. The device is revoked, so it leaves the
  Devices list.
- **Sign-in length.** A workspace policy can cap how long a device stays signed
  in before it must sign in again. The limit counts from the device's last
  sign-in, not its last refresh, and the refresh token ends when the limit does.
  When it has passed, the refresh fails with `session_ended`.
- **Workspace device rules.** Sign-in on a new device is refused with
  `device_limit_reached` when the account already has as many devices as a
  workspace allows, and with `web_app_blocked` for the web app when a workspace
  blocks it. The strictest rule across the account's workspaces applies.
- **Devices.** `GET /api/v1/accounts/devices` lists the devices of an account
  with their last activity and city name (the server stores the city only).
  `PATCH /api/v1/accounts/devices/{id}` renames one. `POST
  /api/v1/accounts/devices/{id}/sign-out` revokes another device and deletes its
  copy of the key bundle. The device wipes itself on its next request, which
  fails with `device_wipe_required`.
- **Signing out another device replaces backup keys.** The sign-out route only
  ends the session. The device that signs the other one out writes the time into
  the key bundle (`signedOutAt`, the newer time wins on merge). Every personal backup
  whose access key is older than that time gets a new key. A device replaces the
  keys of the backups it can reach: those at a storage it has the login for, and
  those on its own disk. A backup on another device's own disk waits for that
  device. A failed or locked backup is tried again at the next account pass.
  Signing out the device in hand does not replace keys. The new key is stored in
  the account before the old keys leave the backup, and every other password key
  of the backup is removed, including keys added by hand. The inner restic key
  never changes. Signing out does not change storage logins.
- **Device city.** Set `GEOIP_CITY_DB` to a DB-IP Lite city database file
  (`.mmdb`) to fill in the city of each device. Download the free city file from
  <https://db-ip.com/db/lite.php> and update it monthly. Without the setting, or
  when the file cannot be opened, cities stay empty. Only the city name is
  stored. The internet address is neither stored nor logged. City data: IP
  geolocation by DB-IP (https://db-ip.com).
- **Limits by address.** The limits named "per IP" below count the address of the
  caller. IPv6 callers count per /64 network. Behind a reverse proxy set
  `TRUST_PROXY=true`: the server then reads the last entry of `X-Forwarded-For`,
  and only when the request comes from a loopback or private address. Without a
  proxy in front, leave it `false`.
- **Clean-up.** At start and every hour the server removes `access_logs` entries
  older than 90 days, `DeletedDevice` rows older than 180 days, alerts older than a
  year, reports about shares older than a year, emailed codes a day after they expired, shares that ended, unfinished uploads,
  and storage sign-ins that were never finished.
- **Request bodies.** A JSON body has at most 8 MiB and 2 minutes to arrive. The content
  of a share has its own limit.

## Key bundle and locked copies

All of an account's keys live in one locked **key bundle**. The server stores
the bundle as opaque ciphertext and cannot open it. Writes are compare-and-set on
its generation.

- `GET /api/v1/accounts/keys` returns the bundle and the device copy for the
  calling device (`deviceCopy` is `null` until another device approves it).
  404 `bundle_not_found` when the account has no bundle yet.
- `PUT /api/v1/accounts/keys` replaces the bundle. Send the generation you read
  (0 for the first write). A stale generation gets 409 `generation_conflict`
  with the current `generation`. The first write also sends the account's
  X25519 public key (`accountPublicKey`, base64 of 32 bytes) and a
  `recoveryCopy` (`{"wrappedKey": ...}`); without both the write fails with
  400 `account_key_invalid` or `recovery_copy_required`. Later writes may send a
  new `accountPublicKey`. Team members use this key to receive shared keys.
- The recovery copy can be replaced but never deleted (409
  `recovery_copy_required`). Signing out a device deletes only that device's
  copy, so the account always keeps a way to open its keys.
- Key bundle, copy, team key and audit key writes are limited to 30 requests a
  minute per IP (429 `rate_limited`). Set `SYNC_SERVER_KEY_WRITE_LIMIT` to change
  the number; it must be a whole number of 1 or more, or the server does not
  start. The test suite in `go/tests/accounts` sets it high.
- Locked copies: one per way to open the bundle. `PUT
  /api/v1/accounts/keys/copies` adds or replaces one, identified by `kind` and
  `subject`. Kinds: `password` (with its Argon2id `kdf`), `device` (subject is the
  device id), `recovery`, `passkey` and `security_key` (subject is the credential
  id, with a `salt` of 16 to 64 bytes). `GET
  /api/v1/accounts/keys/copies/{kind}` reads one (`subject` as a query parameter
  for passkeys and security keys). `DELETE` removes one; the last copy cannot be
  deleted (409 `last_copy`).
- Only an account with a confirmed email reaches these endpoints, and only a
  device session may use them (`device_session_required` otherwise).
- **Start over.** When every way to open the keys is gone, `POST
  /api/v1/accounts/keys/start-over/code` emails an 8-digit code (60 seconds
  between sends). `POST /api/v1/accounts/keys/start-over` with `code`,
  `ciphertext`, `accountPublicKey`, `recoveryCopy` and `copies` (which must
  include this device's `device` copy) starts a new bundle. The current bundle
  and its copies are kept as previous keys, not deleted. When TOTP is on, also
  send `mfaMethod` (`totp` or `recovery_code`) and `mfaCode`. The account's
  team key copies are removed, because they are locked to the old account key.
  Refused with 409 `other_device_signed_in` while another signed-in device holds
  a device copy. `GET /api/v1/accounts/keys/previous` lists the kept bundles
  with their copies, newest first (10 calls a minute per IP). An account can start
  over 5 times in 24 hours (429 `rate_limited`, the code is not spent); one request
  takes at most 100 copies.

## Password change, reset and key handover

Email accounts with a device sign-in key change or reset their password without
losing their keys.

- **Change.** `POST /api/v1/accounts/password/change` (device session, confirmed
  email) takes `currentSignInKey`, the new `signInKey`, the new `kdf` and
  `passwordCopy` (`{"wrappedKey": ...}`). The sign-in key, its KDF and the
  password copy change in one transaction. `generation` (the bundle generation
  the app read) is required: without it the answer is 400 `generation_required`.
  A different stored generation answers 409 `generation_conflict`. Other devices
  stay signed in. A wrong current key answers 401 `invalid_credentials`.
- **Change after "This wasn't me".** The device that answered "This wasn't me"
  gets a one-time grant that lasts 15 minutes. With that device, `currentSignInKey`
  may be left out: the grant stands in for it and is spent by the change. A
  missing grant answers 400 `current_key_required`, a used one 409 `grant_used`,
  and an expired one 410 `grant_expired`. A refused change does not spend it.
- **Reset.** `POST /api/v1/accounts/password/reset/code` with `email` emails a
  8-digit code, valid 10 minutes, with a 60-second cooldown. It answers the same
  for every address. `POST /api/v1/accounts/password/reset` takes `email`,
  `code`, the new `signInKey` and `kdf`. When two-factor sign-in is on, also send
  `mfaMethod` (`totp`, `recovery_code` or `email`) and `mfaCode` for `totp` and
  `recovery_code`. An `email` method uses the reset code itself as the second
  factor, so a lost authenticator can be replaced with email access. A missing
  second factor answers 401 `mfa_required`. The reset does not sign in. One address
  can send 20 resets a minute (429 `rate_limited`).
- **Old password copy.** A reset deletes the password copy, which was locked with
  the old password. The new password copy is made by the device after its next
  sign-in.
- **Key handover.** A reset opens a handover that lasts 1 hour: the next sign-in
  must come inside it, or the device gets no keys. The sign-in attaches its device,
  and the handover then waits up to 7 days for another device to send the keys, or
  until someone taps "This wasn't me". The receiving device reads its handover id
  and expiry (`handover`: `{"id", "expiresAt"}`) from `GET
  /api/v1/accounts/keys` while it waits. Other signed-in devices see it in `GET
  /api/v1/accounts/key-handovers` (device id, device name, platform and the
  device's X25519 wrapping key). A device that holds the keys seals a device copy
  for the receiving device with `POST
  /api/v1/accounts/key-handovers/{id}/copy` (`{"wrappedKey": ...}`). The copy is
  stored only for the receiving device, only while the handover is pending and
  inside its window (410 `handover_expired` after it). The receiving device sees
  its copy in `GET /api/v1/accounts/keys` as `deviceCopy`. The device that
  receives the keys cannot send them to itself (403 `handover_own_device`).
- **Which accounts can reset.** Accounts with a password, accounts made by company
  sign-in (unless a workspace requires it for the address), accounts from before the
  device sign-in key, and every account whose address was never confirmed. An account
  made with a social provider has no password; its code is never sent, and the answer
  is the same as for an unknown address.
- **This wasn't me.** `POST /api/v1/accounts/key-handovers/{id}/not-me` from any
  other device signs out the receiving device: it is revoked, marked for wipe and
  loses its device copy. The handover is cancelled and a recovery-cancelled alert
  is recorded. The device wipes itself on its next request. The device that
  answered gets the one-time password change grant described above. It works while
  the handover is open and for 7 days after the keys were sent; after that it
  answers 409 `handover_resolved`. The device that holds an unused grant may ask
  again and gets the same answer, so its app can open the page for the new password
  once more.

## Security alerts

Security events are stored per account and emailed to it. Each device of the
account lists the events of the other devices in `GET /api/v1/accounts/alerts`
(`unreadCount` and, for each alert, `kind`, `deviceName`, `city`, `createdAt`,
`read` and `refId`). `POST /api/v1/accounts/alerts/read` with `ids` marks alerts
read for that device; without `ids` it marks every listed alert. The app reports
a backup key export with `POST /api/v1/accounts/alerts/backup-key-export`.

Events: new device sign-in, password change, recovery started, recovery
cancelled, recovery finished, two-factor change (TOTP or email turned on or off),
backup key export, five failed sign-ins in an hour (an alert at the fifth), new
share, keys handed to a new device, keys started over (`keys_started_over`, sent to
the other devices), earlier devices signed out because the address was proven for
the first time (`earlier_devices_signed_out`), and, for the Owner of a workspace, a
change of its company sign-in (`company_sign_in_changed`). Anybody can ask for reset
codes, so "recovery started" comes at most once in 24 hours. A reset alert and a
handover alert carry the handover id in `refId`. The alert email subjects and bodies
are kept in one table in the server code. The server stores no secrets in an alert:
no key, password or code. A failed save or mail send is logged and never fails the
action. The mail is sent after the answer, so a slow mail server never holds up a
request.

## Device approval

A new device that has signed in but has no device copy asks an existing device
to approve it.

- The new device calls `POST /api/v1/accounts/device-approvals`. It gets a
  2-digit number back and nothing else about the choices. A new request replaces
  its earlier ones.
- Other devices of the account list the pending requests at `GET
  /api/v1/accounts/device-approvals`. Each one shows the device name, platform,
  city, request time, the device id (`deviceId`), the device's X25519 key
  (`wrappingPublicKey`, which the approver seals the device copy to) and three
  numbers in random order. The list does not say which number is right.
- The approver answers once: `POST
  /api/v1/accounts/device-approvals/{id}/respond` with `{"number": "47"}` for
  the number shown on the new device, or `{"notMe": true}`. Any other answer
  denies the request. A device cannot answer its own request.
- After approval, the approver uploads a device copy for the new device with
  `PUT /api/v1/accounts/keys/copies`.
- The new device polls `GET /api/v1/accounts/device-approvals/{id}`. Its status
  is `pending`, `approved`, `denied` or `expired`, and it carries `deviceCopy`
  once the copy is delivered.
- Requests expire after 5 minutes (410 `approval_expired` when answered late).
- Limits per IP per minute: 5 requests to create, 10 to respond, 60 to poll
  (429 `rate_limited`).
- **Database.** `DATABASE_URL` set to a `postgres://` or `postgresql://` URL
  selects PostgreSQL. Otherwise the server uses SQLite at `DB_PATH`. The URL is
  never logged.

## Second steps and tap sign-in

Each account can turn on these second steps for sign-in: an authenticator
app (`totp`), an email code (`email`), a tap on another device (`device`), a passkey
or security key (`passkey`) and backup codes (`recovery_code`, offered while another
step is on).

- **Emailed code as the way back.** When any second step is on, the `methods` of a
  sign-in always end with `email`, also when the email step is not turned on. A
  person who lost the authenticator, the passkey or the other device gets in with a
  code from the mailbox.
- **Changing the steps.** The first step turns on with the session alone. While any
  step is on, starting an authenticator app (`POST /api/v1/auth/mfa/totp/setup`),
  turning on the tap (`POST /api/v1/auth/mfa/device/enable`), adding a passkey or
  security key (`POST /api/v1/accounts/passkeys/register/begin`), turning a step off
  (`POST /api/v1/auth/mfa/{totp,email,device}/disable`), making new backup codes (`POST
  /api/v1/auth/mfa/recovery-codes/regenerate`) and removing a passkey (`DELETE
  /api/v1/accounts/passkeys/{id}`) need `{"code"}` in the body: an authenticator
  code, a backup code or an emailed code, whichever step is being changed. For an
  emailed code call `POST /api/v1/auth/mfa/email/send` first. Without a code the
  answer is 403 `second_step_required` with the `methods` that work for this
  account; a wrong code is 401 `invalid_code`; more than 10 tries in 15 minutes
  answer 429 `too_many_attempts`. The email step (`POST
  /api/v1/auth/mfa/email/enable`) always takes the emailed code, which is one of the
  codes above, so it needs no second one; its tries count too while a step is on.
- **Codes at sign-in.** Authenticator and backup codes have their own limit of 10 tries in
  15 minutes for each account (429 `too_many_attempts`), over all sign-ins and addresses.
  The emailed code, the tap and a passkey still work then.
- **Started before the first step.** An authenticator setup or a passkey request that
  was started while no step was on cannot be finished once one is: 400
  `totp_setup_required` and 400 `passkey_ceremony_invalid`. Start it again with a code.
- **One use.** An authenticator code works once. A reset and a start over do not use
  it up, because they also spend an emailed code.
- **Tap on another device (`device`).** Turned on at `POST
  /api/v1/auth/mfa/device/enable`. Turning it on needs another device that can
  answer, else 409 `second_device_required` ("Sign in on another device first.").
  The step is offered at sign-in only while another signed-in device can answer.
- **Tap flow.** The new device calls `POST /api/v1/accounts/login/tap` with
  `{"challengeToken", "device"}` (the device's signing public key). It gets 201
  `{"requestId", "number", "expiresIn": 300}`: a 2-digit number to show. Other
  devices list the request in `GET /api/v1/accounts/device-approvals` with
  `"kind": "sign_in"`, three numbers in random order, and the new device's name,
  platform and city. The approver answers with the same respond route as a new
  device approval, `POST /api/v1/accounts/device-approvals/{id}/respond`, with
  `{"number"}` or `{"notMe": true}`. The right number answers `approved`; any
  other answer answers `denied`. The server writes an action-log entry
  (`device_approval`) for it; it is not a security alert. The new device polls `POST /api/v1/accounts/login/tap/{requestId}/status`
  with `{"challengeToken"}`: `waiting`, `approved`, `denied` or `expired`.
- **Finish.** After `approved`, the new device calls `POST
  /api/v1/accounts/login/mfa` with `{"challengeToken", "method": "device"}` and no
  code. The approval is bound to its challenge and to the device's signing key
  hash, works once, and gives no keys to the approver's side.
- **Limits.** A tap lasts 5 minutes (410 `approval_expired` when answered late).
  At most 3 taps per challenge (429 `too_many_taps`) and 10 per account per hour;
  20 new taps and 240 status calls a minute per IP (429 `rate_limited`).
  A challenge that does not offer `device` refuses a tap with 400
  `device_method_unavailable`. A wrong or spent approval finishes with 401
  `tap_not_approved` ("This sign-in was not approved on another device.").
- **Social and company sign-in.** A social sign-in offers the same second steps.
  Company (OIDC) sign-in has no second step of its own.
- **Storage.** A tap stores the request id, challenge hash, key hash, device
  name, platform and city, the three numbers and its status. It is removed with
  the account. The numbers and request id are never logged.

## Passkeys and security keys

A passkey or security key (WebAuthn) is a second step for sign-in. It can also
open the locked key bundle, when the device registers a PRF secret for it.

- **Relying party.** The host of `SYNC_SERVER_PUBLIC_URL` is the RP ID. `WEBAUTHN_RP_ID`
  replaces the host. Allowed origins are the public address, `https://<RP ID>` (the
  iPhone app) and each entry of the comma list `WEBAUTHN_ORIGINS`. Without a public address the routes
  answer 503 `passkeys_unavailable`.
- **Routes.** `POST /api/v1/accounts/passkeys/register/begin` (`{"kind", "name", "prfSalt"?, "code"?}`,
  kind `passkey` or `security_key`; `code` as in "Changing the steps" above) then `.../register/finish` (`{"ceremonyId", "credential"}`,
  201 `{"passkey"}`). `GET /api/v1/accounts/passkeys` lists them. `PATCH
  /api/v1/accounts/passkeys/{id}` renames (`{"name"}`). `DELETE
  /api/v1/accounts/passkeys/{id}` removes it and its key copy; it needs a code (see
  "Changing the steps" above). Unlock:
  `.../passkeys/unlock/begin` and `.../passkeys/unlock/finish`. Sign-in:
  `POST /api/v1/accounts/login/passkey` (`{"challengeToken"}`) then
  `POST /api/v1/accounts/login/passkey/finish` (`{"challengeToken", "credential", "device", "deviceId"?}`).
- **Method.** `passkey` is offered in the second-step list (`methods`) at sign-in.
  Recovery codes are offered as a step only while another second step is on.
- **Stored.** The credential (public key and WebAuthn metadata as JSON), AAGUID, kind, name
  and timestamps (`passkey_credentials`), and short-lived ceremony rows (`passkey_ceremonies`,
  5 minutes). The PRF output is never sent to the server: the engine strips it from
  the response, derives the copy key and seals the bundle key locally. The server
  keeps only the copy row (`key_copies`, kind `passkey`, with the salt).
- **Limits.** Passkey sign-in: 20 per IP per minute. Account deletion removes the
  passkey rows.
- **Errors.** `kind_invalid`, `passkey_name_invalid`, `salt_invalid` (400),
  `passkey_ceremony_invalid` (400), `passkey_expired` (410), `passkey_invalid` (401),
  `passkey_not_found` (403), `passkey_exists` (409), `passkey_method_unavailable` (400),
  `passkey_copy_missing` (404 on unlock begin; the bundle or copy is missing).

## Workspaces

A workspace is a shared space with its own members, roles, policies and team
key. Every account keeps its personal space; workspaces are extra. Every
workspace endpoint needs a device session and a confirmed email. A non-member
gets the same 404 `workspace_not_found` as an unknown id.

- **Workspaces.** `POST /api/v1/workspaces` creates one; the creator is the
  Owner. `GET /api/v1/workspaces` lists the caller's memberships with their
  status. `GET`, `PATCH` (rename) and `DELETE /api/v1/workspaces/{id}` read,
  rename and delete it. Only the Owner deletes, and only when no other active
  member is left (409 `workspace_has_members`): the team's keys go with the
  workspace. `POST .../leave` ends a
  membership; the Owner must hand over first (409 `owner_must_hand_over`).
  `POST .../owner` with `{"userId": ...}` hands ownership to an active member;
  the Owner becomes Admin.
- **Roles.** Presets: `owner`, `admin`, `member` and `restore_only`. Admins
  build custom roles from permissions: `create_backup`, `restore`, `share`,
  `delete_own_versions`, `delete_versions`, `rename_workspace`,
  `view_audit_log`, `manage_members`, `manage_roles` and `manage_policies`.
  `GET .../roles` lists them. `POST`, `PUT /{roleId}` and `DELETE /{roleId}`
  manage custom roles; a role that a member or an open invite uses cannot be
  deleted (409 `role_in_use`). A caller cannot give a role with permissions it does
  not hold, nor change the role of a member who holds one it does not (403
  `permission_denied`). The Owner role is only given by hand-over. Names of
  workspaces and roles hold no control characters.
- **Members.** `GET .../members` lists members with their role, status,
  account public key and whether they hold the team key. `PATCH
  .../members/{userId}` with `{"role": ...}` changes a role. When somebody else
  changed the member meanwhile, the answer is 409 `member_changed`. `POST
  .../members/{userId}/approve` accepts a member who waits for approval.
- **Removing and leaving.** `DELETE .../members/{userId}` removes a member (manage
  members; the caller must hold every permission of the member's role; the Owner
  must hand over first, 409 `owner_must_hand_over`). The member's access ends at
  once: workspace calls answer 404, and the member's team key copy is deleted.
  A member who held the team key (active, or with a copy) also sets the
  workspace's `keyChangeNeeded` flag. `POST .../leave` does the same for the
  caller. The flag shows in workspace responses until a team key change runs.
  Devices of the removed person are not wiped by the server. A person who leaves or
  is removed is no longer a restore approver.
- **Staying out after a removal.** When somebody else removes a member who had
  joined, every open invite link of the workspace is turned off, because the person
  may know it. The answer says how many (`inviteLinksTurnedOff`). The person cannot
  come back by link (403 `removed_from_workspace`) or by company sign-in, also not
  with a new account for the same address. A new invite by email lets them in again.
  Leaving on your own blocks nothing. The server keeps only a keyed hash of the
  address for this.
- **Invites.** `POST .../invites` with `{"email": ..., "role": ...}` sends an
  invite by email through the mailer. The mail's subject is "<inviter> invited
  you to <workspace> on Syncter"; the inviter's account email stands in for the
  name, and the link is `https://<public address>/invite/<token>`, where the
  public address is `SYNC_SERVER_PUBLIC_URL` (https, or http for localhost).
  Email clients block custom app schemes, so the link is never `syncter://`.
  On `api.syncter.com` it opens the phone app: the server names the app in
  `/.well-known/assetlinks.json` and `/.well-known/apple-app-site-association`
  (`app_links.go`). On any other server it opens the web app.
  Without that variable, invite emails cannot be sent with a link. When the address already has an account,
  the member entry exists at once (status `invited`) and the response carries
  that account's public key. `POST .../invite-links` makes a link and returns
  its token once. Links and email invites expire after 7 days. `GET .../invites`
  lists pending invites; `DELETE .../invites/{inviteId}` turns one off.
  `POST /api/v1/workspaces/invites/accept` with `{"token": ...}` joins. An email
  invite works only for the address it was sent to and only once. A link works
  until it expires or is turned off. When the team key mode is `admin_approval`,
  the joiner waits for approval (status `pending_approval`).
- **Policies.** `GET` and `PUT .../policies` (manage policies). New workspaces
  start with open defaults: 2FA not required, no device limit, no retention
  lock, public links allowed, all storage types, restore approval off, web app
  allowed. The server enforces 2FA for members (403 `two_factor_required`), the
  device limit and sign-in length, and the web-app block. It stores the other
  controls for devices to enforce. Turning on 2FA requires that the caller has
  2FA too (409 `two_factor_not_enabled`). The answer carries a `version`. Send it
  back with a save: when it is missing or somebody else saved in between, the answer
  is 409 `policy_changed` with the current `policies`. Restore approvers who are not
  active members are left out.
- **Team key.** `GET .../keys` returns the workspace bundle and the caller's
  copy. `PUT .../keys` writes the bundle by compare-and-set on its generation,
  for members who can create backups or manage members. `PUT .../keys/copies`
  hands one member the team key, locked to that member's account public key.
  `GET .../keys/waiting` lists members who have no team key yet. Under
  `company_sign_in` (the default team key mode) any active member's device may
  use these two calls and the team key change; under `admin_signed_invites` and
  `admin_approval` only members with manage members may (403
  `permission_denied`). A copy names the team key it carries (`keyGeneration`);
  a copy of another key is refused (409 `key_generation_conflict`). Only members
  with manage members replace a current copy of somebody else; for others the call
  succeeds and leaves that copy as it is.
- **Team key change.** `POST .../keys/rotate` replaces the workspace bundle and
  every remaining member's copy in one transaction and starts a new team key
  generation. Remaining members are the active and the invited ones that have an
  account key; the request must carry exactly one copy for each of them (400
  `copies_mismatch`). A person with no account key yet is on the waiting list once
  they have one. Without manage members the change runs only while
  `keyChangeNeeded` is set (403 `permission_denied` otherwise).
- **Earlier bundles.** Each replaced workspace bundle is kept in
  `workspace_bundle_archives`, with the team key copies when the key changed: the
  newest 10, and the first of each of the last 30 days. No route returns them. They
  are for the operator, when a member's device damaged the bundle.
- **Restore approval.** When the policy requires it, `POST
  .../restore-requests` files a request with `backupId`, `kind` (`restore`,
  `bulk_download`, `copy_out` or `password_key`) and `details` (opaque base64,
  16 KiB at most).
  Only the approvers the policy names see the pending list (`GET
  .../restore-requests`; others get an empty list). `POST
  .../restore-requests/{id}/approve` or `/deny` answers once; the requester
  cannot answer its own request. An approval's grant follows the policy's
  lifetime at approval: `one_use`, `24h`, `7d` or `unlimited`. The requester's
  device calls `POST .../restore-requests/{id}/use` before restoring; a one-use
  grant is consumed by that call (409 `grant_used`), and an expired one answers
  410 `grant_expired`. An account can file 60 requests an hour (429 `rate_limited`).
- **Restore approvers.** `GET .../restore-approvers` lists the approvers the
  policy names (`userId`, `email`, `accountPublicKey`) to any active member whose
  role holds `restore`, so they can seal request details. `required` says
  whether the policy asks for approval; the list is empty while it is off, and
  also when it is on but every named approver has left (restores then stay
  blocked until an admin names a new approver). Other roles get 403
  `permission_denied`.
- **Audit log.** Members' devices append entries with `POST .../audit` (`kind`:
  `restore`, `delete`, `member` or `other`; `ciphertext`, 16 KiB at most;
  `auditKeyGeneration`, the audit key generation the entry is sealed to), up to
  1200 an hour for each member (429 `rate_limited`; the device keeps the entry and
  sends it later). The
  server stores the ciphertext, the generation, its own time and the writer's
  user id. Members with `view_audit_log` page with `GET .../audit?before=<id>&limit=<1-200>&kind=`,
  newest first; the response has `nextBefore` (0 on the last page). When the
  policy's `auditLog` is off, appends and reads answer 409 `audit_log_off`.
- **Audit key.** Each workspace has one audit key pair; its private half is
  locked to each reader (an active member whose role holds `view_audit_log`)
  with one copy per reader and generation. `GET .../audit-key` returns the
  current `publicKey` and `generation` to any active member (`null` before the
  first key). A reader creates the first key with `POST .../audit-key`
  (`publicKey`, `wrappedKey` for its own copy; 409 `generation_conflict` once it
  exists). `GET .../audit-key/copy` returns the caller's copy, `GET
  .../audit-key/waiting` lists readers without a copy of the current generation,
  and `PUT .../audit-key/copies` (`userId`, `wrappedKey` and `keyGeneration`:
  409 `generation_conflict` when the key changed since) adds one (409
  `not_reader` for a member who cannot read the log). `PUT .../audit-key` changes the
  key: `publicKey`, the current `generation` (compare-and-set), and exactly one copy
  for each current reader who has an account key (400 `copies_mismatch`). It removes
  every old copy. The
  workspace flag `auditKeyChangeNeeded` is set when a reader leaves or is removed,
  when a member's role loses `view_audit_log`, and when a role edit removes it from
  a role that has members. A change clears it. The flag sits beside
  `keyChangeNeeded` in the workspace replies.
- Workspace key writes are limited to 30 requests a minute per IP, and invites
  (create, link and accept) to 10 a minute per IP. One account sends at most 200
  invite emails in 24 hours.

### Company sign-in (OIDC) and email domains

Admins connect a workspace to an OpenID Connect provider (Okta, Microsoft
Entra ID, Google Workspace, Auth0, Keycloak or any standard OIDC issuer). SAML
and SCIM are not supported.

- **Settings.** `GET .../sso` needs manage policies. Only the Owner changes or
  removes the provider with `PUT` and `DELETE` (403 `owner_required`), because
  whoever controls the provider can sign in as any person of the verified domains.
  The Owner gets an alert and an email at every change. `PUT` takes
  `{"issuer", "clientId", "clientSecret", "requireSignIn"}`. The issuer must be
  https (http only for localhost). The server reads the provider's discovery
  document when the settings are saved, so a wrong issuer is refused (400
  `issuer_unreachable`). The client secret is stored encrypted with the server's
  data key and never returned; a save without `clientSecret` keeps the stored
  one. The response includes `redirectUri`, the address to register with the
  provider: `<SYNC_SERVER_PUBLIC_URL>/api/v1/accounts/sso/callback`.
- **Domains.** `GET` and `POST .../domains` (`{"domain": "company.com"}`), then
  `POST .../domains/{domain}/verify` (manage policies) and `DELETE
  .../domains/{domain}`. While `requireSignIn` is on, only the Owner removes a domain
  (403 `owner_required`), as with the provider itself. Verification is a DNS TXT record at
  `_syncter-verify.<domain>` with the value the response gives as `dnsValue`.
  A domain verified by one workspace cannot be verified by another (409
  `domain_claimed`). The server checks the record again once a day. A missing
  record counts as a failed check; the domain unverifies at the third failed
  check in a row, and a DNS error does not count. Only verified domains are used
  for sign-in, enforcement and auto-join.
- **Enforcement.** `requireSignIn` needs at least one verified domain (409
  `domain_not_verified`). Active members whose email is in a verified domain of
  that workspace cannot sign in with a password: `POST /api/v1/accounts/login`
  answers 403 `sso_required`. Where a workspace
  requires company sign-in, password sign-up (`POST /api/v1/accounts/signup`) and password reset (`POST
  /api/v1/accounts/password/reset/code`, `POST /api/v1/accounts/password/reset`)
  for any email on its verified domains also answer 403 `sso_required`.
- **Sign-in flow.** The app calls `POST /api/v1/accounts/sso/start` with
  `{"email", "returnTo"}` (404 `sso_not_configured` when the domain is not
  verified). `returnTo` is required. It must be the server's own address, a
  loopback address with a port (`http://127.0.0.1:<port>` or
  `http://localhost:<port>`, for desktop apps) or the `syncter://` app scheme
  (for phones); any other address is refused (400 `return_address_refused`). The
  app opens `authorizationUrl` and keeps `state`. The provider redirects the
  browser to the callback, which exchanges the code with PKCE and checks the ID
  token (issuer, audience, expiry), the nonce and `email_verified`. A missing
  `email_verified` is accepted only when the token's issuer is the workspace's
  configured issuer and the email is on a verified domain of that workspace; an
  explicit `false` is always refused. After a successful callback the browser is
  sent to `returnTo` with a one-time `code` added to the query, or with `error`
  set to the error code when the sign-in was refused or cancelled. The app then
  calls `POST /api/v1/accounts/sso/complete` with `{"state", "code", "device"}`
  to get a session. Both values are needed: the app that started the sign-in
  holds `state`, and only the browser that signed in receives `code`, so a
  sign-in link sent to another person cannot be used to take over their session. Company sign-in never asks Syncter's own second factor. The flow expires after 10 minutes and is single use. The account is
  matched by the verified email; a new person gets an account with no password.
  Sessions follow the device rules (see Accounts, devices and sessions).
- **Auto-join.** `policy.ssoAutoJoin`: `off` (invite only), `approve_once`
  (default: an admin approves each new person once; they start as
  `pending_approval`) or `automatic` (joins at once). Under `admin_approval`
  team keys, every auto-joined person waits for approval. Under the other team
  key modes, an `automatic` join is `active`, and team keys follow the rules in
  Team key above. A sign-in whose membership already exists changes nothing. A
  person whom an admin removed is not added again; see "Staying out after a
  removal".
- **Public address.** `SYNC_SERVER_PUBLIC_URL` must be set: invite links and
  company sign-in are built from it. Startup logs a warning when it is missing;
  sign-in start answers 503 `public_address_missing`.
- **Rate limits.** Sign-in start 10 a minute per IP; callback 30; complete 20.
- **Known limits.** Syncter's own second factor is not asked at company
  sign-in; the provider's multi-factor policy applies. The server fetches the provider's address when settings are
  saved and at each sign-in, so admin-entered issuers can reach internal
  addresses; restrict this at the network level if needed.

### Workspace storage, backups and key changes (engine)

- **Storage logins in a workspace.** `KeyStoreRegisterLogin` takes an optional
  `workspaceId`; the login then sits in that workspace's bundle, sealed with the
  team key, so every member's device can use it. Adding, changing or removing a
  workspace login needs the `create_backup` permission, because no permission
  covers storage alone; the server checks the same on the bundle write. A login
  stored in one space cannot serve a backup in another: a workspace backup with a
  personal login (or a personal backup with a workspace login) fails with
  `LOGIN_OTHER_SPACE`. It can be S3, Backblaze B2, Google Drive, OneDrive,
  Dropbox, SFTP, SMB or WebDAV, without options that point to a program, a file or
  an account of one computer. A device refuses any other with `LOGIN_NOT_ALLOWED`.
- **Workspace backups.** The app saves settings with `workspaceId`, then creates
  the backup. Its access key lands in that workspace's bundle, and any member
  device with the team key can open, back up and restore it.
- **After a member leaves or is removed.** The team key changes, and the
  workspace bundle records a sign-out time. The team pass then replaces each
  workspace backup's access key: lock, fresh check, add a key, store it with a
  compare-and-set on the bundle, then remove every other password key. Backups on a
  device's own disk are replaced by that device. A device that is not in the
  workspace any more has no copy of the new team key.
- **Company sign-in set-up (engine).** Export set `AccountWorkspaceSSOGet`,
  `AccountWorkspaceSSOSave`, `AccountWorkspaceSSODelete`, `AccountWorkspaceDomains`,
  `AccountWorkspaceDomainAdd`, `AccountWorkspaceDomainVerify` and
  `AccountWorkspaceDomainRemove` call the routes above. The save reply never holds
  the client secret. Server error codes pass through with the server's text.
- **CLI.** `syncter workspace storage add|list|remove`, `syncter workspace sso
  show|set|remove` and `syncter workspace domain add|verify|remove|list`. The
  login is read as JSON on stdin; the client secret is read from the terminal, or
  from the first line of stdin, and `--keep-secret` keeps the stored one.

## Social sign-in

Social sign-in works like company sign-in. It never joins an existing account
by email: a provider identity that is not linked yet gets a new account, and
an email that already has an account is refused (409 `account_exists`).

- `GET /api/v1/accounts/social/providers` lists the providers that have a
  client id and secret: `google`, `apple`, `microsoft`, `github`, in that
  order.
- `POST /api/v1/accounts/social/start` with `{"provider", "returnTo"}` returns
  `{state, authorizationUrl, expiresIn: 600}`. `returnTo` follows the same rules
  as company sign-in. An unknown provider answers 400 `unsupported_provider`; a
  provider without configuration answers 503 `provider_not_configured`.
- The provider redirects to `<SYNC_SERVER_PUBLIC_URL>/api/v1/accounts/social/{provider}/callback`
  (GET, and POST for Apple's `form_post`). The server uses PKCE and a nonce, and
  stores only hashes of the state. The flow expires after 600 seconds and is
  single use (410 `social_expired`; 400 `social_state_invalid` for a wrong or
  reused state).
- The browser returns to `returnTo` with `code` or `error`, as in company
  sign-in.
- `POST /api/v1/accounts/social/complete` with
  `{"state", "code", "device", "deviceId"?}` returns `{session}`, or `{mfaRequired, challengeToken, methods, expiresIn}`
  when a second factor is set. A provider email that the provider does not
  mark verified still gets a session, and a sign-up code is emailed; a second
  device is refused (403 `email_unconfirmed`) until that code is confirmed. Sign-in without any email answers 403 `social_email_missing`. A
  workspace that requires company sign-in for the email answers 403
  `sso_required`. A social sign-in asks the second factor like any other.
- Social users have no password. Start-over and device sign-in work the same way
  as for other accounts.
- Sign-up codes are limited to 10 a day for each email address, also when the account
  was deleted and made again (429 `rate_limited`). The owner of the address can still
  get in with a password reset.
- Sign in with Apple keeps Apple's refresh token (or the access token, when Apple
  gives no refresh token) encrypted with the server's data key. It is kept only to
  revoke it at Apple when the account is deleted. It is never returned, logged or
  written in plain text. A later Apple sign-in replaces it. Apple's revoke endpoint
  is `APPLE_REVOKE_ENDPOINT` (default `https://appleid.apple.com/auth/revoke`).
- `APPLE_CLIENT_SECRET` must be valid when an account is deleted. Apple expires the
  secret after at most six months; a stale secret leaves the revocation pending, and
  nobody can sign in with Apple.

### Sign in with Apple

The Apple Developer account needs, under **Certificates, Identifiers & Profiles**:

1. an App ID with **Sign in with Apple** on (`org.syncter.app`),
2. a Services ID that belongs to it, with the server's domain and the return address
   `<origin>/api/v1/accounts/social/apple/callback`. Its name is `APPLE_CLIENT_ID`,
3. a key for **Sign in with Apple** that belongs to the App ID. Apple gives the `.p8`
   file once. Keep it outside of Git, because every new secret needs it.

Under **Services → Sign in with Apple for Email Communication**, add the address that
the server sends from. Without it, mail to people who hide their address does not arrive.

`APPLE_CLIENT_SECRET` is a token made from that key. A new one, valid for 180 days, for
the server at `$DEPLOY_HOST`:

```bash
deploy/api/apple_client_secret.py AuthKey_<key ID>.p8 <key ID> <team ID> <client ID> |
  ssh "$DEPLOY_HOST" 'cd /opt/syncter-api && read -r secret &&
    sed -i "s|^APPLE_CLIENT_SECRET=.*|APPLE_CLIENT_SECRET=$secret|" .env &&
    ./update.sh "$(docker inspect -f "{{.Config.Image}}" syncter-api | cut -d: -f2)"'
curl https://api.syncter.com/api/v1/accounts/social/providers
```

`update.sh` starts the running version again, because the server reads `.env` only at its
start. `.env` needs an `APPLE_CLIENT_SECRET=` line before the first time. The answer of the
last command names `apple`, but it does not test the secret: sign in once with Apple.

## File shares

A share is one file, locked on the sharing device. The server stores the ciphertext
in `SHARE_STORAGE_DIR` and cannot open it. Only accounts with a confirmed address
make and receive shares.

- **Sharing keys.** `PUT /api/v1/shares/key` with `{"public_key"}` publishes the key
  of the calling device. `GET /api/v1/shares/key?email=` returns `public_keys`, one for
  each signed-in device of that person, newest first. 404
  `not_found` or `no_key` when there is none.
- **Terms.** An account agrees to the terms of use once, with `PUT
  /api/v1/shares/terms`. Before that a new share answers 403 `terms_required`, and the
  app shows the rules.
- **Create.** `POST /api/v1/shares` with `kind` (`account` or `public`),
  `recipient_email`, `wrapped_key`, `file_path` and `expires_at` (Unix
  seconds). `wrapped_key` is returned as it was sent. Then `PUT
  /api/v1/shares/{id}/content` uploads the file. Until that has finished the share is
  not active: `ready` is `false` in the owner's list, recipients do not see it, and a
  download answers 404 `not_uploaded`.
- **List.** `GET /api/v1/shares` returns the shares made and received, with
  `expires_at`, `revoked_at` and `ready`. A received share names its sender in
  `owner_email`.
- **Block.** `POST /api/v1/shares/{id}/block` hides every share of the sender from the
  person who got this one. The sender is not told, and new shares stay hidden too.
  `GET /api/v1/shares/blocks` lists blocked people as `{id, email}`, and `DELETE
  /api/v1/shares/blocks/{id}` ends a block, which shows their shares again. A public
  link names no sender, so it cannot be used to block (400 `invalid_kind`).
- **Report.** `POST /api/v1/shares/{id}/report` with `reason` (`spam`, `malware`,
  `illegal` or `other`), for the recipient of a share and for any account that has a
  public link. The same share again from the same person is one report. The server mails
  the file name, the size, both addresses and the reason to `ABUSE_EMAIL`. Without that
  setting it only keeps the report in `share_reports` and logs its ID. 20 reports an hour
  for each account, and 60 mails an hour for all together.
- **Stop an abuser.** On the server, `syncter-server stop-sharing <account>` turns off the
  sharing of an account and ends its shares at once; new ones answer 403
  `sharing_stopped`. `syncter-server allow-sharing <account>` turns it on again.
  `<account>` is an email address or an account ID; the mail about a report has the
  ID, because a stranger chose the address. In a container of the self-host setup:
  `docker compose exec syncter syncter-server stop-sharing <account>`. On
  api.syncter.com: `docker exec syncter-api syncter-server stop-sharing <account>`. An
  account that is deleted and made again starts without this block.
- **End.** `DELETE /api/v1/shares/{id}` turns a share off and deletes its file. A share
  that was turned off or has expired answers 410 to a download, stays in the list for a
  day, and is then removed. An upload that never finished is removed after a day.
- **Limits.** `SHARE_MAX_BYTES` (10 GiB by default) is the most one account can store
  in all its shares, counting uploads in progress (413 `quota_exceeded`, or
  `too_large` when an upload turns out larger). 120 new shares and 120 key look-ups an
  hour for each account (429 `rate_limited`). One account has at most 200 active shares
  with one other person (409 `share_limit`). `file_path` takes 1,024 bytes,
  `recipient_email` 254 and `wrapped_key` 256 KiB (400 `invalid_body`). There is no limit
  for the whole server:
  give the folder its own volume when many people use it.

## Storage sign-in (OAuth)

`/api/v1/oauth/start`, `/exchange` and `/refresh` broker the sign-in at Google,
OneDrive and Dropbox with the server's own apps (`GOOGLE_CLIENT_ID` and the like).
They work without a session, because an app without an account can connect a storage
too. Another account cannot finish a sign-in that an account started.

The app may send a random `finishKey` with the start. The exchange then needs the same
key (400 without it), because another app on a phone can catch the `syncter://` callback
with its state and code. A start without a key works as before, for older apps, the web
and the CLI.

With the server's Google app, Syncter asks for `drive.file`: it sees only the files it
made itself. Access to the whole Drive is a restricted scope that Google allows a public
app only after a paid yearly audit.

A person's own app never comes to the server. The engine keeps its client ID and secret
in the account key bundle, or in the vault without an account, and in every login made
with it (`ownApp`). The device opens the provider's page, exchanges the code and renews
the token at the provider itself, and so does every other device that has the login. An
own Google app asks for the whole Drive. A workspace has own apps of its own, because its
members can read them.

Limits per IP and minute:
30 starts, 30 exchanges and 120 refreshes. Sign-ins in progress live in memory; when
too many are open, a start answers 503 `busy`.

## Account deletion

`POST /api/v1/accounts/delete` deletes the signed-in account, its devices, keys and
personal data at once. There is no undo. The request needs a session challenge from
`POST /api/v1/accounts/session/challenge`, signed by the calling device's key over
`syncter-account-delete-v1`, LF, device ID, LF, challenge. The body is
`{"challenge", "signature"}` (base64 Ed25519). A stolen access token alone cannot delete.

Refusals, in the order the server checks them:

| Status | Code | Meaning |
|--------|------|---------|
| 429 | `rate_limited` | More than 5 requests a minute from one IP. |
| 400 | `device_session_required` | No device ID in the request. |
| 400 | `invalid_request` | `challenge` or `signature` missing. |
| 401 | `challenge_invalid` | Challenge unknown, used or expired. It is consumed. |
| 401 | `device_wipe_required` | Another device signed this one out, or its account is already deleted. |
| 401 | `session_ended` | The server does not know the device, or its session is over. |
| 401 | `signature_invalid` | Signature does not verify. The challenge is consumed. |
| 409 | `owns_workspaces` | The account owns a workspace with another active member. The body lists `workspaces` as `{id, name}`. Hand over ownership first. |

A workspace the account owns alone is deleted with the account, including its pending
invites, keys and audit copies. Workspaces the account only belongs to end its
membership, as when leaving. On success the server removes the account's share files
from the share storage folder, sends one security mail to the address, and answers
`200 {"success": true}`. Removal of share files logs errors and does not stop the deletion.

### What happens to each row

| Model or table | Effect |
|----------------|--------|
| `User` | Deleted. The email can sign up again. |
| `Device` | Deleted, with every device of the account. |
| `DeletedDevice` (names no account) | Created by the deletion: a hash of the device ID and the date, for each device that may still have keys. Removed after 180 days. |
| `SessionChallenge`, `AccountAlertRead` | Deleted for the account's devices. |
| `AccountAlert`, `AccountSignInFailure` | Deleted for the account. |
| `KeyHandover`, `DeviceApproval`, `SignInTap`, `PasswordChangeGrant` | Deleted for the account or its devices. |
| `KeyBundle`, `KeyBundleArchive`, `KeyCopy` | Deleted for the account. |
| `MFAFactor`, `MFARecoveryCode`, `MFAChallenge` | Deleted for the account, and challenges sent to its confirmed email. |
| `AccountOTP`, `SocialIdentity`, `SocialSignInFlow`, `WorkspaceSSOFlow` | Deleted for the account's user ID or confirmed email. |
| `SocialIdentity` Apple token | Moved to `AppleRevocation` in the deletion's transaction when Apple sign-in is configured, then revoked at Apple. |
| `AppleRevocation` (new, names no account) | Created by the deletion. The server tries the revoke at once. A failure is retried by the hourly cleanup with backoff (1 hour, then 2, 4, 8, 16 and 24 hours), and the row is dropped after 7 days. |
| `DeviceShareKey`, `AccessLog` | Deleted for the account. |
| `ShareBlock`, `ShareReport` | Deleted where the account is on either side. |
| `Share` | Deleted where the account owns it, is the recipient, or confirmed the recipient's email. Its share file is removed. |
| `WorkspaceMember` (other workspaces) | Membership ends, with the usual key-change flags. |
| `Workspace` and its rows (owned alone) | Deleted with all workspace tables: invites, removals, key copies, audit copies and entries, bundles and their archive, policies, roles, members, SSO config, domains, SSO flows, restore requests. |
| `WorkspaceInvite` (email kind) | Deleted when addressed to the account's confirmed email. Link invites stay. |
| `WorkspaceKeyCopy`, `WorkspaceAuditKeyCopy` | Deleted for the account. |
| `WorkspaceRestoreRequest` | Deleted where the account is the requester. |
| `WorkspaceAuditEntry`, `WorkspaceBundleArchive`, `WorkspaceRemoval`, creator fields | Kept in workspaces that go on. They name the person by id, or by a keyed hash of the address. The encrypted part of an audit entry also has the address. The person is taken out of the restore approvers. |

A failed Apple revocation never blocks the deletion. The server logs each failed attempt
and the give-up without the token.

Rows found by email address are deleted only when the account confirmed that address,
because anybody can sign up with somebody else's address.

The app deletes personal backups' data before it calls this endpoint, and only when the
user asks for it. It opens and locks each backup first, deletes only the backup's own
files, and takes the backup off the account's list when it is gone. A backup that cannot
be reached, opened or found keeps the account. Backups on another device's own disk stay
there. Team backups are never deleted by the app.

## Storage logins

Storage logins and backup settings live in the account key bundle, locked for
the server. The OAuth start, exchange and refresh proxy holds only the secrets of the
server's own apps, and no user token.

## Embedded web serving

When the embedded web build is bundled into the server, the app is served from:

- [`go/cmd/server/embedded_web/`](../go/cmd/server/embedded_web)

Each file is sent with an `ETag` and `Cache-Control: no-cache`, so a browser asks
again and downloads only what changed. Text, scripts and Wasm are sent compressed when
the browser accepts it. The pages carry a content security policy, `X-Frame-Options:
DENY` and `X-Content-Type-Options: nosniff`; the policy is `embeddedWebPolicy` in
`web_embedded.go`. Scripts come only from the server itself, so CanvasKit must be part
of the build (see below). Connections may go to any address, because people connect
their own storage.

## Your own server in the app

The first-run, sign-in and sign-up pages have "Use your own server". The address
applies to the next sign-in or sign-up; an empty one means the server the app was
built for (`SYNC_SERVER_URL`). A signed-in device stays on its server, and
Settings shows the address: sign out to change it. An `http://` address shows a
warning and works only for this device or a private network. The app sends its
account token only to the server of the account. The web app that a server
delivers itself has no such choice.

An app you build yourself uses `https://api.syncter.com` too. To develop against a
server on your computer, pass its address to the build:
`flutter run --dart-define=SYNC_SERVER_URL=http://localhost:8080`. For the CLI and
the daemon, set the `SYNCTER_SERVER_URL` environment variable.

## Production deployment (api.syncter.com)

The API runs as a Docker Compose service on the Pangolin/Traefik host
(arm64). Its address is not in this repository: set `DEPLOY_HOST` (`user@host`)
for `deploy.sh` and `API_IP` for `dns.sh`.

- **Image:** `deploy/api/Dockerfile`, multi-stage. The build stage cross-compiles
  the CGO binary for arm64 on an amd64 machine (no QEMU); the runtime stage is
  `gcr.io/distroless/base-debian12` with only `/usr/local/bin/syncter-server`.
  The embedded Flutter web client is built into `go/cmd/server/embedded_web`
  before the image build.
- **Compose:** `deploy/api/docker-compose.yml`, copied to `/opt/syncter-api` on
  the host. Container `syncter-api` joins the external `pangolin` network; no
  host port is published.
- **Secrets:** `/opt/syncter-api/.env` (owner `ubuntu`, `0600`, never in git);
  keys: `JWT_SECRET`, `DATA_ENCRYPTION_KEY`, plus the `GOOGLE_*` / `ONEDRIVE_*` /
  `DROPBOX_*` managed OAuth credentials and those of the
  [social sign-in](#social-sign-in), and `ABUSE_EMAIL`, which gets the
  [reports about shares](#file-shares). The server refuses to start without
  `JWT_SECRET` and `DATA_ENCRYPTION_KEY`. For local development only,
  `SYNCTER_INSECURE_DEV_DEFAULTS=1` allows both to be missing, and `APP_ENV=dev` or
  `test` allows a missing `DATA_ENCRYPTION_KEY`.
- **Proxy:** `TRUST_PROXY` is `true` in the compose file, because every request comes
  through Traefik.
- **Data:** `/var/lib/syncter` (holds `sync.db`) is bind-mounted at `/data`; the
  container runs as the host's `syncter` user (`999:987`).
- **Health:** `syncter-server healthcheck` probes `/api/v1/health` (distroless
  has no wget/curl). `docker compose up --wait` fails if it never turns healthy.
- **Reverse proxy:** `~/pangolin/config/traefik/dynamic_config.yml` routers
  `syncter-redirect` (80 → 443) and `syncter-router` (443, Let's Encrypt
  HTTP-01), service `syncter-service → http://syncter-api:8080`.
- **DNS:** `deploy/api/dns.sh` upserts the `api.syncter.com` A record with the
  Cloudflare `cf` CLI. It stays DNS-only so the HTTP-01 challenge reaches
  Traefik.

### Updates

After a change on `main` passes its tests, `.github/workflows/main.yml` builds the
embedded web client and publishes the arm64 image as `ghcr.io/syncterorg/syncter-api`.
GitHub has no access to the host. `syncter-api-update.timer` on the host runs
`deploy/api/update.sh` every three minutes, which:

1. checks that `.env` holds `DATA_ENCRYPTION_KEY`,
2. pulls the `main` image and stops here if this version was tried before,
3. stops the server and copies the database to `/opt/syncter-api/backups/<time>`,
4. runs `docker compose up -d --wait`, and starts the previous version again if the
   new one does not become healthy.

The workflow then waits until `/api/v1/health` reports the new version, and fails
if it does not. The host keeps the running image, one previous tag and the 10
newest database copies. `journalctl -u syncter-api-update` shows what happened.

A change to `docker-compose.yml`, `update.sh` or the timer does not reach the host by
itself. Set it up, or change it, by hand:

```bash
scp deploy/api/{docker-compose.yml,update.sh,syncter-api-update.service,syncter-api-update.timer} \
  "$DEPLOY_HOST":/opt/syncter-api/
ssh "$DEPLOY_HOST" 'sudo install -m 644 /opt/syncter-api/syncter-api-update.* /etc/systemd/system/ &&
  sudo systemctl daemon-reload && sudo systemctl enable --now syncter-api-update.timer'
```

`deploy/api/deploy.sh <tag>` puts a locally built image on the host. It stays until
the next image is published.

Go back by hand on the host:

```bash
cd /opt/syncter-api
docker images syncter-api            # pick the previous tag
./update.sh <tag>
```

At start the server adds the tables and columns that are missing and removes none, so
the previous version still runs on the same database. Put a database copy back only
when the data itself is damaged: stop the server, delete `sync.db-wal`, `sync.db-shm`
and `sync.db-journal` next to `sync.db`, and then copy the files of the backup there.
Changes made since the copy are lost.

### Production OAuth callback URLs

The web build uses `Uri.base` as its OAuth redirect URI. The provider consoles
must therefore register the deployed origin (trailing slash included):

```
https://api.syncter.com/
```

- **Google:** add to the OAuth client's *Authorized redirect URIs*
- **OneDrive:** add under *Authentication → Redirect URIs* (web platform)
- **Dropbox:** add to *Redirect URIs*

The native app uses `http://localhost:<port>/oauth/callback` (loopback) for Google
and Dropbox, and for OneDrive on Windows and Linux. On Android, iOS and macOS
OneDrive answers at `syncter://oauth/callback`.

### Embedded web build requirements (web UI)

The web UI served at `https://api.syncter.com/` is the Flutter `web_embedded`
build compiled into the Go binary. Three things are required for it to render
in production:

1. **Same-origin server URL** — the embedded build defaults to the same origin
   at runtime (`sync_client_service.dart` resolves `Uri.base.origin` for the
   embedded variant), so no `SYNC_SERVER_URL` dart-define is needed. Passing
   `--dart-define=SYNC_SERVER_URL=https://api.syncter.com` is also fine.
2. **Local CanvasKit** — Flutter's default CDN canvaskit (`gstatic.com`) is
   blocked/slow in some environments and the app hangs on a spinner. The
   committed template `frontend/web/flutter_bootstrap.js` passes
   `canvasKitBaseUrl: "canvaskit/"` to the loader, so every web build loads
   CanvasKit from its own origin; no manual patch is needed.
3. **Web database files** — `./build_ffi.sh web` downloads
   `frontend/web/sqlite3.wasm` from the `sqlite3` release and
   `frontend/web/drift_worker.dart.js` from the `drift` release that
   `frontend/pubspec.lock` names, and checks their SHA-256 hashes. Files of
   another release leave the app stuck on the DB-open spinner. Do **not** build
   the worker with `dart compile js` — the hand-compiled output is incompatible.

The `Cache-Control: no-cache` and `ETag` headers of `web_embedded.go` make browsers
check Flutter's unhashed file names again and pick up new deploys.
