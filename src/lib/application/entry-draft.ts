import type { JournalView } from '#lib/domain/journal';
// A pause does not change the turn. Independent result cards also survive a
// different player's submission, but corrections and undo always invalidate the draft.
export function entryDraftScope(view: JournalView, ownerId?: string): string {
  const { status, lastEventSequence } = view.projection;
  if (status === 'in_progress' || status === 'paused') {
    for (let i = view.audit.length - 1; i >= 0; i--) {
      const { action, event } = view.audit[i]!;
      if (action.type === 'pause' || action.type === 'resume') continue;
      if (ownerId && action.type === 'record' && action.ownerId !== ownerId) continue;
      return `${event.sequence}:in_progress`;
    }
  }
  return `${lastEventSequence}:${status}`;
}
