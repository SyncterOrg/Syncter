import type { Metadata } from 'next';
import { Cloud, Laptop, KeyRound } from 'lucide-react';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
import { SiteShell } from '@/components/SiteShell';

export const metadata: Metadata = {
  title: 'Security & privacy',
  description:
    'Backups are encrypted on your device before they leave it. Read the trust model, the four ways to open your keys, and what the account server can and cannot see.',
  alternates: { canonical: '/security/' },
  openGraph: {
    title: 'Only you can open your backups',
    description: 'The Syncter trust model: backups are encrypted on your device before they leave it.',
    url: '/security/',
    images: [{ url: '/og/security.png', width: 1200, height: 630, alt: 'Syncter security and privacy' }],
  },
  twitter: { card: 'summary_large_image', images: ['/og/security.png'] },
};

const LEDE =
  "Backups are encrypted on your device before they leave it. Your account password, a passkey, or your recovery key opens them. The Syncter account server never sees the keys.";

type WayIn = {
  num: string;
  role: 'device' | 'cloud' | 'teal' | 'amber';
  subject: string;
  label: string;
  title: string;
  body: string;
  tagline?: string;
};

const WAYS_IN: WayIn[] = [
  {
    num: '01',
    role: 'device',
    subject: 'locked',
    label: 'ACCOUNT PASSWORD',
    title: 'Your password and a second step.',
    body:
      "Your password signs you in and opens your keys on a new device. Your device derives a sign-in key from it, so the password itself is never sent. Two-step sign-in adds an authenticator app, an email code, backup codes, or a tap on another device.",
  },
  {
    num: '02',
    role: 'cloud',
    subject: 'signin',
    label: 'PASSKEYS AND SECURITY KEYS',
    title: 'A key that never leaves the authenticator.',
    body:
      'A passkey or security key can be a second step. Where it supports the WebAuthn PRF extension, it also opens your keys. The PRF output stays on the device, and the server never sees it.',
  },
  {
    num: '03',
    role: 'teal',
    subject: 'recovery',
    label: 'RECOVERY KEY',
    title: 'Shown once. Keep it offline.',
    body:
      'A 32-character key, shown once when you create an account or use Syncter without one. It opens your backups on a new device when nothing else is left. Syncter can’t reset it for you.',
  },
  {
    num: '04',
    role: 'amber',
    subject: 'devices',
    label: 'YOUR OTHER DEVICES',
    title: 'Signed-in devices can hand over your keys.',
    body:
      'A new device is approved with a number on a device you are already signed in on. After a password reset, your other devices hand over the keys without a code. Signing out another device replaces the access keys of your personal backups.',
  },
];

const BG_KEY_LEDE =
  "Each device keeps a device key in its secure storage. It opens the device's copy of your keys, so backups can run while Syncter is locked or closed.";

const BG_KEY_MEANS = [
  'Backups run while Syncter is closed, without asking for your password.',
  'Anyone who can use your signed-in device account can let Syncter open your backups.',
  'Signing out of your account removes the keys from this device. Its backups stop until you sign in again.',
];

const BG_KEY_LIVES = [
  'Mac: the system Keychain, or a user-only file when no Keychain answers.',
  'iPhone: the system Keychain. Android: Android Keystore on this phone.',
  'Windows: the Windows Credential Manager.',
  'Linux: a private file in Syncter’s data folder, readable only by your user account. Syncter does not use the system keyring on Linux. A keyring is locked with your login password; this file is not, so use disk encryption to protect it while the computer is off.',
];

const BG_KEY_OFF =
  'Signing a device out of your account removes its keys, and its backups stop until you sign in again.';

const CAN_SEE = [
  'Account email, devices and their city, sessions and security alerts, stored readable. Your internet address is used for limits and for the city, and is not stored',
  'Whether two-step sign-in is on, and which ways you chose',
  'Workspace names, members, roles and policies, and the email addresses of invited people',
  'Restore requests in a workspace: who asked, for which backup, and who approved. For each audit entry: who made it, when, and its kind',
  'Google Drive, OneDrive and Dropbox sign-ins. They pass through the server when you connect and when they renew; it does not store them',
  'Share details you upload: the recipient email, file path and snapshot ID are stored readable; shared file contents are encrypted on your device before upload',
];

const CANNOT_SEE = [
  'Your recovery key, your account password, or your device key',
  'Your passkey’s PRF output',
  'Your backed-up files, or backup contents and restores',
  'Your backup access keys, in readable form',
  'SFTP, S3 and other storage logins that you type, in readable form',
];

const LOCAL_BODY =
  'Syncter is local-first. Backup execution stays on your device. The account server handles sign-in and holds the encrypted copies of your keys that your devices open. It does not run backups or store your backed-up files. Backup contents and backup keys are encrypted on your device; Syncter cannot decrypt them. The server also hands out the public keys that shared files and team keys are locked to. A dishonest server could name a wrong one, and what you share after that would open for somebody else.';

const APPROVAL_BODY =
  'A workspace can require an admin’s approval before a whole-backup restore, a bulk download, or copying items out of a team backup. The Syncter apps and the syncter command-line tool check that approval. Encryption does not enforce it: a modified app, or a direct call to the engine such as syncter call, can skip the check.';

const OPEN_BULLETS = [
  "Restic-based: repositories use restic's standard layout, so the restic CLI can open them with a password key that you add in the backup's settings.",
  'Built on restic and rclone, with a native Go engine.',
  "Syncter source license: AGPL-3.0 for Syncter's own code; the restic fork stays BSD-2-Clause.",
  'Formal encryption guarantees: none published yet.',
];

const VAULT_LINES_DESKTOP = [
  'Account password → Argon2id',
  'Passkey → PRF',
  'Recovery key → 32 characters',
];

const VAULT_LINES_MOBILE = [
  'Password → Argon2id',
  'Passkey → PRF',
  'Recovery key · 32 characters',
];

function TrustDiagram() {
  return (
    <div className="sec-diagram sec-glow">
      <DotGlow
        role="cloud"
        width={1296}
        height={420}
        cx={648}
        cy={190}
        radius={420}
        className="glow-desktop"
      />
      <DotGlow
        role="cloud"
        width={342}
        height={474}
        cx={171}
        cy={230}
        radius={170}
        className="glow-mobile"
      />
      <div className="sec-diagram-device">
        <p className="sec-diagram-title">This device</p>
        <div className="sec-diagram-tiles">
          <span className="sec-diagram-tile sec-tile-device" aria-hidden>
            <Laptop width={24} height={24} strokeWidth={2} />
          </span>
          <span className="sec-diagram-tile sec-tile-violet" aria-hidden>
            <KeyRound width={24} height={24} strokeWidth={2} />
          </span>
        </div>
        <p className="sec-diagram-mono">
          backup engine<span className="sec-diagram-mono-gap">your keys</span>
        </p>
        <div className="sec-vault-card">
          <p className="sec-vault-label">DEVICE VAULT · WRAPS YOUR KEYS</p>
          <ul className="sec-vault-list sec-vault-list-desktop">
            {VAULT_LINES_DESKTOP.map((line) => (
              <li key={line}>{line}</li>
            ))}
          </ul>
          <ul className="sec-vault-list sec-vault-list-mobile">
            {VAULT_LINES_MOBILE.map((line) => (
              <li key={line}>{line}</li>
            ))}
          </ul>
        </div>
      </div>

      <div className="sec-diagram-arrow" aria-hidden>
        <span className="sec-diagram-arrow-label">encrypted backup</span>
        <span className="sec-diagram-arrow-line" />
      </div>

      <div className="sec-diagram-storage">
        <p className="sec-diagram-title">Your storage</p>
        <span className="sec-diagram-tile sec-tile-cloud" aria-hidden>
          <Cloud width={24} height={24} strokeWidth={2} />
        </span>
        <p className="sec-diagram-mono sec-diagram-mono-right">ciphertext only</p>
        <div className="sec-storage-card">
          <p className="sec-storage-title">Encrypted backups</p>
          <p className="sec-storage-body">
            Google Drive · OneDrive · Dropbox · S3 · B2 · R2 · SFTP · local
          </p>
        </div>
      </div>

      <div className="sec-diagram-dash" aria-hidden>
        <span className="sec-diagram-dash-line" />
        <span className="sec-diagram-optional">optional</span>
      </div>

      <div className="sec-sync-card">
        <p className="sec-sync-title">Syncter account server</p>
        <p className="sec-sync-body">accounts · encrypted key copies</p>
        <p className="sec-sync-note">NOT BACKUP FILES · NOT YOUR KEYS</p>
      </div>
      <p className="sec-diagram-note">Backups never travel through the account server.</p>
    </div>
  );
}

export default function SecurityPage() {
  return (
    <SiteShell>
      <div className="site-container sec-page">
        <section className="sec-hero" aria-labelledby="sec-title">
          <div className="sec-hero-copy">
            <p className="site-kicker site-kicker-cloud">SECURITY &amp; PRIVACY</p>
            <h1 id="sec-title" className="site-h1 sec-h1">
              Only you can open
              <br />
              your backups.
            </h1>
            <p className="site-lede sec-lede">{LEDE}</p>
            <p className="sec-default-line">BACKUPS ENCRYPTED ON YOUR DEVICE · ACCOUNT OPTIONAL</p>
          </div>
          <div className="sec-hero-art">
            <div className="dl-art-card sec-glow">
              <DotGlow
                role="green"
                width={588}
                height={448}
                cx={294}
                cy={210}
                radius={300}
                className="glow-desktop"
              />
              <DotGlow
                role="green"
                width={342}
                height={250}
                cx={171}
                cy={110}
                radius={170}
                className="glow-mobile"
              />
              <SiteArt subject="protected" className="sec-art" />
              <p className="site-cap sec-art-cap">CIPHERTEXT ONLY</p>
            </div>
          </div>
        </section>

        <section className="sec-section" aria-labelledby="trust-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">TRUST MODEL AT A GLANCE</p>
          <h2 id="trust-title" className="site-h2 sec-h2 sec-h2-wide">
            <span className="sec-trust-desktop">Your device does the work. Your storage holds ciphertext.</span>
            <span className="sec-trust-mobile">Where your keys live.</span>
          </h2>
          <TrustDiagram />
        </section>

        <section className="sec-section" id="encryption" aria-labelledby="ways-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">FOUR WAYS IN</p>
          <h2 id="ways-title" className="site-h2 sec-h2">
            Four ways to open your keys.
          </h2>
          <ol className="sec-ways">
            {WAYS_IN.map((way) => (
              <li key={way.num} className="sec-way">
                <DotGlow
                  role={way.role}
                  width={342}
                  height={260}
                  cx={60}
                  cy={58}
                  radius={100}
                  className="sec-way-glow"
                />
                <span className={`sec-way-num sec-role-${way.role}`}>{way.num}</span>
                <div className="sec-way-copy">
                  <p className={`site-kicker sec-way-label sec-text-${way.role}`}>{way.label}</p>
                  <h3 className="sec-way-title">{way.title}</h3>
                  <p className="sec-way-body">{way.body}</p>
                  {way.tagline ? (
                    <p className="sec-way-tagline">{way.tagline}</p>
                  ) : null}
                </div>
                <SiteArt subject={way.subject} className="sec-way-art" />
              </li>
            ))}
          </ol>
        </section>

        <section className="sec-section" id="background-key" aria-labelledby="bgkey-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">BACKUPS WHILE SYNCTER IS CLOSED</p>
          <h2 id="bgkey-title" className="site-h2 sec-h2">
            Your device key runs backups in the background.
          </h2>
          <p className="site-lede sec-lede">{BG_KEY_LEDE}</p>
          <div className="sec-sees">
            <div className="sec-sees-half">
              <p className="site-kicker sec-text-cloud">WHAT THAT MEANS</p>
              <ul className="sec-sees-list">
                {BG_KEY_MEANS.map((item) => (
                  <li key={item} className="sec-sees-item sec-bullet-cloud">
                    {item}
                  </li>
                ))}
              </ul>
            </div>
            <div className="sec-sees-half">
              <p className="site-kicker sec-text-green">WHERE IT LIVES</p>
              <ul className="sec-sees-list">
                {BG_KEY_LIVES.map((item) => (
                  <li key={item} className="sec-sees-item sec-bullet-green">
                    {item}
                  </li>
                ))}
              </ul>
            </div>
          </div>
          <p className="sec-local">{BG_KEY_OFF}</p>
        </section>

        <section className="sec-section" id="privacy" aria-labelledby="sync-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">WHAT THE ACCOUNT SERVER SEES</p>
          <h2 id="sync-title" className="site-h2 sec-h2">
            What it can and cannot see.
          </h2>
          <div className="sec-sees">
            <div className="sec-sees-half">
              <p className="site-kicker sec-text-cloud">CAN SEE</p>
              <ul className="sec-sees-list">
                {CAN_SEE.map((item) => (
                  <li key={item} className="sec-sees-item sec-bullet-cloud">
                    {item}
                  </li>
                ))}
              </ul>
            </div>
            <div className="sec-sees-half">
              <p className="site-kicker sec-text-green">CANNOT SEE</p>
              <ul className="sec-sees-list">
                {CANNOT_SEE.map((item) => (
                  <li key={item} className="sec-sees-item sec-bullet-green">
                    {item}
                  </li>
                ))}
              </ul>
            </div>
          </div>
          <p className="sec-local">{LOCAL_BODY}</p>
        </section>

        <section className="sec-section" id="approval" aria-labelledby="approval-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">RESTORE APPROVAL</p>
          <h2 id="approval-title" className="site-h2 sec-h2">
            Approval is checked by the apps, not by encryption.
          </h2>
          <p className="sec-local">{APPROVAL_BODY}</p>
        </section>

        <section className="sec-section" id="open" aria-labelledby="open-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">OPEN BY DESIGN</p>
          <h2 id="open-title" className="site-h2 sec-h2">
            Open where it matters.
          </h2>
          <p className="site-lede sec-open-lede">
            A documented backup format, a native engine, and no opaque storage layer.
          </p>
          <div className="sec-open-grid">
            <div className="sec-open-copy">
              <div className="sec-code-card">
                <p className="sec-code-label">RESTIC LAYOUT</p>
                <div className="sec-code-lines">
                  <p className="sec-code-line">
                    <span>$</span> restic -r &lt;repo&gt; snapshots
                  </p>
                  <p className="sec-code-line sec-code-comment">
                    # asks for a password key that you added in Syncter
                  </p>
                </div>
              </div>
              <ul className="sec-open-list">
                {OPEN_BULLETS.map((item) => (
                  <li key={item}>{item}</li>
                ))}
              </ul>
            </div>
            <div className="sec-open-artcard sec-glow">
              <DotGlow role="green" width={548} height={392} cx={274} cy={170} radius={240} />
              <SiteArt subject="protected" className="sec-open-art" />
              <p className="site-cap sec-art-cap sec-open-art-cap">OPEN FORMAT · RESTIC-BASED</p>
            </div>
          </div>
        </section>
      </div>
    </SiteShell>
  );
}
