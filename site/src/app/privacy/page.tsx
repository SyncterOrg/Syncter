import type { Metadata } from 'next';
import type { ReactNode } from 'react';
import Link from 'next/link';
import { Container, Kicker, Lede } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';
import { CONTACT_PRIVACY } from '@/lib/site';

export const metadata: Metadata = {
  title: 'Privacy policy',
  description:
    'What Syncter stores about you, what it can never read, who runs the servers, and how to delete it all.',
  alternates: { canonical: '/privacy/' },
  openGraph: {
    title: 'Syncter privacy policy',
    description: 'What Syncter stores about you, what it can never read, and how to delete it all.',
    url: '/privacy/',
    images: [{ url: '/og/security.png', width: 1200, height: 630, alt: 'Syncter security and privacy' }],
  },
  twitter: { card: 'summary_large_image', images: ['/og/security.png'] },
};

const UPDATED = '30 December 2026';

type Section = { id: string; title: string; text?: string[]; list?: string[]; after?: string[] };

const SECTIONS: Section[] = [
  {
    id: 'short',
    title: 'The short version',
    list: [
      'Your files go from your device straight to the storage you chose. They never pass through our server, except a file you share: that one is encrypted on your device first.',
      'Backups, their keys and your storage logins are encrypted on your device. We cannot open them.',
      'You can use Syncter without an account.',
      'No ads, no analytics, no tracking, in the app or on this website. We do not sell or rent data.',
    ],
  },
  {
    id: 'no-account',
    title: 'Without an account',
    text: [
      'Syncter keeps everything on your device and in the storage you connect. It talks to our server only when you sign in to Google Drive, OneDrive or Dropbox, and when that sign-in is renewed. The sign-in passes through the server, and the server does not store it. If you use an app of your own there, the sign-in goes straight from your device to the provider.',
    ],
  },
  {
    id: 'account',
    title: 'What we store when you have an account',
    list: [
      'Your email address, whether it is confirmed, and when the account was made and last used.',
      'A sign-in key that your device makes from your password. We never receive the password.',
      'If you sign in with Google, Microsoft, GitHub, Apple or your company: that provider’s ID for you and the email address it gave us.',
      'Your devices: name, system, public keys, the city of the last sign-in, and when they were last active.',
      'Security alerts, the ways of two-step sign-in you turned on, and the public half of your passkeys.',
      'Encrypted copies of your keys, storage logins and settings. Only your devices can open them.',
      'Workspaces: names, members, roles, policies, invited email addresses, restore requests and the audit log.',
      'Shares: the recipient’s email address, the file’s path and size, and the encrypted content.',
    ],
    after: [
      'We use your internet address to find the city and to stop abuse. We do not store it.',
    ],
  },
  {
    id: 'google',
    title: 'Google user data',
    text: [
      'Sign in with Google gives us your Google account ID and email address. We use them only to sign you in.',
      'If you connect Google Drive, Syncter asks for access to the files it makes there, and to no others. Your device talks to Google Drive directly. The access passes through our server when you connect and when it is renewed; the server does not store it and never uses it to read your Drive. If you connect with a Google app of your own, Syncter on your device can open your whole Drive. That access and the keys of your app never pass through our server in a form it can read.',
      'You can take the access back at any time in your Google Account, under third-party connections.',
      'Syncter’s use and transfer of information received from Google APIs follows the Google API Services User Data Policy, including the Limited Use requirements. We do not use it for advertising, do not sell it, do not let people read it, and do not train AI models with it.',
    ],
  },
  {
    id: 'others',
    title: 'Who else handles data',
    list: [
      'Oracle Cloud, in India, runs the account server.',
      'Cloudflare delivers this website. It sees the internet address of visitors.',
      'Purelymail, in the United States, sends our emails (sign-in codes, security alerts and invites) and takes in mail sent to us. It sees the addresses and the text of each mail.',
      'The storage you connect holds your encrypted backups under your own contract with it.',
      'Apple or Google, if your phone backs itself up: Syncter adds a small copy of its settings to that backup, without your files. Folder and connection names in it are readable to them, depending on your phone’s backup settings.',
    ],
    after: ['We give data to authorities only when the law makes us. We can hand over only what is listed on this page.'],
  },
  {
    id: 'how-long',
    title: 'How long we keep it',
    list: [
      'Account data: until you delete the account. Deleting it in the app removes it from the database at once.',
      'Activity records of an account: 90 days.',
      'A share that ended: 24 hours.',
      'After an account is deleted, a scrambled form of its random device IDs stays for 180 days, so that those devices still learn to wipe their keys.',
      'Before each update we copy the database, in case the update fails. We keep the last ten copies, and deleted data leaves them as new copies replace old ones.',
    ],
  },
  {
    id: 'rights',
    title: 'Your choices',
    text: [
      'Delete your account in Settings → Sync across devices → Account security → Delete account. To see, correct or move the data we hold, or to object to its use, write to us. You can also complain to the data protection authority where you live.',
    ],
  },
  {
    id: 'self-hosted',
    title: 'Servers of other people',
    text: [
      'Anyone can run a Syncter server of their own. This page is about api.syncter.com and syncter.com only. Ask the person who runs another server about theirs.',
    ],
  },
];

const LINK = 'text-cloud underline underline-offset-3';

function PolicySection({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section id={id} aria-labelledby={`${id}-title`} className="mt-11 text-[15px]/[1.65] text-muted">
      <h2 id={`${id}-title`} className="mb-3 text-[21px]/[1.25] font-semibold tracking-[-0.4px] text-ink">
        {title}
      </h2>
      {children}
    </section>
  );
}

const paragraph = (line: string) => (
  <p key={line} className="mb-3">
    {line}
  </p>
);

export default function PrivacyPage() {
  return (
    <SiteShell>
      <Container as="article" narrow className="pt-9 pb-17.5 max-tablet:pt-4 max-tablet:pb-13.5">
        <Kicker>Privacy policy</Kicker>
        <h1 className="mt-3 text-[60px]/none font-[650] tracking-[-3px] max-tablet:text-[38px] max-tablet:tracking-[-1.9px]">
          What we know, and what we can’t.
        </h1>
        <Lede className="mt-5">Last changed on {UPDATED}.</Lede>
        {SECTIONS.map(({ id, title, text, list, after }) => (
          <PolicySection key={id} id={id} title={title}>
            {text?.map(paragraph)}
            {list ? (
              <ul className="mb-3 list-disc pl-5">
                {list.map((line) => (
                  <li key={line} className="mb-2">
                    {line}
                  </li>
                ))}
              </ul>
            ) : null}
            {after?.map(paragraph)}
          </PolicySection>
        ))}
        <PolicySection id="contact" title="Contact and changes">
          <p className="mb-3">
            Syncter is a project of SyncterOrg. Write to{' '}
            <a href={`mailto:${CONTACT_PRIVACY}`} className={LINK}>
              {CONTACT_PRIVACY}
            </a>
            .
          </p>
          <p className="mb-3">
            When this page changes, the date at the top changes too. What is encrypted and how is on the{' '}
            <Link href="/security/" className={LINK}>
              security page
            </Link>
            .
          </p>
        </PolicySection>
      </Container>
    </SiteShell>
  );
}
