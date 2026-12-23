import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempDisposableSync, writeFileSync, appendFileSync, readFileSync, renameSync, existsSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function fixture(home) {
  const dir = join(home, '.omp', 'agent', 'sessions', 'app');
  mkdirSync(dir, { recursive: true });
  const env = { ...process.env, HOME: home, USERPROFILE: home, TERN_PLUGIN_DATA: home };
  const invoke = (...args) => {
    const result = spawnSync(process.execPath, args, { env, encoding: 'utf8' });
    assert.ifError(result.error);
    return result;
  };
  const run = (...args) => {
    const { status, stdout, stderr } = invoke(...args);
    assert.equal(status, 0, stderr);
    return JSON.parse(stdout);
  };
  function add(id) {
    const file = join(dir, `${id}.jsonl`);
    writeFileSync(file, JSON.stringify({ type: 'session', id, cwd: '/app', title: 'old' }) + '\n');
    return file;
  }
  return { add, invoke, run };
}

// An old pin outside the recent window is found by header, not filename.
{
  using dir = mkdtempDisposableSync(join(tmpdir(), 'tern-pins-'));
  const { add, run } = fixture(dir.path);
  const old = add('renamed-export');
  writeFileSync(old, JSON.stringify({ type: 'session', id: 'pinned', cwd: '/app' }) + '\n');
  utimesSync(old, 1, 1);
  for (let i = 0; i < 120; i++) add(`recent-${i}`);
  assert.ok(run('scan-omp.mjs', 'pinned').byCwd['/app'].some(s => s.id === 'pinned'));
}

// A stale rename cannot overwrite an edit or damage the namesake.
{
  using dir = mkdtempDisposableSync(join(tmpdir(), 'tern-rename-'));
  const home = dir.path;
  const { add, invoke, run } = fixture(home);
  const scan = () => run('scan-omp.mjs', `--cache-dir=${join(home, 'cache')}`).byCwd['/app'];
  const file = add('long');
  const other = add('namesake');
  const untouched = readFileSync(other, 'utf8');
  const message = JSON.stringify({ type: 'message', text: 'x'.repeat(150000) }) + '\n';
  appendFileSync(file, message);
  const before = scan().find(record => record.id === 'long');
  appendFileSync(file, JSON.stringify({ type: 'title', title: 'External edit' }) + '\n');
  const changed = readFileSync(file, 'utf8');
  const stale = invoke('manage-omp.mjs', 'rename', file, before.revision, 'stale');
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /Conversation changed/);
  assert.equal(readFileSync(file, 'utf8'), changed);
  const current = scan().find(record => record.id === 'long');
  run('manage-omp.mjs', 'rename', file, current.revision, 'new');
  assert.ok(readFileSync(file, 'utf8').startsWith(changed), 'renaming must preserve the existing transcript');
  appendFileSync(file, message);
  assert.equal(scan().find(record => record.id === 'long').title, 'new');
  assert.equal(readFileSync(other, 'utf8'), untouched);
}

// Bad metadata must not hide a valid conversation.
{
  using dir = mkdtempDisposableSync(join(tmpdir(), 'tern-scan-'));
  const { add, run } = fixture(dir.path);
  add('ok');
  writeFileSync(add('broken'), '{invalid');
  writeFileSync(add('borrowed-id'), JSON.stringify({ type: 'session', cwd: '/app' }) + '\n');
  writeFileSync(add('invalid-id'), JSON.stringify({ type: 'session', id: 'not a valid ID', cwd: '/app' }) + '\n');
  const result = run('scan-omp.mjs');
  assert.equal(result.skipped, 3);
  assert.deepEqual(result.byCwd['/app'].map(record => record.id), ['ok']);
}

// Only a fresh selection can delete a transcript.
{
  using dir = mkdtempDisposableSync(join(tmpdir(), 'tern-delete-'));
  const home = dir.path;
  const { add, invoke, run } = fixture(home);
  const file = add('selected');
  const namesake = add('namesake');
  const untouched = readFileSync(namesake, 'utf8');
  const offline = file + '.offline';
  writeFileSync(join(home, 'kv.json'), JSON.stringify({ 'project-registry': { write_id: 'current' } }));
  const revision = () => run('scan-omp.mjs').byCwd['/app'].find(s => s.id === 'selected').revision;
  const remove = rev => invoke('manage-omp.mjs', 'delete', file, rev, 'selected', 'current');

  appendFileSync(file, JSON.stringify({ type: 'message', text: 'old message' }) + '\n');
  utimesSync(file, 1, 1);
  const before = revision();
  const edited = readFileSync(file, 'utf8').replace('old message', 'new message');
  writeFileSync(file, edited);
  utimesSync(file, 1, 1);
  const stale = remove(before);
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /Conversation changed/);
  assert.equal(readFileSync(file, 'utf8'), edited);

  const current = revision();
  renameSync(file, offline);
  const missing = remove(current);
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /no longer available/);
  assert.ok(!existsSync(file));
  assert.equal(readFileSync(offline, 'utf8'), edited);

  renameSync(offline, file);
  const removed = remove(revision());
  assert.equal(removed.status, 0, removed.stderr);
  assert.ok(!existsSync(file));
  assert.equal(readFileSync(namesake, 'utf8'), untouched);
}

console.log('Transcript checks passed');
