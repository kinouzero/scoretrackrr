import { writable } from 'svelte/store';

export const mobileStorage = writable<'ready' | 'warning' | 'blocked'>('ready');

export const cloudSync = writable<import('./icloud').CloudSync | undefined>();
