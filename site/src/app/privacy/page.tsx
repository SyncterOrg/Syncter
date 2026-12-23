import type { Metadata } from 'next';
import Link from 'next/link';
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

const UPDATED = '23 December 2026';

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
      'Cloudflare delivers this website and forwards mail sent to us. It sees the internet address of visitors.',
      'Resend sends our emails: sign-in codes, security alerts and invites. It sees the address and the text of each mail.',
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

export default function PrivacyPage() {
  return (
    <SiteShell>
      <article className="site-container sec-page legal-page">
        <p className="site-kicker site-kicker-cloud">PRIVACY POLICY</p>
        <h1 className="site-h1 sec-h1">What we know, and what we can’t.</h1>
        <p className="site-lede sec-lede">Last changed on {UPDATED}.</p>
        {SECTIONS.map((section) => (
          <section key={section.id} id={section.id} className="legal-section" aria-labelledby={`${section.id}-title`}>
            <h2 id={`${section.id}-title`}>{section.title}</h2>
            {section.text?.map((line) => <p key={line}>{line}</p>)}
            {section.list ? (
              <ul>
                {section.list.map((line) => (
                  <li key={line}>{line}</li>
                ))}
              </ul>
            ) : null}
            {section.after?.map((line) => <p key={line}>{line}</p>)}
          </section>
        ))}
        <section className="legal-section" id="contact" aria-labelledby="contact-title">
          <h2 id="contact-title">Contact and changes</h2>
          <p>
            Syncter is a project of SyncterOrg. Write to <a href={`mailto:${CONTACT_PRIVACY}`}>{CONTACT_PRIVACY}</a>.
          </p>
          <p>
            When this page changes, the date at the top changes too. What is encrypted and how is on the{' '}
            <Link href="/security/">security page</Link>.
          </p>
        </section>
      </article>
    </SiteShell>
  );
}
