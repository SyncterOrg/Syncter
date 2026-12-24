/** The animated walkthroughs in public/tutorials, made by scripts/build_media.sh. */
export const TUTORIALS = {
  'first-backup': {
    title: 'Create your first backup',
    description: 'Choose a place, create it, back up.',
  },
  'app-tour': {
    title: 'Tour the app',
    description: 'Files, Backup, and Settings.',
  },
  'account-setup': {
    title: 'Set up account & storage',
    description: 'Email, password, and cloud provider.',
  },
} as const;

export type TutorialName = keyof typeof TUTORIALS;
