// Safe file-level management for local omp session transcripts (~/.omp/agent/sessions/*/*.jsonl).
// Usage:
//   node manage-omp.mjs rename <filePath> <newTitle>
//   node manage-omp.mjs delete <filePath>
import fs from "node:fs";
import path from "node:path";
import os from "node:os";

const SESSIONS_ROOT = path.resolve(os.homedir(), ".omp", "agent", "sessions");

function assertSafeSessionFile(rawPath) {
  if (!rawPath || typeof rawPath !== "string") {
    throw new Error("missing file path");
  }
  const resolved = path.resolve(rawPath);
  const rel = path.relative(SESSIONS_ROOT, resolved);
  if (!rel || rel.startsWith("..") || path.isAbsolute(rel)) {
    throw new Error("path outside omp sessions directory");
  }
  if (!resolved.toLowerCase().endsWith(".jsonl")) {
    throw new Error("not a .jsonl session file");
  }
  if (!fs.existsSync(resolved)) {
    throw new Error("session file does not exist");
  }
  return resolved;
}

const [, , op, rawFile, ...rest] = process.argv;

try {
  const filePath = assertSafeSessionFile(rawFile);
  if (op === "rename") {
    const title = rest.join(" ").replace(/\s+/g, " ").trim();
    if (!title) throw new Error("empty title");
    const st = fs.statSync(filePath);
    let prefix = "";
    if (st.size > 0) {
      const fd = fs.openSync(filePath, "r");
      try {
        const buf = Buffer.allocUnsafe(1);
        fs.readSync(fd, buf, 0, 1, st.size - 1);
        if (buf[0] !== 0x0a) prefix = "\n";
      } finally {
        fs.closeSync(fd);
      }
    }
    const line = JSON.stringify({
      type: "title",
      v: 1,
      title,
      source: "user",
      updatedAt: new Date().toISOString(),
    });
    fs.appendFileSync(filePath, `${prefix}${line}\n`, "utf8");
    process.stdout.write(JSON.stringify({ ok: true, op, title }));
  } else if (op === "delete") {
    fs.unlinkSync(filePath);
    process.stdout.write(JSON.stringify({ ok: true, op }));
  } else {
    throw new Error(`unknown op: ${op}`);
  }
} catch (err) {
  process.stderr.write(String(err?.message || err));
  process.exit(1);
}
