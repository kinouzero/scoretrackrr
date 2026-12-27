import { expect, test, vi } from 'vitest';
import { shareBackup } from '#lib/application/mobile-backup';

const native = vi.hoisted(() => ({
  getPlatform: vi.fn(),
  writeFile: vi.fn(async () => ({ uri: 'file:///cache/backups/test.json' })),
  readdir: vi.fn(async () => ({
    files: [{ name: 'scoretrackrr-1.json' }, { name: 'other.json' }],
  })),
  deleteFile: vi.fn(),
  share: vi.fn(),
}));
vi.mock('@capacitor/core', () => ({ Capacitor: native }));
vi.mock('@capacitor/share', () => ({ Share: native }));
vi.mock('@capacitor/filesystem', () => ({
  Filesystem: native,
  Directory: { Cache: 'cache' },
  Encoding: { UTF8: 'utf8' },
}));

test('Android keeps the latest export readable for the recipient and only cleans previous exports', async () => {
  vi.clearAllMocks();
  native.getPlatform.mockReturnValue('android');
  await shareBackup('{"players":[]}');
  expect(native.writeFile).toHaveBeenCalledWith(
    expect.objectContaining({ directory: 'cache', data: '{"players":[]}', encoding: 'utf8' }),
  );
  expect(native.share).toHaveBeenCalledWith({ files: ['file:///cache/backups/test.json'] });
  expect(native.deleteFile).toHaveBeenCalledExactlyOnceWith({
    directory: 'cache',
    path: 'backups/scoretrackrr-1.json',
  });
});

test.each(['ios', 'android'])(
  'canceling the %s chooser discards the temporary file without reporting an error',
  async (platform) => {
    vi.clearAllMocks();
    native.getPlatform.mockReturnValue(platform);
    native.share.mockRejectedValueOnce(new Error('Share canceled'));
    await shareBackup('{}');
    expect(native.deleteFile).toHaveBeenLastCalledWith({
      directory: 'cache',
      path: expect.stringMatching(/^backups\/scoretrackrr-\d{10,}\.json$/),
    });
  },
);

test('a failed share still reports the error and removes the file', async () => {
  vi.clearAllMocks();
  native.getPlatform.mockReturnValue('ios');
  native.share.mockRejectedValueOnce(new Error('Share unavailable'));
  await expect(shareBackup('{}')).rejects.toThrow('Share unavailable');
  expect(native.deleteFile).toHaveBeenCalledTimes(1);
});
