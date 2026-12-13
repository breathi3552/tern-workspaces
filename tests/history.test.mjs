import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync, appendFileSync, rmSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), 'workspace-'));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const dir = join(home, '.omp', 'agent', 'sessions', 'app');
  mkdirSync(dir, { recursive: true });
  const run = (...args) => JSON.parse(execFileSync(process.execPath, args, {
    env: { ...process.env, HOME: home, USERPROFILE: home }, encoding: 'utf8',
  }));
  function add(id) {
    const file = join(dir, `${id}.jsonl`);
    writeFileSync(file, JSON.stringify({ type: 'session', id, cwd: '/app', title: 'old' }) + '\n');
    return file;
  }
  return { add, run };
}

test('older pinned sessions survive the recent window', t => {
  const { add, run } = fixture(t);
  utimesSync(add('pinned'), 1, 1);
  for (let i = 0; i < 120; i++) add(`recent-${i}`);
  assert.ok(run('scan-omp.mjs', 'pinned').byCwd['/app'].some(s => s.id === 'pinned'));
});
