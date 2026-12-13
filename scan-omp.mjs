// Fast scanner for local omp session transcripts (~/.omp/agent/sessions/*/*.jsonl).
// Outputs JSON: { byCwd: { [normCwd]: Array<{ id, file, cwd, title, updatedAt }> } }
import fs from "node:fs";
import path from "node:path";
import os from "node:os";

const HOME = os.homedir();
const IS_WIN = process.platform === "win32";
const MAX_FILES_PER_DIR = 120;
const HEAD_BYTES = 49152;
const TAIL_BYTES = 4096;
const pinned = new Set(process.argv.slice(2));

function normPath(p) {
  if (!p || typeof p !== "string") return "";
  let s = p.trim().replace(/\\/g, "/");
  if (s.length > 1 && s.endsWith("/")) s = s.replace(/\/+$/, "");
  if (IS_WIN) s = s.toLowerCase();
  return s;
}

function readSlice(fd, start, len) {
  const buf = Buffer.allocUnsafe(len);
  const bytesRead = fs.readSync(fd, buf, 0, len, start);
  return buf.toString("utf8", 0, bytesRead);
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

function parseJsonlSession(filePath, stat) {
  let fd;
  try {
    fd = fs.openSync(filePath, "r");
    const size = stat.size;
    const headStr = readSlice(fd, 0, Math.min(HEAD_BYTES, size));
    const headLines = headStr.split(/\r?\n/);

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

    if (size > HEAD_BYTES) {
      const tailStart = Math.max(0, size - TAIL_BYTES);
      const tailStr = readSlice(fd, tailStart, size - tailStart);
      for (const line of tailStr.split(/\r?\n/)) {
        if (!line || line[0] !== "{") continue;
        try {
          const obj = JSON.parse(line);
          if (obj.type === "title" && obj.title) title = String(obj.title).trim();
          else if (obj.type === "session_info" && obj.name) title = String(obj.name).trim();
        } catch {}
      }
    }

    if (!cwd) return null;
    if (!id) id = path.basename(filePath, ".jsonl").split("_").pop() || path.basename(filePath, ".jsonl");
    if (!title) title = id.slice(0, 8);
    if (title.length > 72) title = title.slice(0, 71) + "…";

    return { id, file: filePath.replace(/\\/g, "/"), cwd, title, updatedAt: stat.mtimeMs || timestamp };
  } catch {
    return null;
  } finally {
    if (fd !== undefined) {
      try { fs.closeSync(fd); } catch {}
    }
  }
}

function scan() {
  const rootDir = path.join(HOME, ".omp", "agent", "sessions");
  const byCwd = Object.create(null);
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
      continue;
    }

    const files = [];
    for (const ent of entries) {
      if (!ent.isFile() || !ent.name.endsWith(".jsonl")) continue;
      const fp = path.join(subDir, ent.name);
      try {
        const st = fs.statSync(fp);
        if (st.size > 0) files.push({ fp, st });
      } catch {}
    }
    files.sort((a, b) => b.st.mtimeMs - a.st.mtimeMs);
    for (const [index, { fp, st }] of files.entries()) {
      if (index >= MAX_FILES_PER_DIR && pinned.size === 0) break;
      const parsed = parseJsonlSession(fp, st);
      if (!parsed) continue;
      if (index >= MAX_FILES_PER_DIR && !pinned.has(parsed.id)) continue;
      const key = normPath(parsed.cwd);
      if (!key) continue;
      if (!byCwd[key]) byCwd[key] = [];
      byCwd[key].push(parsed);
    }
  }

  for (const key of Object.keys(byCwd)) {
    byCwd[key].sort((a, b) => b.updatedAt - a.updatedAt);
  }
  return byCwd;
}

process.stdout.write(JSON.stringify({ nowMs: Date.now(), byCwd: scan() }));
