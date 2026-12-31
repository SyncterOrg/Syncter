import type { ReactNode } from 'react';
import type { Metadata } from 'next';
import { Cloud, KeyRound, Laptop, type LucideIcon } from 'lucide-react';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
import { Container, Kicker, Lede, SectionHead } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';
import type { Role } from '@/lib/fig';
import { ROLE_TEXT, ROLE_TILE } from '@/lib/roles';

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
  role: Role;
  subject: string;
  label: string;
  title: string;
  body: string;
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
  'Share details you upload: the recipient email, file name and size are stored readable, and the recipient sees your email; shared file contents are encrypted on your device before upload',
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

const VAULT_LINES = ['Account password → Argon2id', 'Passkey → PRF', 'Recovery key → 32 characters'];

const SECTION = 'mt-18 max-tablet:mt-13.5';
const HERO_CARD = 'panel relative isolate flex flex-col items-center overflow-hidden px-6 pb-10';
const CAPTION = 'caps mt-auto text-center text-[9.5px]/[1.2] tracking-[1.3px] text-muted';

/** A list with small round bullets in the colour of a role. */
function Bullets({ items, dot, className }: { items: string[]; dot: string; className: string }) {
  return (
    <ul>
      {items.map((item) => (
        <li
          key={item}
          className={`relative text-muted before:absolute before:size-[5px] before:rounded-full ${dot} ${className}`}
        >
          {item}
        </li>
      ))}
    </ul>
  );
}

const TileIcon = ({ icon: Icon, role, className = '' }: { icon: LucideIcon; role: Role; className?: string }) => (
  <span
    aria-hidden
    className={`flex size-11.5 items-center justify-center rounded-[13px] text-white max-tablet:size-9 max-tablet:rounded-[10px] ${ROLE_TILE[role]} ${className}`}
  >
    <Icon width={24} height={24} strokeWidth={2} />
  </span>
);

/** Free places on a wide screen, a grid below 1100 px, one column on a phone. */
function TrustDiagram() {
  const title = 'text-[15px] font-[650] tracking-[-0.2px] max-tablet:text-[13px]';
  const label = 'mt-2.5 font-mono text-[9.5px] text-muted max-tablet:mt-2 max-tablet:text-[11px]';
  const card = 'rounded-[10px] bg-canvas inset-ring inset-ring-line';
  return (
    <div className="panel relative isolate mt-8 h-105 overflow-hidden max-desktop:grid max-desktop:h-auto max-desktop:grid-cols-[1fr_1fr] max-desktop:items-start max-desktop:gap-6 max-desktop:p-8 max-tablet:mt-5.5 max-tablet:block max-tablet:p-4.5">
      <DotGlow role="cloud" width={1296} cx={648} cy={190} radius={420} className="max-tablet:hidden" />
      <DotGlow role="cloud" width={342} cx={171} cy={230} radius={170} className="tablet:hidden" />

      <div className="desktop:absolute desktop:top-8 desktop:left-10 desktop:w-75">
        <p className={title}>This device</p>
        <div className="mt-3 flex gap-1 max-tablet:mt-2.5 max-tablet:gap-2">
          <TileIcon icon={Laptop} role="device" />
          <TileIcon icon={KeyRound} role="violet" />
        </div>
        <p className={label}>
          backup engine<span className="ml-9.5 max-tablet:ml-3.5">your keys</span>
        </p>
        <div className={`mt-5.5 w-75 p-4 max-tablet:mt-3.5 max-tablet:w-auto max-tablet:p-3 ${card}`}>
          <p className="mb-3.5 font-mono text-[8.5px] tracking-[1px] text-subtle max-tablet:mb-2 max-tablet:text-[9px]">
            DEVICE VAULT · WRAPS YOUR KEYS
          </p>
          <Bullets items={VAULT_LINES} dot="before:bg-device" className="pl-3.5 text-[12.5px]/7 before:top-[11px] before:left-0" />
        </div>
      </div>

      <div
        aria-hidden
        className="flex flex-col items-center gap-2 max-desktop:col-span-full max-tablet:mt-4 max-tablet:mb-1 desktop:absolute desktop:top-16 desktop:right-85 desktop:left-90"
      >
        <span className="text-[10px] font-semibold whitespace-nowrap text-muted">encrypted backup</span>
        <span className="dotted-line w-full" />
      </div>

      <div className="max-tablet:mt-4 desktop:absolute desktop:top-8 desktop:right-10 desktop:w-75">
        <p className={`tablet:text-right ${title}`}>Your storage</p>
        <TileIcon icon={Cloud} role="cloud" className="mt-3 max-tablet:mt-2.5 tablet:ml-auto" />
        <p className={`tablet:text-right ${label}`}>ciphertext only</p>
        <div className={`mt-5.5 w-75 px-5 py-4.5 max-tablet:mt-3 max-tablet:w-auto max-tablet:p-3.5 ${card}`}>
          <p className="text-[12.5px] font-semibold">Encrypted backups</p>
          <p className="mt-2 text-[10.5px]/[1.5] text-muted max-tablet:text-[12px]">
            Google Drive · OneDrive · Dropbox · S3 · B2 · R2 · SFTP · local
          </p>
        </div>
      </div>

      <div
        aria-hidden
        className="absolute top-33 left-1/2 h-40 w-px bg-[linear-gradient(to_bottom,var(--tone-faint)_50%,transparent_50%)] bg-size-[1px_8px] max-desktop:hidden"
      >
        <span className="absolute top-14 left-3.5 font-mono text-[9px] tracking-[0.4px] text-faint">optional</span>
      </div>

      <div
        className={`w-95 px-5 py-4 max-desktop:col-span-full max-desktop:w-auto max-desktop:max-w-105 max-desktop:justify-self-center max-tablet:mt-3.5 max-tablet:p-3.5 desktop:absolute desktop:top-73 desktop:left-1/2 desktop:-translate-x-1/2 ${card}`}
      >
        <p className="text-[12.5px] font-[650] max-tablet:text-[14px]">Syncter account server</p>
        <p className="mt-1.5 text-[10.5px] text-muted max-tablet:text-[12px]">accounts · encrypted key copies</p>
        <p className="mt-2.5 font-mono text-[8.5px] tracking-[0.6px] text-green max-tablet:text-[9.5px]/[1.4]">
          NOT BACKUP FILES · NOT YOUR KEYS
        </p>
      </div>
      <p className="text-[11px] text-muted max-desktop:col-span-full max-tablet:mt-3 max-tablet:text-[12px] desktop:absolute desktop:bottom-6 desktop:left-10">
        Backups never travel through the account server.
      </p>
    </div>
  );
}

function WayInRow({ num, role, subject, label, title, body }: WayIn) {
  return (
    <li className="relative isolate grid grid-cols-[58px_minmax(0,1fr)_200px] items-center gap-x-5 border-line py-5.5 tablet:border-t tablet:last:border-b max-tablet:mb-3 max-tablet:grid-cols-[minmax(0,1fr)_100px] max-tablet:gap-x-2.5 max-tablet:gap-y-2 max-tablet:overflow-hidden max-tablet:rounded-2xl max-tablet:bg-surface max-tablet:p-4.5 max-tablet:inset-ring max-tablet:inset-ring-line">
      <DotGlow role={role} width={342} cx={60} cy={58} radius={100} className="tablet:hidden" />
      <span
        className={`self-start font-mono text-[13px] font-semibold tracking-[0.8px] max-tablet:col-start-1 max-tablet:text-[12px] ${ROLE_TEXT[role]}`}
      >
        {num}
      </span>
      <div className="pt-0.5 max-tablet:col-start-1">
        <p className={`caps text-[9px] max-tablet:text-[10px] max-tablet:tracking-[1.3px] ${ROLE_TEXT[role]}`}>{label}</p>
        <h3 className="mt-2.5 max-w-180 text-[21px]/[1.2] font-[650] tracking-[-0.4px] max-tablet:mt-2 max-tablet:text-[16px]">
          {title}
        </h3>
        <p className="mt-2.5 max-w-190 text-[13.5px]/[1.55] text-muted max-tablet:text-[13px]">{body}</p>
      </div>
      <SiteArt subject={subject} className="w-50 max-tablet:col-start-2 max-tablet:row-[1/span_3] max-tablet:w-25" />
    </li>
  );
}

/** Two lists side by side, with a line between them. */
function TwoLists({ lists }: { lists: Array<{ title: string; items: string[]; role: Role; dot: string }> }) {
  return (
    <div className="panel mt-8 grid grid-cols-2 max-laptop:grid-cols-1 max-tablet:mt-5.5">
      {lists.map(({ title, items, role, dot }) => (
        <div
          key={title}
          className="border-line px-8 pt-6.5 pb-7 not-first:border-l max-laptop:not-first:border-t max-laptop:not-first:border-l-0 max-tablet:px-5 max-tablet:pt-4 max-tablet:pb-4.5"
        >
          <Kicker role={role} className="mb-5">
            {title}
          </Kicker>
          <Bullets items={items} dot={dot} className="pl-4.5 text-[13px]/[1.5] not-last:mb-3 before:top-[7px] before:left-0.5" />
        </div>
      ))}
    </div>
  );
}

const Note = ({ children }: { children: ReactNode }) => (
  <p className="mt-3.5 text-[13.5px]/[1.55] text-muted max-tablet:text-[13px]">{children}</p>
);

export default function SecurityPage() {
  return (
    <SiteShell>
      <Container className="pt-9 pb-17.5 max-tablet:pt-4 max-tablet:pb-13.5">
        <section
          aria-labelledby="sec-title"
          className="grid grid-cols-[640px_588px] items-start gap-x-17 max-board:grid-cols-1 max-board:gap-9 max-tablet:gap-0"
        >
          <div>
            <Kicker>Security &amp; privacy</Kicker>
            <h1
              id="sec-title"
              className="mt-3 text-[60px]/none font-[650] tracking-[-3px] max-tablet:text-[38px] max-tablet:tracking-[-1.9px]"
            >
              Only you can open
              <br />
              your backups.
            </h1>
            <Lede className="mt-5 max-w-145">{LEDE}</Lede>
            <p className="mt-6.5 font-mono text-[10px] tracking-[0.8px] text-faint max-tablet:mt-4 max-tablet:tracking-[0.5px]">
              BACKUPS ENCRYPTED ON YOUR DEVICE · ACCOUNT OPTIONAL
            </p>
          </div>
          <div
            className={`h-112 pt-10.5 max-desktop:max-w-147 max-tablet:mt-5.5 max-tablet:h-62.5 max-tablet:px-0 max-tablet:pt-3.5 max-tablet:pb-2.5 ${HERO_CARD}`}
          >
            <DotGlow role="green" width={588} cx={294} cy={210} radius={300} className="max-tablet:hidden" />
            <DotGlow role="green" width={342} cx={171} cy={110} radius={170} className="tablet:hidden" />
            <SiteArt subject="protected" className="w-85 max-tablet:w-47.5" />
            <p className={`max-tablet:text-[8.5px] ${CAPTION}`}>Ciphertext only</p>
          </div>
        </section>

        <section className={SECTION} aria-labelledby="trust-title">
          <SectionHead id="trust-title" kicker="Trust model at a glance" wide>
            <span className="max-tablet:hidden">Your device does the work. Your storage holds ciphertext.</span>
            <span className="tablet:hidden">Where your keys live.</span>
          </SectionHead>
          <TrustDiagram />
        </section>

        <section className={SECTION} id="encryption" aria-labelledby="ways-title">
          <SectionHead id="ways-title" kicker="Four ways in">
            Four ways to open your keys.
          </SectionHead>
          <ol className="mt-7.5 max-tablet:mt-5">
            {WAYS_IN.map((way) => (
              <WayInRow key={way.num} {...way} />
            ))}
          </ol>
        </section>

        <section className={SECTION} id="background-key" aria-labelledby="bgkey-title">
          <SectionHead id="bgkey-title" kicker="Backups while Syncter is closed">
            Your device key runs backups in the background.
          </SectionHead>
          <Lede className="mt-5 max-w-145">{BG_KEY_LEDE}</Lede>
          <TwoLists
            lists={[
              { title: 'What that means', items: BG_KEY_MEANS, role: 'cloud', dot: 'before:bg-cloud' },
              { title: 'Where it lives', items: BG_KEY_LIVES, role: 'green', dot: 'before:bg-green' },
            ]}
          />
          <Note>{BG_KEY_OFF}</Note>
        </section>

        <section className={SECTION} id="privacy" aria-labelledby="sync-title">
          <SectionHead id="sync-title" kicker="What the account server sees">
            What it can and cannot see.
          </SectionHead>
          <TwoLists
            lists={[
              { title: 'Can see', items: CAN_SEE, role: 'cloud', dot: 'before:bg-cloud' },
              { title: 'Cannot see', items: CANNOT_SEE, role: 'green', dot: 'before:bg-green' },
            ]}
          />
          <Note>{LOCAL_BODY}</Note>
        </section>

        <section className={SECTION} id="approval" aria-labelledby="approval-title">
          <SectionHead id="approval-title" kicker="Restore approval">
            Approval is checked by the apps, not by encryption.
          </SectionHead>
          <Note>{APPROVAL_BODY}</Note>
        </section>

        <section className={SECTION} id="open" aria-labelledby="open-title">
          <SectionHead id="open-title" kicker="Open by design">
            Open where it matters.
          </SectionHead>
          <p className="mt-4 max-w-155 text-[15px]/[1.55] text-muted max-tablet:text-[14px]">
            A documented backup format, a native engine, and no opaque storage layer.
          </p>
          <div className="mt-6 grid grid-cols-[minmax(0,680px)_548px] items-start gap-10 max-board:grid-cols-1 max-tablet:mt-4.5 max-tablet:gap-5">
            <div>
              <div className="panel mb-5.5 overflow-hidden rounded-[14px]">
                <p className="flex h-10.5 items-center border-b border-line px-4.5 font-mono text-[9.5px] tracking-[1.3px] text-muted">
                  RESTIC LAYOUT
                </p>
                <div className="px-4.5 pt-4 pb-4.5 font-mono text-[12.5px]/[1.7] max-tablet:text-[11px]">
                  <p>
                    <span className="text-faint">$</span> restic -r &lt;repo&gt; snapshots
                  </p>
                  <p className="text-faint max-tablet:hidden"># asks for a password key that you added in Syncter</p>
                </div>
              </div>
              <Bullets
                items={OPEN_BULLETS}
                dot="before:bg-green"
                className="mb-3 pl-4 text-[12.5px]/[1.5] max-tablet:text-[13px] before:top-[7px] before:left-0.5"
              />
            </div>
            <div className={`min-h-98 pt-16.5 max-tablet:hidden ${HERO_CARD}`}>
              <DotGlow role="green" width={548} cx={274} cy={170} radius={240} />
              <SiteArt subject="protected" className="w-80" />
              <p className={CAPTION}>Open format · restic-based</p>
            </div>
          </div>
        </section>
      </Container>
    </SiteShell>
  );
}
