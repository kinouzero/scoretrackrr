import { writable } from 'svelte/store';

export const mobileStorage = writable<'ready' | 'warning' | 'blocked'>('ready');
