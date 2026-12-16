import assert from 'node:assert/strict';
import { appendFileSync, chmodSync, existsSync, readFileSync, renameSync, utimesSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { desktop } from './desktop.mjs';
import { transcript } from './omp.mjs';

async function register(lab, cwd) {
  const w = await lab.open({ cwd });
  await w.click('Add project', 'Button');
  await w.click(/添加当前目录.*Atlas/);
  await w.visible('OMP history');
  return w;
}

async function menu(w, row, item) {
  await w.click(row, 'Button', 'right');
  await w.click(item, 'MenuItem');
}

async function firstInPicker(w, id) {
  await w.command('Resume OMP History');
  await w.visible(new RegExp(id), 'ListBoxOption');
  assert.match((await w.state()).picker.selected, new RegExp(id));
  await w.ctl('key', 'Escape');
}

desktop('pinning from a later page rejects a stale row and persists both choices across restarts', async lab => {
  const cwd = lab.project('Atlas');
  const old = transcript(lab, cwd, 'Old topic', 'Old transcript');
  utimesSync(old.path, 1, 1);
  let newest;
  for (let i = 1; i <= 8; i++) {
    newest = transcript(lab, cwd, `Recent ${i}`, `Message ${i}`);
    utimesSync(newest.path, i + 1, i + 1);
  }
  let w = await register(lab, cwd);
  await w.click('More (1)', 'Button');
  await w.click('Old topic', 'Button', 'right');
  appendFileSync(old.path, JSON.stringify({ type: 'title', title: 'Changed topic' }) + '\n');
  utimesSync(old.path, 1, 1);
  await w.click('Pin', 'MenuItem');
  await w.visible('Pin failed');
  await w.visible('Changed topic', 'Button');
  await firstInPicker(w, newest.id);
  await menu(w, 'Changed topic', 'Pin');
  await w.wait('the pinned conversation above newer ones', async () => {
    const rows = (await w.nodes()).filter(n => n.role === 'Button');
    return rows.find(n => n.name === 'Changed topic')?.y < rows.find(n => n.name === 'Recent 8')?.y;
  });
  await firstInPicker(w, old.id);
  await w.close();

  w = await lab.open({ cwd });
  assert.ok((await w.visible('Changed topic', 'Button')).y < (await w.visible('Recent 8', 'Button')).y);
  await firstInPicker(w, old.id);
  await menu(w, 'Changed topic', 'Unpin');
  await w.visible('Recent 1', 'Button');
  await firstInPicker(w, newest.id);
  await w.close();

  w = await lab.open({ cwd });
  await w.visible('Recent 1', 'Button');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Changed topic'));
  await firstInPicker(w, newest.id);
});

async function submit(w, title) {
  await w.visible(/./, 'TextInput');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(title));
  await w.ctl('key', 'Enter');
}

desktop('renaming detects a changed conversation and preserves its namesake and later messages', async lab => {
  const cwd = lab.project('Atlas');
  const first = transcript(lab, cwd, 'Same topic', 'First transcript');
  const second = transcript(lab, cwd, 'Same topic', 'Second transcript');
  const untouched = readFileSync(second.path, 'utf8');
  const w = await register(lab, cwd);
  await menu(w, new RegExp('Same topic.*' + first.id), 'Rename');
  await w.visible(/./, 'TextInput');
  appendFileSync(first.path, JSON.stringify({ type: 'title', title: 'External edit' }) + '\n');
  const changed = readFileSync(first.path, 'utf8');
  await submit(w, 'Stale edit');
  await w.visible('Rename failed');
  assert.equal(readFileSync(first.path, 'utf8'), changed);
  await menu(w, 'External edit', 'Rename');
  await submit(w, 'Revised title');
  await w.visible('Revised title', 'Button');
  assert.equal(JSON.parse(readFileSync(first.path, 'utf8').trim().split('\n').at(-1)).title, 'Revised title');
  assert.equal(readFileSync(second.path, 'utf8'), untouched);
  appendFileSync(first.path, JSON.stringify({ type: 'message', text: 'x'.repeat(150000) }) + '\n');
  transcript(lab, cwd, 'New arrival', 'Another transcript');
  await w.click('Refresh projects', 'Button');
  await w.visible('New arrival', 'Button');
  await w.visible('Revised title', 'Button');
  await w.close();

  const reopened = await lab.open({ cwd });
  await reopened.visible('Revised title', 'Button');
  await reopened.visible('Same topic', 'Button');
  await reopened.command('Resume OMP History');
  await reopened.visible(new RegExp('Revised title.*' + first.id), 'ListBoxOption');
  await reopened.visible(new RegExp('Same topic.*' + second.id), 'ListBoxOption');
});

desktop('cancel preserves the selected OMP transcript and pin; confirm removes only that namesake', async lab => {
  const cwd = lab.project('Atlas');
  const first = transcript(lab, cwd, 'Same topic', 'First transcript');
  const second = transcript(lab, cwd, 'Same topic', 'Second transcript');
  utimesSync(first.path, 1, 1);
  const original = readFileSync(first.path, 'utf8');
  const other = readFileSync(second.path, 'utf8');
  const w = await register(lab, cwd);
  const row = new RegExp('Same topic.*' + first.id);
  const confirm = new RegExp('Delete permanently.*' + first.id + '.*Same topic');
  await menu(w, row, 'Pin');
  await w.wait('the pinned namesake first', async () =>
    (await w.nodes()).find(n => n.role === 'Button' && n.name.startsWith('Same topic'))?.name.includes(first.id));
  await menu(w, row, 'Delete');
  await w.visible(confirm, 'ListBoxOption');
  await w.click('Cancel', 'ListBoxOption');
  await firstInPicker(w, first.id);
  assert.equal(readFileSync(first.path, 'utf8'), original);
  await menu(w, row, 'Delete');
  await w.click(confirm, 'ListBoxOption');
  await w.click('Refresh projects', 'Button');
  await w.visible('Same topic', 'Button');
  assert.ok(!existsSync(first.path));
  assert.equal(readFileSync(second.path, 'utf8'), other);
  await w.command('Resume OMP History');
  await w.visible(new RegExp(second.id), 'ListBoxOption');
  assert.equal((await w.state()).picker.rows, 1);
  await w.ctl('key', 'Escape');

  // Reimporting an old copy must not resurrect a pin left behind on deletion.
  writeFileSync(first.path, original);
  utimesSync(first.path, 1, 1);
  await w.click('Refresh projects', 'Button');
  await w.visible(row, 'Button');
  await firstInPicker(w, second.id);
});

desktop('delete refuses changed, missing and unwritable targets and permits a fresh choice', async lab => {
  const cwd = lab.project('Atlas');
  const target = transcript(lab, cwd, 'Before', 'First transcript');
  const second = transcript(lab, cwd, 'Unrelated', 'Second transcript');
  const untouched = readFileSync(second.path, 'utf8');
  const replacement = readFileSync(target.path, 'utf8').replace('Before', 'Edited');
  utimesSync(target.path, 1, 1);
  const w = await register(lab, cwd);
  const confirm = new RegExp('Delete permanently.*' + target.id);
  await menu(w, 'Before', 'Delete');
  await w.visible(confirm, 'ListBoxOption');
  writeFileSync(target.path, replacement);
  utimesSync(target.path, 1, 1);
  await w.click(confirm, 'ListBoxOption');
  await w.visible('Delete failed');
  await w.visible(/Conversation changed/);
  assert.equal(readFileSync(target.path, 'utf8'), replacement);

  await menu(w, 'Edited', 'Delete');
  await w.visible(confirm, 'ListBoxOption');
  renameSync(target.path, target.path + '.offline');
  await w.click(confirm, 'ListBoxOption');
  await w.visible(/no longer available/);
  await w.wait('only the unrelated conversation', async () => !(await w.nodes()).some(n => n.name === 'Edited'));
  renameSync(target.path + '.offline', target.path);
  chmodSync(target.path, 0o444);
  try {
    await w.click('Refresh projects', 'Button');
    await menu(w, 'Edited', 'Delete');
    await w.click(confirm, 'ListBoxOption');
    await w.visible(/Access denied/);
    assert.equal(readFileSync(target.path, 'utf8'), replacement);
  } finally {
    if (existsSync(target.path)) chmodSync(target.path, 0o600);
  }
  transcript(lab, cwd, 'Recovered', 'New transcript');
  await w.click('Refresh projects', 'Button');
  await w.visible('Recovered', 'Button');
  await menu(w, 'Edited', 'Delete');
  await w.click(confirm, 'ListBoxOption');
  await w.wait('the selected conversation removed', async () =>
    !(await w.nodes()).some(n => n.name === 'Edited') && !existsSync(target.path));
  assert.equal(readFileSync(second.path, 'utf8'), untouched);
});

desktop('a pinned conversation stays retryable when its pin cannot be saved', async lab => {
  const cwd = lab.project('Atlas');
  const item = transcript(lab, cwd, 'Pinned topic', 'Pinned transcript');
  utimesSync(item.path, 1, 1);
  transcript(lab, cwd, 'Newer topic', 'Other transcript');
  const w = await register(lab, cwd);
  await menu(w, 'Pinned topic', 'Pin');
  await w.wait('the pinned topic first', async () =>
    (await w.nodes()).find(n => n.role === 'Button' && n.name.endsWith('topic'))?.name === 'Pinned topic');
  const registry = join(lab.config, 'plugin-data', 'tern-workspaces', 'kv.json');
  chmodSync(registry, 0o444);
  try {
    await menu(w, 'Pinned topic', 'Delete');
    await w.click(/Delete permanently/, 'ListBoxOption');
    await w.visible('Could not save projects');
    assert.ok(existsSync(item.path));
    await firstInPicker(w, item.id);
  } finally {
    chmodSync(registry, 0o600);
  }
  await menu(w, 'Pinned topic', 'Delete');
  await w.click(/Delete permanently/, 'ListBoxOption');
  await w.wait('deletion after restoring permissions', async () =>
    !existsSync(item.path) && !(await w.nodes()).some(n => n.name === 'Pinned topic'));
});
