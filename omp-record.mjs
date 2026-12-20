import { createHash } from 'node:crypto';
import { readSync } from 'node:fs';
import { resolve } from 'node:path';

// Bind a menu choice to the file and header the scanner actually displayed.
// Metadata also covers later appends without hashing entire conversations.
export const HEAD_BYTES = 49152;
export function readRecord(fd, file, stat) {
  const { dev, ino, size, mtimeMs, ctimeMs } = stat;
  const bytes = Buffer.allocUnsafe(Math.min(HEAD_BYTES, size));
  if (readSync(fd, bytes, 0, bytes.length, 0) !== bytes.length) throw new Error('Short transcript read');
  const revision = createHash('sha256')
    .update(JSON.stringify([resolve(file), dev, ino, size, mtimeMs, ctimeMs]))
    .update(bytes).digest('hex');
  return { head: bytes, revision };
}
