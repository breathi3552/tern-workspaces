import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync, appendFileSync, rmSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), 'tern-project-space-'));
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
  return { add, run, home };
}

test('older pinned OMP conversations survive the recent window', t => {
  const { add, run } = fixture(t);
  const old = add('renamed-export');
  writeFileSync(old, JSON.stringify({ type: 'session', id: 'pinned', cwd: '/app' }) + '\n');
  utimesSync(old, 1, 1);
  for (let i = 0; i < 120; i++) add(`recent-${i}`);
  assert.ok(run('scan-omp.mjs', 'pinned').byCwd['/app'].some(s => s.id === 'pinned'));
});

test('rename survives subsequent long messages', t => {
  const { add, run, home } = fixture(t);
  const scan = () => run('scan-omp.mjs', `--cache-dir=${join(home, 'cache')}`).byCwd['/app'][0];
  const file = add('long');
  const message = JSON.stringify({ type: 'message', text: 'x'.repeat(60000) }) + '\n';
  appendFileSync(file, message);
  const before = scan();
  assert.equal(before.title, 'old');
  run('manage-omp.mjs', 'rename', file, before.revision, 'new');
  appendFileSync(file, message);
  assert.equal(scan().title, 'new');
  assert.equal(scan().title, 'new');
});

test('partial scan reports unreadable metadata without dropping valid OMP conversations', t => {
  const { add, run } = fixture(t);
  add('ok');
  writeFileSync(add('broken'), '{invalid');
  writeFileSync(add('borrowed-id'), JSON.stringify({ type: 'session', cwd: '/app' }) + '\n');
  const result = run('scan-omp.mjs');
  assert.equal(result.skipped, 2);
  assert.deepEqual(result.byCwd['/app'].map(record => record.id), ['ok']);
});
