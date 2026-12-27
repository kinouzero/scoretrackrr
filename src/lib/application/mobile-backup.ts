import { Capacitor } from '@capacitor/core';
import { Directory, Encoding, Filesystem } from '@capacitor/filesystem';
import { Share } from '@capacitor/share';

export async function shareBackup(text: string) {
  const directory = Directory.Cache;
  const folder = 'backups';
  const path = `${folder}/scoretrackrr-${Date.now()}.json`;
  const { uri } = await Filesystem.writeFile({
    path,
    data: text,
    directory,
    encoding: Encoding.UTF8,
    recursive: true,
  });
  const android = Capacitor.getPlatform() === 'android';
  let shared = false;
  try {
    // Android may return from the chooser before the recipient reads the file.
    if (android) {
      const { files } = await Filesystem.readdir({ directory, path: folder });
      for (const { name } of files) {
        const previous = `${folder}/${name}`;
        if (previous !== path && /^scoretrackrr-\d+\.json$/.test(name))
          await Filesystem.deleteFile({ directory, path: previous });
      }
    }
    await Share.share({ files: [uri] });
    shared = true;
  } catch (error) {
    // Both native Share implementations reject when the user closes the chooser.
    if (!(error instanceof Error && error.message === 'Share canceled')) throw error;
  } finally {
    if (!android || !shared) await Filesystem.deleteFile({ path, directory });
  }
}
