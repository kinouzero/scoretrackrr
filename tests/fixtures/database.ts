import 'fake-indexeddb/auto';
import { onTestFinished } from 'vitest';
import { LocalDatabase } from '../../src/lib/storage/database';

const connections = new Map<string, LocalDatabase[]>();

/** Pass an existing name only to reopen the same store or simulate another tab. */
export function openDatabase(name: string = crypto.randomUUID()) {
  const db = new LocalDatabase(name);
  const existing = connections.get(name);
  if (existing) {
    existing.push(db);
  } else {
    const handles = [db];
    connections.set(name, handles);
    onTestFinished(async () => {
      connections.delete(name);
      // Closing every handle first keeps IndexedDB from blocking deletion.
      for (const handle of handles) handle.close();
      await db.delete();
    });
  }
  return db;
}
