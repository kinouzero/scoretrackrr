import { version } from '../../../package.json';
export const appVersion = version;
export const repositoryUrl = 'https://github.com/kinouzero/scoretrackrr';
export const technologies = [
  'svelte',
  'sveltekit',
  'typescript',
  'tailwind',
  'dexie',
  'vite',
  'icu',
  import.meta.env.MODE === 'mobile' ? 'capacitor' : 'pwa',
] as const;
