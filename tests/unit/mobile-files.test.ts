import { beforeEach, expect, it, vi } from 'vitest';
import { recoveryFiles } from '#lib/storage/mobile-files';

const disk = vi.hoisted(() => new Map<string, string>());
const rename = vi.hoisted(() =>
  vi.fn(async ({ from, to }: { from: string; to: string }) => {
    if (!disk.has(from) || disk.has(to)) throw new Error('Invalid rename');
    disk.set(to, disk.get(from)!);
    disk.delete(from);
  }),
);
vi.mock('@capacitor/filesystem', () => ({
  Directory: { Library: 'LIBRARY' },
  Encoding: { UTF8: 'utf8' },
  Filesystem: {
    rename,
    readdir: async () => ({ files: [...disk.keys()].map((name) => ({ name })) }),
    readFile: async ({ path }: { path: string }) => {
      if (!disk.has(path))
        throw Object.assign(new Error('Missing file'), { code: 'OS-PLUG-FILE-0008' });
      return { data: disk.get(path) };
    },
    writeFile: async ({
      path,
      data,
      directory,
    }: {
      path: string;
      data: string;
      directory: string;
    }) => {
      if (directory !== 'LIBRARY') throw new Error('Use application storage');
      disk.set(path, data);
    },
    deleteFile: async ({ path }: { path: string }) => disk.delete(path),
  },
}));

beforeEach(() => {
  disk.clear();
});
it('rotates a single private recovery file and removes stale copies', async () => {
  expect(await recoveryFiles.read()).toBeUndefined();
  await recoveryFiles.replace('one');
  await recoveryFiles.replace('two');
  await recoveryFiles.replace('three');
  expect(await recoveryFiles.read()).toBe('three');
  expect([...disk.values()]).toEqual(['three']);
});

it('recovers the committed version after interruption between renames and accepts the next write', async () => {
  await recoveryFiles.replace('committed');
  const move = rename.getMockImplementation()!;
  rename.mockImplementationOnce(move).mockRejectedValueOnce(new Error('interrupted'));
  await expect(recoveryFiles.replace('incomplete')).rejects.toThrow('interrupted');
  expect(await recoveryFiles.read()).toBe('committed');
  await recoveryFiles.replace('new');
  expect([...disk.values()]).toEqual(['new']);
});
