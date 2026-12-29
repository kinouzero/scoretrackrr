import { parse, TYPE, type MessageFormatElement } from '@formatjs/icu-messageformat-parser';
import { bindMessages } from './bindings';
import type { MessageValues } from './catalog';
import english from './locales/en.json' with { type: 'json' };
import french from './locales/fr.json' with { type: 'json' };

const catalogs = { en: english, fr: french };
type Language = keyof typeof catalogs;
let language: Language = 'en';
export function setLocale(locale: Language) {
  language = locale;
}

export function formatScore(points: number) {
  return language === 'fr' ? String(points).replace('.', ',') : String(points);
}

// The embedded runtime can lack Intl. Journal messages use integer counts and
// select branches. Dates and other locale-dependent formatting belong to the OS.
const templates = new Map<string, MessageFormatElement[]>();
export function translate(key: string, values: MessageValues = {}, locale: Language = language) {
  const source = catalogs[locale][key as keyof typeof english]?.defaultMessage;
  if (!source) throw new Error('Missing translation: ' + key);
  if (!source.includes('{')) return source;
  const id = locale + ':' + key;
  let elements = templates.get(id);
  if (!elements) {
    elements = parse(source, { ignoreTag: true });
    templates.set(id, elements);
  }
  function format(items: MessageFormatElement[], count?: number): string {
    return items
      .map((part) => {
        if (part.type === TYPE.literal) return part.value;
        if (part.type === TYPE.pound) return String(count);
        const value = values[part.value];
        if (part.type === TYPE.argument || part.type === TYPE.number) return String(value ?? '');
        if (part.type === TYPE.select) {
          const branch = Object.hasOwn(part.options, String(value))
            ? part.options[String(value)]
            : undefined;
          return format((branch ?? part.options.other)!.value, count);
        }
        if (part.type === TYPE.plural) {
          const n = Number(value) - part.offset;
          const singular = Math.abs(n) === 1 || (locale === 'fr' && n === 0);
          const choice =
            part.options['=' + value] ??
            part.options[singular ? 'one' : 'other'] ??
            part.options.other!;
          return format(choice.value, n);
        }
        throw new Error('Unsupported score message: ' + key);
      })
      .join('');
  }
  return format(elements);
}
export const messages = bindMessages(translate);
