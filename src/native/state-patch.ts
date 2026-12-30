// Keep the on-disk file byte-for-byte identical. The native bridge already has
// the previous save for this session, so only transmit changed spans of text.
// JS, NSString and Kotlin String all index UTF-16. Never split a surrogate pair.
const BLOCK = 1024;
type Span = { text: string; start: number; end: number };

export function statePatch(previous: string, next: string) {
  if (next.length < 8 * BLOCK) return;
  const spans: Span[] = [];
  let written = 0;
  let source = 0;
  // Bound searches on unrelated inputs (e.g. changing the roster or a photo).
  let searches = 8;
  for (let cursor = 0; cursor + BLOCK <= next.length && searches > 0;) {
    let end = cursor + BLOCK;
    if (/[\uD800-\uDBFF]/.test(next[end - 1]!)) end++;
    const chunk = next.slice(cursor, end);
    if (cursor === written && spans.length && previous.startsWith(chunk, source)) {
      source += chunk.length;
      spans[spans.length - 1]!.end = source;
      written = end;
    } else {
      searches--;
      const start = previous.indexOf(chunk, source);
      if (start >= 0) {
        source = start + chunk.length;
        spans.push({ text: next.slice(written, cursor), start, end: source });
        written = end;
      }
    }
    cursor = end;
  }
  // A large insertion or several edits can exhaust the search budget before
  // unchanged events and photos. Copy that suffix without searching again.
  let tail = next.length;
  let start = previous.length;
  while (tail - written >= BLOCK && start - source >= BLOCK) {
    let size = BLOCK;
    if (/[\uDC00-\uDFFF]/.test(next[tail - size]!)) size++;
    if (
      size > tail - written ||
      size > start - source ||
      !previous.endsWith(next.slice(tail - size, tail), start)
    )
      break;
    tail -= size;
    start -= size;
  }
  if (start < previous.length) {
    spans.push({ text: next.slice(written, tail), start, end: previous.length });
    written = next.length;
  }
  if (spans.length) return { spans, tail: next.slice(written), length: next.length };
}
