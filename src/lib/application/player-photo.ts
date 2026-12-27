// Decode locally, crop to a square and re-encode so the original metadata never enters a backup.
export async function playerPhoto(file: File): Promise<string> {
  if (
    !file.size ||
    file.size > 20 * 1024 * 1024 ||
    !/^image\/(jpeg|png|webp|heic|heif|avif|gif)$/i.test(file.type)
  )
    throw new Error('INVALID_PHOTO');
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    const { naturalWidth: width, naturalHeight: height } = image;
    const side = Math.min(width, height);
    if (!side || width * height > 64_000_000) throw new Error('INVALID_PHOTO');
    const canvas = document.createElement('canvas');
    const size = Math.min(side, 256);
    canvas.width = canvas.height = size;
    const context = canvas.getContext('2d');
    if (!context) throw new Error('INVALID_PHOTO');
    context.fillStyle = '#fff';
    context.fillRect(0, 0, size, size);
    context.drawImage(image, (width - side) / 2, (height - side) / 2, side, side, 0, 0, size, size);
    const data = canvas.toDataURL('image/jpeg', 0.85);
    if (!data.startsWith('data:image/jpeg;base64,') || data.length > 180_000)
      throw new Error('INVALID_PHOTO');
    return data;
  } finally {
    URL.revokeObjectURL(url);
  }
}
