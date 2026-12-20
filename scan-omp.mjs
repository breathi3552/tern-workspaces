// Fast scanner for local OMP conversation transcripts (~/.omp/agent/sessions/*/*.jsonl).
// Outputs JSON: { byCwd: { [normCwd]: Array<{ id, file, cwd, title, updatedAt, revision }> } }
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import crypto from "node:crypto";
import { HEAD_BYTES, readRecord } from './omp-record.mjs';

const AGENT_DIR = path.join(os.homedir(), '.omp', 'agent');
const IS_WIN = process.platform === "win32";
const MAX_FILES_PER_DIR = 120;
// Scan backwards without decoding large message bodies or splitting UTF-8 characters.
function latestTitle(fd, end) {
  const chunk = Buffer.allocUnsafe(65536);
  let suffix = Buffer.alloc(0);
  while (end > 0) {
    const size = Math.min(chunk.length, end);
    end -= size;
    if (fs.readSync(fd, chunk, 0, size, end) !== size) throw new Error('Short transcript read');
    let stop = size;
    while (stop > 0) {
      const start = chunk.lastIndexOf(10, stop - 1) + 1;
      const part = chunk.subarray(start, stop);
      if (!start && end) {
        suffix = Buffer.concat([part, suffix], Math.min(65536, part.length + suffix.length));
        break;
      }
      if (part[0] === 123 && /"(?:title|session_info)"/.test(part.toString('utf8', 0, 128) + (part.length < 128 ? suffix.toString('utf8', 0, 128) : ''))) {
        try {
          const obj = JSON.parse(Buffer.concat([part, suffix]).toString());
          if (obj.type === 'title' && obj.title) return String(obj.title).trim();
          if (obj.type === 'session_info' && obj.name) return String(obj.name).trim();
        } catch { /* incomplete record */ }
      }
      suffix = Buffer.alloc(0);
      stop = start - 1;
    }
  }
  return null;
}
let cacheDir = null;
const pinned = new Set();
const openFiles = new Set();
for (const arg of process.argv.slice(2)) {
  if (arg.startsWith("--cache-dir=")) {
    const dir = arg.slice("--cache-dir=".length);
    if (dir) cacheDir = dir;
  } else if (arg.startsWith('--open=')) {
    openFiles.add(arg.slice('--open='.length));
  } else if (!arg.startsWith("--")) {
    pinned.add(arg);
  }
}

function normPath(p) {
  if (!p || typeof p !== "string") return "";
  let s = p.trim().replace(/\\/g, "/");
  if (s.length > 1 && s.endsWith("/")) s = s.replace(/\/+$/, "");
  if (IS_WIN) s = s.toLowerCase();
  return s;
}

function stripTags(text) {
  return text
    .replace(/<system-reminder>[\s\S]*?<\/system-reminder>/gi, "")
    .replace(/<[^>]+>/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

function extractText(content) {
  if (typeof content === "string") return stripTags(content);
  if (Array.isArray(content)) {
    for (const part of content) {
      if (part && part.type === "text" && typeof part.text === "string") {
        const cleaned = stripTags(part.text);
        if (cleaned) return cleaned;
      }
    }
  }
  return "";
}

function getLatestTitle(filePath, stat, fd, size) {
  if (!cacheDir) return latestTitle(fd, size);
  let cacheFile;
  try {
    const absPath = path.resolve(filePath);
    const hash = crypto.createHash("sha256").update(absPath).digest("hex");
    cacheFile = path.join(cacheDir, `${hash}.json`);
    const raw = fs.readFileSync(cacheFile, "utf8");
    const cached = JSON.parse(raw);
    if (
      cached &&
      typeof cached === "object" &&
      cached.size === stat.size &&
      cached.mtimeMs === stat.mtimeMs &&
      cached.ctimeMs === stat.ctimeMs &&
      cached.ino === stat.ino &&
      (cached.title === null || typeof cached.title === "string")
    ) {
      return cached.title;
    }
  } catch {}

  const title = latestTitle(fd, size);
  if (cacheFile) {
    let tmpFile;
    try {
      fs.mkdirSync(cacheDir, { recursive: true });
      tmpFile = `${cacheFile}.${process.pid}.${Math.random().toString(36).slice(2)}.tmp`;
      fs.writeFileSync(
        tmpFile,
        JSON.stringify({
          size: stat.size,
          mtimeMs: stat.mtimeMs,
          ctimeMs: stat.ctimeMs,
          ino: stat.ino,
          title,
        }),
      );
      fs.renameSync(tmpFile, cacheFile);
    } catch {
      if (tmpFile) {
        try { fs.unlinkSync(tmpFile); } catch {}
      }
    }
  }
  return title;
}

function parseOmpConversation(filePath, stat, requirePinned = false) {
  let fd;
  try {
    fd = fs.openSync(filePath, "r");
    const size = stat.size;
    const { head, revision } = readRecord(fd, filePath, stat);
    const headLines = head.toString('utf8').split(/\r?\n/);

    let id = null;
    let cwd = "";
    let title = "";
    let timestamp = stat.mtimeMs;

    for (const line of headLines) {
      if (!line || line[0] !== "{") continue;
      let obj;
      try { obj = JSON.parse(line); } catch { continue; }
      if (obj.type === "session") {
        if (obj.id) id = obj.id;
        if (obj.cwd) cwd = obj.cwd;
        if (obj.timestamp) {
          const t = Date.parse(obj.timestamp);
          if (!Number.isNaN(t)) timestamp = t;
        }
        if (obj.title && !title) title = String(obj.title).trim();
      } else if (obj.type === "title" && obj.title) {
        title = String(obj.title).trim();
      } else if (obj.type === "session_info" && obj.name && !title) {
        title = String(obj.name).trim();
      } else if (obj.type === "message" && obj.message?.role === "user" && !title) {
        const txt = extractText(obj.message.content);
        if (txt) title = txt;
      }
    }

    if (!normPath(cwd)) { skipped++; return null; }
    // IDs are also used in project-tree actions and pin lookups.
    if (typeof id !== 'string' || !/^\w[\w-]*$/.test(id)) { skipped++; return null; }
    if (requirePinned && !pinned.has(id)) return null;

    if (size > HEAD_BYTES) title = getLatestTitle(filePath, stat, fd, size) || title;

    if (!title) title = id.slice(0, 8);
    if (title.length > 72) title = title.slice(0, 71) + "…";

    return { id, file: filePath, cwd, title, revision, updatedAt: stat.mtimeMs || timestamp };
  } catch {
    skipped++;
    return null;
  } finally {
    if (fd !== undefined) {
      try { fs.closeSync(fd); } catch {}
    }
  }
}

let skipped = 0;
function scan() {
  const rootDir = path.join(AGENT_DIR, 'sessions');
  const byCwd = Object.create(null);
  const missing = new Set(pinned);
  const overflow = [];
  const hints = new Map();
  function pinPath(id) {
    return path.join(cacheDir, `pin-${crypto.createHash('sha256').update(id).digest('hex')}`);
  }
  if (cacheDir) {
    for (const id of pinned) {
      try { hints.set(fs.readFileSync(pinPath(id), 'utf8'), id); } catch { /* first scan */ }
    }
  }
  function include(fp, st, onlyPinned) {
    const parsed = parseOmpConversation(fp, st, onlyPinned);
    if (!parsed) return;
    if (missing.delete(parsed.id) && cacheDir && hints.get(fp) !== parsed.id) {
      try {
        fs.mkdirSync(cacheDir, { recursive: true });
        fs.writeFileSync(pinPath(parsed.id), fp);
      } catch { /* hints are optional */ }
    }
    const key = normPath(parsed.cwd);
    (byCwd[key] ??= []).push(parsed);
  }
  let projDirs;
  try {
    projDirs = fs.readdirSync(rootDir, { withFileTypes: true });
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
    return byCwd;
  }

  for (const dirEnt of projDirs) {
    if (!dirEnt.isDirectory()) continue;
    const subDir = path.join(rootDir, dirEnt.name);
    let entries;
    try {
      entries = fs.readdirSync(subDir, { withFileTypes: true });
    } catch {
      skipped++;
      continue;
    }

    const files = [];
    for (const ent of entries) {
      if (!ent.isFile() || !ent.name.endsWith(".jsonl")) continue;
      const fp = path.join(subDir, ent.name);
      try {
        const st = fs.statSync(fp);
        if (st.size > 0) files.push({ fp, st });
      } catch { skipped++; }
    }
    files.sort((a, b) => b.st.mtimeMs - a.st.mtimeMs);
    for (const [index, { fp, st }] of files.entries()) {
      const isOverflow = index >= MAX_FILES_PER_DIR;
      if (isOverflow) {
        if (!missing.size) break;
        const base = path.basename(fp, '.jsonl');
        if (!missing.has(hints.get(fp)) && !missing.has(base) && !missing.has(base.split('_').pop())) {
          overflow.push(files[index]);
          continue;
        }
      }
      include(fp, st, isOverflow);
    }
  }

  // Imported files need not encode the conversation ID in their name. Probe only
  // unresolved pins after every directory's recent entries and hints were tried.
  for (const { fp, st } of overflow) {
    if (!missing.size) break;
    include(fp, st, true);
  }

  for (const key of Object.keys(byCwd)) {
    byCwd[key].sort((a, b) => b.updatedAt - a.updatedAt);
  }
  return byCwd;
}

// OMP's terminal links contain the cwd and current transcript on separate
// lines. These are change notifications only; Tern owns live identity.
function terminalLinks() {
  const links = Object.create(null);
  if (!openFiles.size) return links;
  const folder = path.join(AGENT_DIR, 'terminal-sessions');
  let entries;
  try { entries = fs.readdirSync(folder, { withFileTypes: true }); }
  catch { return links; } // OMP does not write links for every terminal.
  const bytes = Buffer.allocUnsafe(16384);
  for (const entry of entries) {
    if (!entry.isFile()) continue;
    const file = path.join(folder, entry.name);
    let fd;
    try {
      fd = fs.openSync(file, 'r');
      const count = fs.readSync(fd, bytes, 0, bytes.length, 0);
      const target = bytes.toString('utf8', 0, count).split(/\r?\n/, 2)[1];
      if (target && openFiles.has(normPath(target))) links[file] = target;
    } catch { /* a terminal may have closed */ }
    finally { if (fd !== undefined) fs.closeSync(fd); }
  }
  return links;
}

const byCwd = scan();
process.stdout.write(JSON.stringify({ nowMs: Date.now(), byCwd, skipped, links: terminalLinks() }));
