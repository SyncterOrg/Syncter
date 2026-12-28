import type { Role } from './fig';

/* Tailwind only finds whole class names, so every role is written out. */

export const ROLE_TEXT: Record<Role, string> = {
  device: 'text-device',
  cloud: 'text-cloud',
  green: 'text-green',
  amber: 'text-amber',
  violet: 'text-violet',
  rose: 'text-rose',
  teal: 'text-teal',
};

export const ROLE_TILE: Record<Role, string> = {
  device: 'bg-tile-device',
  cloud: 'bg-tile-cloud',
  green: 'bg-tile-green',
  amber: 'bg-tile-amber',
  violet: 'bg-tile-violet',
  rose: 'bg-tile-rose',
  teal: 'bg-tile-teal',
};
