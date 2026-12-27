import { Directory, Encoding, Filesystem } from '@capacitor/filesystem';
import type { RecoveryFiles } from './mobile-recovery';

const directory = Directory.Library;
const current = 'scoretrackrr-recovery.json';
const previous = 'scoretrackrr-recovery.previous';
const pending = 'scoretrackrr-recovery.pending';

async function read(path: string) {
  try {
    const result = await Filesystem.readFile({ directory, path, encoding: Encoding.UTF8 });
    if (typeof result.data !== 'string') throw new Error('Expected a UTF-8 recovery file');
    return result.data;
  } catch (error) {
    if ((error as { code?: string })?.code === 'OS-PLUG-FILE-0008') return;
    throw error;
  }
}

// Never write over the only valid file. Both renames stay on the same volume.
export const recoveryFiles: RecoveryFiles = {
  async read() {
    return (await read(current)) ?? (await read(previous)) ?? (await read(pending));
  },
  async replace(data) {
    const { files } = await Filesystem.readdir({ directory, path: '' });
    const names = new Set(files.map((item) => item.name));
    await Filesystem.writeFile({ directory, path: pending, data, encoding: Encoding.UTF8 });
    if (names.has(current)) {
      if (names.has(previous)) await Filesystem.deleteFile({ directory, path: previous });
      await Filesystem.rename({ directory, from: current, to: previous });
    }
    await Filesystem.rename({ directory, from: pending, to: current });
    if (names.has(previous) || names.has(current))
      await Filesystem.deleteFile({ directory, path: previous });
  },
};
