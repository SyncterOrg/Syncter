import type { Metadata } from 'next';
import Link from 'next/link';
import { Container, Kicker, Lede, TEXT_LINK, TextSection, TextTitle } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';
import { CONTACT_HELLO, LEGAL_NAME } from '@/lib/site';

export const metadata: Metadata = {
  title: 'Terms of use',
  description: 'The rules for Syncter accounts and shared files, how to report a file, and what we do about abuse.',
  alternates: { canonical: '/terms/' },
};

const UPDATED = '31 December 2026';

type Section = { id: string; title: string; text?: string[]; list?: string[]; after?: string[] };

const BEFORE_CONTACT: Section[] = [
  {
    id: 'who',
    title: 'What these terms cover',
    text: [
      `Syncter is made by ${LEGAL_NAME}, in India (“we”). These terms are between you and us. They cover the Syncter app, syncter.com, and accounts and shares on api.syncter.com.`,
      'Anyone can run a Syncter server of their own. The person who runs it sets the rules for it, and answers for it.',
      'By creating an account or sharing a file you agree to these terms. If you do not agree, use Syncter without an account, or not at all.',
    ],
  },
  {
    id: 'account',
    title: 'Your account',
    list: [
      'You must be 13 or older, or as old as the law where you live asks for an account of your own. If you are not an adult there, a parent or guardian must agree to these terms for you.',
      'Use an email address that is yours, and keep your password, your recovery key and your devices safe.',
      'Nobody can open your backups without your keys, and neither can we. If you lose your password and your recovery key, we cannot bring your data back.',
      'You can delete your account at any time.',
    ],
  },
  {
    id: 'your-files',
    title: 'Your files stay yours',
    text: [
      'We get no rights to your files. Backups go to the storage you chose, under your own contract with that provider. A file you share is stored on our server, encrypted, only to hand it to the people you chose.',
    ],
  },
];

const NOT_ALLOWED = [
  'Sexual content that involves children, in any form. We report it to the authorities.',
  'Viruses and other harmful software, scams, and files made to steal passwords or money.',
  'Threats, harassment, and content that calls for violence, terrorism or hatred against people.',
  'Sexual pictures or videos of a person who did not agree to them being shared.',
  'Private data of other people that you have no right to share.',
  'Files that break somebody else’s copyright or other rights.',
  'Spam: files that people did not ask for, sent in bulk.',
  'Anything else that is against the law.',
];

const AFTER_REPORT: Section[] = [
  {
    id: 'abuse',
    title: 'What we do about it',
    text: [
      'We look at every report, normally within 24 hours. If the rules were broken, we end the share and turn off sharing for the account. For serious or repeated cases we delete the account.',
      'Shared files are encrypted, so we cannot look inside them, and we do not scan them. We decide with what the report, the file name and the link tell us. If you think we got it wrong, write to us.',
      'Please do not try to break into, overload or get around the limits of our server.',
    ],
  },
  {
    id: 'service',
    title: 'The service',
    text: [
      'Syncter costs nothing today. We can change it, limit it, or stop the server. We say so at least 30 days before the server stops, unless the law or an attack leaves no time. Your backups are at your own storage and open without our server.',
      'Syncter is given as it is. We work to keep it safe and running, but we cannot promise that it never fails. Keep a second copy of files you cannot lose, and test that you can recover them.',
      'As far as the law allows, we are not liable for lost data, lost profit or other indirect damage. Nothing here limits what the law does not let us limit, such as liability for intent or gross negligence.',
    ],
  },
  {
    id: 'law',
    title: 'Law',
    text: [
      'The law of India applies to these terms. If you are a consumer, you also keep the rights that the law of the country you live in gives you, and you can go to the courts there.',
      'If one of these terms does not hold, the others still do. If you got the app from the App Store or Google Play, Apple or Google are not a party to these terms and do not answer for the app.',
    ],
  },
];

const paragraph = (line: string) => (
  <p key={line} className="mb-3">
    {line}
  </p>
);

const bullets = (lines: string[]) => (
  <ul className="mb-3 list-disc pl-5">
    {lines.map((line) => (
      <li key={line} className="mb-2">
        {line}
      </li>
    ))}
  </ul>
);

const section = ({ id, title, text, list, after }: Section) => (
  <TextSection key={id} id={id} title={title}>
    {text?.map(paragraph)}
    {list ? bullets(list) : null}
    {after?.map(paragraph)}
  </TextSection>
);

const hello = (
  <a href={`mailto:${CONTACT_HELLO}`} className={TEXT_LINK}>
    {CONTACT_HELLO}
  </a>
);

/** The app asks for agreement to this page at sign-up and before the first share. */
export default function TermsPage() {
  return (
    <SiteShell>
      <Container as="article" narrow className="pt-9 pb-17.5 max-tablet:pt-4 max-tablet:pb-13.5">
        <Kicker>Terms of use</Kicker>
        <TextTitle>The rules, in plain words.</TextTitle>
        <Lede className="mt-5">Last changed on {UPDATED}.</Lede>
        {BEFORE_CONTACT.map(section)}
        <TextSection id="sharing" title="What you may not share">
          <p className="mb-3">You answer for the files you share. Share only files you have the right to share. Not allowed:</p>
          {bullets(NOT_ALLOWED)}
        </TextSection>
        <TextSection id="report" title="Report or block somebody">
          <p className="mb-3">
            In the app, open Shares. Choose … beside a file somebody sent you, then Report or Block. Paste a share link
            there to report it. After a block you no longer see what that person shares with you.
          </p>
          <p className="mb-3">Without the app or an account, write to {hello} and say what is wrong. Leave out the part of the link after the # sign: it opens the file.</p>
        </TextSection>
        {AFTER_REPORT.map(section)}
        <TextSection id="code" title="The program itself">
          <p className="mb-3">
            Syncter’s code has a licence of its own, the{' '}
            <a href="https://www.gnu.org/licenses/agpl-3.0.html" className={TEXT_LINK}>
              GNU Affero General Public License 3.0
            </a>
            . These terms take away none of the rights it gives you. The licences of the software inside the app are in
            Settings → About &amp; help → Open-source licences.
          </p>
        </TextSection>
        <TextSection id="contact" title="Contact and changes">
          <p className="mb-3">
            Write to {hello}. What we store about you is in the{' '}
            <Link href="/privacy/" className={TEXT_LINK}>
              privacy policy
            </Link>
            , and how to leave is on{' '}
            <Link href="/delete-account/" className={TEXT_LINK}>
              delete your account
            </Link>
            .
          </p>
          <p className="mb-3">
            When these terms change, the date at the top changes too. If a change takes something away from you, we tell
            you by email or in the app before it applies.
          </p>
        </TextSection>
      </Container>
    </SiteShell>
  );
}
