// node manage-omp.mjs check|rename|delete <file> <scanned revision> [title | id [registry write [unpin]]]
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { readRecord } from './omp-record.mjs';

const transcriptsDir = path.resolve(os.homedir(), '.omp', 'agent', 'sessions');
const [, , op, file, revision, argument, expectedWrite, unpin] = process.argv;

function rename(fd, size) {
  const title = argument?.replace(/\s+/g, ' ').trim();
  if (!title) throw new Error('Enter a non-empty conversation title.');
  const last = Buffer.allocUnsafe(1);
  if (fs.readSync(fd, last, 0, 1, size - 1) !== 1) throw new Error('Short transcript read');
  const line = JSON.stringify({ type: 'title', v: 1, title, source: 'user', updatedAt: new Date().toISOString() });
  fs.appendFileSync(fd, `${last[0] === 10 ? '' : '\n'}${line}\n`);
}

function checkDeletion(resolved) {
  // A different window can pin or change the registration while Node starts.
  // Never unlink on the strength of an in-memory or superseded preparation.
  const file = path.join(process.env.TERN_PLUGIN_DATA, 'kv.json');
  const registry = JSON.parse(fs.readFileSync(file, 'utf8'))['project-registry'];
  const pending = registry?.pending_unpin;
  const pins = registry?.pinned_conversation_ids;
  // Tern may encode an empty list as {}.
  const pinned = Array.isArray(pins) ? pins.includes(argument) : pins && Object.keys(pins).length;
  if (!argument || !registry || registry.write_id !== expectedWrite || pinned ||
      (unpin ? pending?.id !== argument || pending.file !== resolved : pending?.id === argument)) {
    throw new Error('Project pins changed. Refresh history and select the conversation again.');
  }
}

function manage() {
  const resolved = path.resolve(file);
  const folder = path.dirname(resolved);
  if (path.dirname(folder) !== transcriptsDir || !resolved.endsWith('.jsonl') ||
      !fs.lstatSync(folder).isDirectory() || !fs.lstatSync(resolved).isFile()) {
    throw new Error('Not a local OMP transcript.');
  }

  // Never create a missing file. Write only through the verified descriptor.
  const flags = op === 'check' ? fs.constants.O_RDONLY : fs.constants.O_RDWR | fs.constants.O_APPEND;
  const fd = fs.openSync(resolved, flags);
  try {
    const stat = fs.fstatSync(fd);
    const current = readRecord(fd, resolved, stat).revision;
    if (op === 'delete') checkDeletion(resolved);
    // An unlink takes a path, not a descriptor. Recheck the directory entry
    // after reading the header, including edits made during that read.
    const entry = fs.lstatSync(resolved);
    if (current !== revision || entry.nlink !== 1 || !entry.isFile() ||
        entry.dev !== stat.dev || entry.ino !== stat.ino || entry.size !== stat.size ||
        entry.mtimeMs !== stat.mtimeMs || entry.ctimeMs !== stat.ctimeMs) {
      throw new Error('Conversation changed. Refresh history and select it again.');
    }
    if (op === 'rename') rename(fd, stat.size);
    else if (op === 'delete') fs.unlinkSync(resolved);
    else if (op !== 'check') throw new Error('Unknown OMP history operation.');
  } finally {
    fs.closeSync(fd);
  }
}

try {
  manage();
  process.stdout.write(JSON.stringify({ ok: true, op }));
} catch (error) {
  const message = error.code === 'ENOENT' ? 'Conversation no longer available. Refresh history.'
    : ['EACCES', 'EPERM'].includes(error.code) ? 'Access denied. Check file permissions and try again.'
    : error.message;
  process.stderr.write(message);
  process.exitCode = 1;
}
