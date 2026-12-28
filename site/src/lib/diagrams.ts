import {
  ArrowLeftRight,
  CircleCheck,
  Clock,
  Cloud,
  Cog,
  Database,
  Eye,
  FileText,
  Folder,
  GitBranch,
  Globe,
  KeyRound,
  Laptop,
  LayoutDashboard,
  LockKeyhole,
  Server,
  SquareTerminal,
  type LucideIcon,
} from 'lucide-react';
import type { Role } from './fig';

/** The diagrams of the developer docs, on a canvas 688 pixels wide. */

type Point = [number, number];

export interface DiagramNode {
  x: number;
  y: number;
  w: number;
  h: number;
  title: string;
  sub: string;
  role: Role;
  icon?: LucideIcon;
  /** A number in place of the icon. */
  num?: number;
  /** The part the diagram is about: coloured edge and dot glow. One role per diagram. */
  hi?: boolean;
  /** Text at the right end of a wide box. */
  right?: string;
}

export interface DiagramEdge {
  points: Point[];
  label?: string;
  at?: Point;
  num?: number;
  both?: boolean;
  role?: Role;
}

export interface DiagramSpec {
  title: string;
  about: string;
  h: number;
  zones?: Array<{ x: number; y: number; w: number; h: number; title: string }>;
  nodes?: DiagramNode[];
  edges?: DiagramEdge[];
  /** x of each vertical line in a sequence. */
  lifelines?: number[];
  notes?: Array<{ x: number; y: number; text: string }>;
  columns?: Array<{ title: string; role: Role; items: string[] }>;
}

const node = (
  x: number,
  y: number,
  w: number,
  title: string,
  sub: string,
  role: Role,
  icon?: LucideIcon,
  more: Partial<DiagramNode> = {},
): DiagramNode => ({ x, y, w, h: 56, title, sub, role, icon, ...more });

const edge = (points: Point[], label?: string, more: Partial<DiagramEdge> = {}): DiagramEdge => ({ points, label, ...more });

const zone = (x: number, y: number, w: number, h: number, title: string) => ({ x, y, w, h, title });

/** Lines from several boxes into one, or from one box to several. */
const join = (from: Point[], via: number, to: Point) => from.map(([x, y]) => edge([[x, y], [via, y], [via, to[1]], to]));
const split = (from: Point, via: number, to: Point[]) => to.map(([x, y]) => edge([from, [via, from[1]], [via, y], [x, y]]));

const RUN: Array<[string, string, Role]> = [
  ['Read keys', 'by backup ID', 'green'],
  ['Open backup', 'load the index', 'cloud'],
  ['Take the lock', 'non-exclusive', 'amber'],
  ['Filter files', 'ignore rules', 'device'],
  ['Compare', 'with last version', 'device'],
  ['Encrypt, upload', 'new data only', 'cloud'],
  ['Save version', 'a restic snapshot', 'green'],
  ['Release lock', 'clean-up may run', 'amber'],
];

const TESTS: Array<[string, string, Role, string]> = [
  ['Unit and widget tests', 'flutter test · go test', 'green', 'no device'],
  ['Storage tests', 'go/tests/integration', 'cloud', 'Docker'],
  ['In-app tests', 'integration_test/', 'device', 'a device or desktop'],
  ['Full journey', 'tool/automation/run.mjs', 'violet', 'Appium'],
  ['Real cloud storage', 'go/tests/integration', 'amber', 'your credentials'],
];

const LINE = { app: 77, browser: 255, server: 433, provider: 611 };
const SIGN_IN: Array<[keyof typeof LINE, keyof typeof LINE, string]> = [
  ['app', 'server', 'start'],
  ['server', 'app', 'address + state'],
  ['app', 'browser', 'open address'],
  ['browser', 'provider', 'sign in and allow'],
  ['provider', 'app', 'back to the app with a code'],
  ['app', 'server', 'code + state'],
  ['server', 'provider', 'code + secret'],
  ['provider', 'server', 'tokens'],
  ['server', 'app', 'tokens, not stored here'],
];
const SENDER: Record<keyof typeof LINE, Role> = { app: 'device', browser: 'cloud', server: 'violet', provider: 'amber' };

const OUTPUTS: Array<[string, string]> = [
  ['macOS', '.dylib'],
  ['iOS', '.a'],
  ['Android', '.so per ABI'],
  ['Linux, Windows', '.so, .dll'],
  ['Web', '.wasm'],
];
const OUTPUT_Y = OUTPUTS.map((_, i) => 24 + i * 56);

export const DIAGRAMS = {
  'system-map': {
    title: 'System map',
    about: 'Backups run on the device and go straight to your storage. The sync server only handles accounts and locked keys.',
    h: 288,
    zones: [zone(0, 0, 430, 200, 'This device')],
    nodes: [
      node(16, 44, 170, 'Flutter app', 'screens, state', 'device', LayoutDashboard),
      node(244, 44, 170, 'Go engine', 'restic + rclone', 'device', Cog, { hi: true }),
      node(16, 128, 170, 'syncter.sqlite', 'lists, jobs', 'amber', Database),
      node(244, 128, 170, 'Local vault', 'keys, logins', 'green', LockKeyhole),
      node(530, 44, 158, 'Your storage', 'restic format', 'cloud', Cloud),
      node(530, 232, 158, 'Sync server', 'accounts', 'violet', Server),
    ],
    edges: [
      edge([[186, 72], [244, 72]], 'FFI/Wasm', { both: true }),
      edge([[101, 100], [101, 128]]),
      edge([[329, 100], [329, 128]], undefined, { both: true }),
      edge([[414, 72], [530, 72]], 'encrypted', { both: true, role: 'cloud', at: [482, 64] }),
      edge([[414, 88], [462, 88], [462, 260], [530, 260]], 'sign-in, locked keys', { both: true, role: 'violet', at: [386, 246] }),
    ],
    notes: [{ x: 0, y: 264, text: 'Backup data never goes through the sync server.' }],
  },
  'account-keys': {
    title: 'Account keys',
    about: 'Each way in opens its own sealed copy of one bundle key. That key opens the bundle, and the bundle holds the rest.',
    h: 266,
    nodes: [
      node(0, 0, 184, 'Account password', 'Argon2id', 'device', LockKeyhole),
      node(0, 70, 184, 'Recovery key', '32 characters', 'teal', FileText),
      node(0, 140, 184, 'Device key', 'one per device', 'amber', Laptop),
      node(0, 210, 184, 'Passkey', 'PRF output', 'cloud', KeyRound),
      node(262, 58, 176, 'Bundle key', 'a copy per key', 'violet', KeyRound, { hi: true }),
      node(262, 152, 176, 'Key bundle', 'encrypted', 'violet', Database),
      node(516, 35, 172, 'Backup keys', 'restic password', 'green', LockKeyhole),
      node(516, 105, 172, 'Storage logins', 'S3, SFTP, OAuth', 'green', Cloud),
      node(516, 175, 172, 'Settings', 'per backup', 'green', Cog),
    ],
    edges: [
      ...join([[184, 28], [184, 98], [184, 168], [184, 238]], 222, [262, 86]),
      edge([[350, 114], [350, 152]], 'opens', { at: [378, 137] }),
      ...split([438, 180], 477, [[516, 63], [516, 133], [516, 203]]),
    ],
  },
  'runtime-modes': {
    title: 'Three runtime modes',
    about: 'The same Go code, reached in different ways. Only the native apps can open folders on the device.',
    h: 312,
    zones: [zone(0, 0, 688, 96, 'native'), zone(0, 108, 688, 96, 'web_standalone'), zone(0, 216, 688, 96, 'web_embedded')],
    nodes: [
      node(16, 30, 180, 'Installed app', 'desktop, phone', 'device', Laptop),
      node(250, 30, 180, 'FFI library', 'librestic_ffi', 'device', Cog),
      node(484, 30, 188, 'All storage', 'also local folders', 'green', Folder, { hi: true }),
      node(16, 138, 180, 'Web page', 'any web host', 'cloud', Globe),
      node(250, 138, 180, 'Wasm module', 'syncter_ffi.wasm', 'cloud', Cog),
      node(484, 138, 188, 'Remote storage', 'no local folders', 'cloud', Cloud),
      node(16, 246, 180, 'Web page', 'from the sync server', 'violet', Server),
      node(250, 246, 180, 'Wasm module', 'syncter_ffi.wasm', 'violet', Cog),
      node(484, 246, 188, 'Remote storage', 'not the server disk', 'violet', Cloud),
    ],
    edges: [58, 166, 274].flatMap((y) => [edge([[196, y], [250, y]]), edge([[430, y], [484, y]])]),
  },
  'backup-run': {
    title: 'A backup run',
    about: 'The order of work. The lock is held from step 3 to step 8, so a clean-up on another device waits.',
    h: 194,
    nodes: RUN.map(([title, sub, role], i) =>
      node((i % 4) * 178, i < 4 ? 0 : 124, 154, title, sub, role, undefined, { num: i + 1, hi: i === 5 }),
    ),
    edges: [
      ...[28, 152].flatMap((y) => [0, 1, 2].map((i) => edge([[i * 178 + 154, y], [i * 178 + 178, y]]))),
      edge([[611, 56], [611, 90], [77, 90], [77, 124]]),
    ],
  },
  'engine-entry': {
    title: 'One engine, three ways in',
    about: 'Which package a call passes on its way to restic.',
    h: 366,
    zones: [zone(0, 0, 452, 96, 'Dart · core/ffi')],
    nodes: [
      node(16, 30, 200, 'FFIRepository', 'repository.dart', 'device', LayoutDashboard),
      node(252, 30, 184, 'Transport', 'bridge', 'device', ArrowLeftRight),
      node(0, 134, 216, 'Browser', 'go/cmd/wasm', 'cloud', Globe),
      node(236, 134, 216, 'Native app', 'go/cmd/ffi', 'device', Laptop),
      node(472, 134, 216, 'Command line', 'go/cmd/syncter', 'amber', SquareTerminal),
      node(236, 216, 452, 'Engine', 'go/internal/engine', 'violet', Cog),
      node(0, 298, 688, 'resticops', 'go/internal/resticops · open, lock, filter, prune, check, rewrite', 'green', LockKeyhole, { hi: true }),
    ],
    edges: [
      edge([[216, 58], [252, 58]]),
      edge([[344, 86], [344, 134]]),
      edge([[344, 114], [108, 114], [108, 134]]),
      edge([[344, 190], [344, 216]]),
      edge([[580, 190], [580, 216]]),
      edge([[462, 272], [462, 298]]),
      edge([[108, 190], [108, 298]]),
    ],
  },
  'storage-sign-in': {
    title: 'Storage sign-in',
    about: 'Google Drive, OneDrive and Dropbox. The server adds the app secret and passes the tokens on.',
    h: 420,
    lifelines: Object.values(LINE),
    nodes: [
      node(0, 0, 154, 'App', 'your device', 'device', Laptop),
      node(178, 0, 154, 'Browser', 'your device', 'cloud', Globe),
      node(356, 0, 154, 'Sync server', 'holds app secret', 'violet', Server, { hi: true }),
      node(534, 0, 154, 'Provider', 'cloud storage', 'amber', Cloud),
    ],
    edges: SIGN_IN.map(([from, to, label], i) =>
      edge([[LINE[from], 92 + i * 35], [LINE[to], 92 + i * 35]], label, { num: i + 1, role: SENDER[from] }),
    ),
    notes: [{ x: 0, y: 414, text: 'The engine keeps the tokens in the key store. Your own storage app skips the server.' }],
  },
  'one-host': {
    title: 'One host',
    about: 'What runs where, and which port is open. Backup files go from the devices straight to the storage.',
    h: 268,
    zones: [zone(214, 0, 474, 200, 'Your server')],
    nodes: [
      node(0, 44, 148, 'Devices', 'apps, CLI', 'device', Laptop),
      node(230, 44, 168, 'TLS proxy', 'Caddy, Nginx', 'cloud', Globe),
      node(446, 44, 226, 'Syncter container', '127.0.0.1:8080', 'violet', Server, { hi: true }),
      node(230, 128, 168, '.env', 'the secrets', 'amber', LockKeyhole),
      node(446, 128, 226, '/data volume', 'sync.db, share-data', 'green', Database),
      node(0, 212, 148, 'Your storage', 'backup files', 'cloud', Cloud),
    ],
    edges: [
      edge([[148, 72], [230, 72]], 'HTTPS', { at: [180, 64] }),
      edge([[398, 72], [446, 72]]),
      edge([[398, 156], [422, 156], [422, 88], [446, 88]]),
      edge([[559, 100], [559, 128]], undefined, { both: true }),
      edge([[74, 100], [74, 212]], 'direct', { role: 'cloud', at: [102, 160] }),
    ],
    notes: [{ x: 214, y: 246, text: 'Back up /data and DATA_ENCRYPTION_KEY together.' }],
  },
  'server-sees': {
    title: 'What the server can read',
    about: 'Every kind of data in one of four columns.',
    h: 196,
    columns: [
      { title: 'Stored, readable', role: 'amber', items: ['email address', 'devices and city', 'workspace names, roles', 'path and recipient of', '  a shared file'] },
      { title: 'Passes through', role: 'violet', items: ['Google Drive, OneDrive', '  and Dropbox sign-ins', 'not stored', 'not logged'] },
      { title: 'Stored, locked', role: 'device', items: ['key copies', 'key bundle', 'shared files', 'audit log entries'] },
      { title: 'Never sent', role: 'green', items: ['account password', 'recovery key', 'device key', 'passkey PRF output', 'your backup files'] },
    ],
  },
  'data-folder': {
    title: 'One data folder',
    about: 'The app, the CLI and the daemon share the same files. Whoever holds scheduler.lock runs the schedule.',
    h: 206,
    zones: [zone(0, 110, 688, 96, 'Data folder')],
    nodes: [
      node(0, 0, 216, 'Desktop app', 'app.lock while open', 'device', Laptop),
      node(236, 0, 216, 'syncter', 'one command', 'cloud', SquareTerminal),
      node(472, 0, 216, 'syncter daemon', 'no window', 'violet', Cog),
      node(16, 140, 200, 'Vault', 'syncter-vault.json', 'green', LockKeyhole),
      node(244, 140, 200, 'Database', 'syncter.sqlite', 'amber', Database),
      node(472, 140, 200, 'Schedule', 'scheduler.lock', 'violet', Clock, { hi: true }),
    ],
    edges: [108, 344, 580].map((x) => edge([[x, 56], [x, 110]], undefined, { both: true })),
  },
  regenerate: {
    title: 'What regen_all.sh makes',
    about: 'Which script makes which file. After a change on the left, everything to its right is stale.',
    h: 344,
    nodes: [
      node(0, 108, 156, 'Go source', 'go, restic-fork', 'cloud', SquareTerminal),
      node(0, 288, 156, 'Dart source', '@riverpod, drift', 'device', FileText),
      node(188, 108, 176, 'build_ffi.sh', '+ build_ios_ffi.sh', 'cloud', Cog, { hi: true }),
      node(188, 288, 176, 'build_runner', 'dart run', 'cloud', Cog, { hi: true }),
      ...OUTPUTS.map(([title, sub], i) => node(396, i * 56, 144, title, sub, 'cloud', undefined, { h: 48 })),
      node(396, 288, 144, '*.g.dart', 'in Git', 'device'),
      node(572, 108, 116, 'flutter build', 'each platform', 'green'),
    ],
    edges: [
      edge([[156, 136], [188, 136]]),
      edge([[156, 316], [188, 316]]),
      ...split([364, 136], 380, OUTPUT_Y.map((y): Point => [396, y])),
      edge([[364, 316], [396, 316]]),
      ...join([...OUTPUT_Y, 316].map((y): Point => [540, y]), 556, [572, 136]),
    ],
  },
  tests: {
    title: 'Which test to run',
    about: 'From seconds at the top to a full journey at the bottom.',
    h: 316,
    nodes: TESTS.map(([title, sub, role, needs], i) =>
      node(i * 36, i * 65, 688 - i * 36, title, sub, role, undefined, { num: i + 1, hi: i === 0, right: `needs ${needs}` }),
    ),
  },
  'pull-request': {
    title: 'From branch to main',
    about: 'Which checks run, and what has to pass.',
    h: 312,
    zones: [zone(0, 100, 688, 96, 'Checks · only the parts you changed, docs always')],
    nodes: [
      node(0, 0, 200, 'Your branch', 'feat/ fix/ docs/', 'device', GitBranch),
      node(244, 0, 200, 'Pull request', 'title is checked', 'device', FileText),
      node(16, 130, 150, 'Always', 'secrets, docs', 'amber'),
      node(184, 130, 150, 'App', 'analyze, test', 'device'),
      node(352, 130, 150, 'Engine', 'vet, test, race', 'cloud'),
      node(520, 130, 152, 'Website', 'lint, build', 'violet'),
      node(0, 256, 200, 'All checks', 'skipped counts as ok', 'green', CircleCheck),
      node(244, 256, 200, 'Review', 'one maintainer', 'violet', Eye),
      node(488, 256, 200, 'main', 'squashed, one commit', 'green', GitBranch, { hi: true }),
    ],
    edges: [
      edge([[200, 28], [244, 28]]),
      edge([[344, 56], [344, 100]]),
      edge([[100, 196], [100, 256]]),
      edge([[200, 284], [244, 284]]),
      edge([[444, 284], [488, 284]]),
    ],
  },
} satisfies Record<string, DiagramSpec>;

export type DiagramName = keyof typeof DIAGRAMS;
