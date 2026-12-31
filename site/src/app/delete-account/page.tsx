import type { Metadata } from 'next';
import Link from 'next/link';
import { Container, Kicker, Lede, TEXT_LINK, TextSection, TextTitle } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';
import { CONTACT_PRIVACY, LEGAL_NAME, WEB_APP_URL } from '@/lib/site';

export const metadata: Metadata = {
  title: 'Delete your account',
  description: 'How to delete your Syncter account, in the app or in a browser, and what is deleted and kept.',
  alternates: { canonical: '/delete-account/' },
};

const DELETED = [
  'Your email address, your sign-in key and the link to Google, Microsoft, GitHub, Apple or your company.',
  'Your devices, passkeys, ways of two-step sign-in, security alerts and activity records.',
  'The encrypted copies of your keys, storage logins and settings.',
  'Files you shared, and files shared with your confirmed email address, with the people you blocked and the reports about shares.',
  'Workspaces that only you are in. You leave the others.',
];

const KEPT = [
  'Your backups at your own storage, unless you choose “Also delete backups at storage”. Without your keys nobody can open them.',
  'A scrambled form of your random device IDs, for 180 days, so that those devices still learn to wipe their keys.',
  'Entries about you in the audit log of a workspace that goes on without you, with your email address. They are encrypted, and only the people there who may read the log can open them.',
  'If a workspace removed you before: a scrambled form of your email address, for as long as that workspace exists, so that an old invite link does not bring you back.',
  'If somebody reported a file: the email we got about it, with the file name and both email addresses, for as long as the case needs.',
  'If you signed in with Apple and Apple does not answer at once: the token that ends the connection there, for 7 days at most.',
  'Database copies that we make before an update, until ten newer ones replace them.',
];

const list = (lines: string[]) => (
  <ul className="mb-3 list-disc pl-5">
    {lines.map((line) => (
      <li key={line} className="mb-2">
        {line}
      </li>
    ))}
  </ul>
);

/** Google Play asks for this page: it must work for a person without the app. */
export default function DeleteAccountPage() {
  return (
    <SiteShell>
      <Container as="article" narrow className="pt-9 pb-17.5 max-tablet:pt-4 max-tablet:pb-13.5">
        <Kicker>Syncter account</Kicker>
        <TextTitle>Delete your account.</TextTitle>
        <Lede className="mt-5">
          This deletes your account of the Syncter app, by {LEGAL_NAME}, and its data at once. There is no undo.
        </Lede>
        <TextSection id="how" title="How to delete it">
          <ol className="mb-3 list-decimal pl-5">
            <li className="mb-2">
              Open Syncter. Without the app, open{' '}
              <a href={WEB_APP_URL} className={TEXT_LINK}>
                Syncter in your browser
              </a>{' '}
              and sign in.
            </li>
            <li className="mb-2">Go to Settings → Sync across devices → Account security → Delete account.</li>
            <li className="mb-2">Choose whether your backups at your storage are deleted too.</li>
            <li className="mb-2">Press and hold the button until it fills.</li>
          </ol>
          <p className="mb-3">
            If you own a workspace with other members, hand it over first. We send one email to say that the account
            is gone.
          </p>
        </TextSection>
        <TextSection id="no-sign-in" title="If you cannot sign in">
          <p className="mb-3">
            <Link href="/docs/guide/cloud-recovery/" className={TEXT_LINK}>
              Reset your password
            </Link>{' '}
            by email first. If that does not help, write to{' '}
            <a href={`mailto:${CONTACT_PRIVACY}?subject=Delete%20my%20account`} className={TEXT_LINK}>
              {CONTACT_PRIVACY}
            </a>{' '}
            from the email address of the account. We check that the address is yours, then we delete the account.
          </p>
        </TextSection>
        <TextSection id="deleted" title="What is deleted">
          {list(DELETED)}
        </TextSection>
        <TextSection id="kept" title="What stays, and for how long">
          {list(KEPT)}
          <p className="mb-3">
            Everything we store is on the{' '}
            <Link href="/privacy/" className={TEXT_LINK}>
              privacy page
            </Link>
            .
          </p>
        </TextSection>
      </Container>
    </SiteShell>
  );
}
