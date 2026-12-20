import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { appendFileSync, chmodSync, existsSync, readFileSync, renameSync, utimesSync, writeFileSync } from 'node:fs';
import { desktop } from './desktop.mjs';
import { isolateOmp, transcript } from './omp.mjs';

async function register(lab, cwd) {
  const w = await lab.open({ cwd });
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('OMP history');
  return w;
}

async function menu(w, row, item) {
  await w.click(row, 'Button', 'right');
  await w.click(item, 'MenuItem');
}

async function firstInPicker(w, id) {
  await w.command('Open OMP History');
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
  await reopened.command('Open OMP History');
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
  await menu(w, row, 'Delete conversation…');
  await w.visible(confirm, 'ListBoxOption');
  await w.click('Cancel', 'ListBoxOption');
  await firstInPicker(w, first.id);
  assert.equal(readFileSync(first.path, 'utf8'), original);
  await menu(w, row, 'Delete conversation…');
  await w.click(confirm, 'ListBoxOption');
  await w.click('Refresh projects', 'Button');
  await w.visible('Same topic', 'Button');
  assert.ok(!existsSync(first.path));
  assert.equal(readFileSync(second.path, 'utf8'), other);
  await w.command('Open OMP History');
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
  await menu(w, 'Before', 'Delete conversation…');
  await w.visible(confirm, 'ListBoxOption');
  writeFileSync(target.path, replacement);
  utimesSync(target.path, 1, 1);
  await w.click(confirm, 'ListBoxOption');
  await w.visible('Delete failed');
  await w.visible(/Conversation changed/);
  assert.equal(readFileSync(target.path, 'utf8'), replacement);

  await menu(w, 'Edited', 'Delete conversation…');
  await w.visible(confirm, 'ListBoxOption');
  renameSync(target.path, target.path + '.offline');
  await w.click(confirm, 'ListBoxOption');
  await w.visible(/no longer available/);
  await w.wait('only the unrelated conversation', async () => !(await w.nodes()).some(n => n.name === 'Edited'));
  renameSync(target.path + '.offline', target.path);
  chmodSync(target.path, 0o444);
  try {
    await w.click('Refresh projects', 'Button');
    await menu(w, 'Edited', 'Delete conversation…');
    await w.click(confirm, 'ListBoxOption');
    await w.visible(/Access denied/);
    assert.equal(readFileSync(target.path, 'utf8'), replacement);
  } finally {
    if (existsSync(target.path)) chmodSync(target.path, 0o600);
  }
  transcript(lab, cwd, 'Recovered', 'New transcript');
  await w.click('Refresh projects', 'Button');
  await w.visible('Recovered', 'Button');
  await menu(w, 'Edited', 'Delete conversation…');
  await w.click(confirm, 'ListBoxOption');
  await w.wait('the selected conversation removed', async () =>
    !(await w.nodes()).some(n => n.name === 'Edited') && !existsSync(target.path));
  assert.equal(readFileSync(second.path, 'utf8'), untouched);
});

desktop('a live OMP switch invalidates pending history edits and resume', async lab => {
  const ready = isolateOmp(lab);
  const cwd = lab.project('Atlas');
  const first = transcript(lab, cwd, 'Starting topic', 'Initial marker');
  const next = transcript(lab, cwd, 'Next topic', 'Current marker');
  const w = await register(lab, cwd);
  await w.wait('isolated OMP', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.click('Starting topic', 'Button');
  await w.wait('the first conversation', async () =>
    (await w.nodes()).some(n => n.name === 'Initial marker'), 12000);
  const pane = String((await w.state()).focused.id);
  await menu(w, 'Next topic', 'Delete conversation…');
  const confirm = new RegExp(`Delete permanently.*${next.id}`);
  await w.visible(confirm, 'ListBoxOption');
  // Another Tern client changes the real Agent while the window shows a modal.
  const tern = (...args) => execFileSync('tern', args, {
    cwd: lab.root, env: lab.env, encoding: 'utf8', windowsHide: true, timeout: 5000,
  });
  async function switchTo(item) {
    tern('send', pane, 'text', `/resume ${item.id}`);
    tern('send', pane, 'keys', 'Enter');
    await w.wait('the live OMP file to change', () =>
      JSON.parse(tern('inspect', '--json')).panes.some(p => String(p.pane) === pane && p.omp_session_file === item.path));
  }
  await switchTo(next);
  const before = readFileSync(next.path, 'utf8');
  await w.click(confirm, 'ListBoxOption');
  await w.visible('Delete failed');
  await w.visible(/already open/);
  assert.equal(readFileSync(next.path, 'utf8'), before);
  await menu(w, 'Starting topic', 'Rename');
  await w.visible(/./, 'TextInput');
  await switchTo(first);
  const opened = readFileSync(first.path, 'utf8');
  await submit(w, 'Stale edit');
  await w.visible('Rename failed');
  assert.equal(readFileSync(first.path, 'utf8'), opened);
  await w.click('Next topic', 'Button', 'right');
  await switchTo(next);
  await w.click('Pin', 'MenuItem');
  await w.visible('Pin failed');
  assert.ok(!JSON.parse(readFileSync(lab.storage, 'utf8'))['project-registry'].pinned_conversation_ids?.includes(next.id));
  await w.click('Starting topic', 'Button', 'right');
  await switchTo(first);
  await w.click('Resume', 'MenuItem');
  await w.visible('Cannot resume OMP conversation');
  assert.equal(String((await w.state()).focused.id), pane);
  await w.visible('Next topic', 'Button');
});

desktop('a project on another host cannot expose or act on local OMP history at the same path', async lab => {
  const ready = isolateOmp(lab);
  const cwd = lab.project('Atlas');
  const item = transcript(lab, cwd, 'Local only', 'Private transcript');
  const original = readFileSync(item.path, 'utf8');
  const project = { id: 'atlas', name: 'Client', cwd, key: cwd.replaceAll('\\', '/').toLowerCase(), session_name: '' };
  function host(id) {
    lab.seedProjects([{ ...project, host: id }]);
  }
  host(999);
  const w = await lab.open({ cwd: lab.project('Other') });
  await w.wait('isolated OMP', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  const shell = (await w.state()).focused;
  await w.visible('Client', 'Button');
  await w.ctl('files', 'show');
  await w.ctl('files', 'root', JSON.stringify(cwd));
  await w.ctl('files', 'wait');
  const header = await w.visible('Atlas', 'Button');
  await w.ctl('move', header.x, header.y);
  await w.click('Open OMP history', 'Button');
  await w.visible('Add this folder as a project first');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Local only'));
  const local = async () => {
    host(0);
    await w.click('Refresh projects', 'Button');
    await w.visible('Local only', 'Button');
  };

  // The project can change hosts while a native menu, prompt or picker is open.
  await local();
  await menu(w, 'Local only', 'Delete conversation…');
  await w.visible(/Delete permanently/, 'ListBoxOption');
  host(999);
  await w.click(/Delete permanently/, 'ListBoxOption');
  await w.visible('Delete failed');
  assert.equal(readFileSync(item.path, 'utf8'), original);
  await local();
  await menu(w, 'Local only', 'Rename');
  await w.visible(/./, 'TextInput');
  host(999);
  await submit(w, 'Wrong host');
  await w.visible('Rename failed');
  assert.equal(readFileSync(item.path, 'utf8'), original);
  await local();
  await w.click('Local only', 'Button', 'right');
  host(999);
  await w.click('Pin', 'MenuItem');
  await w.visible('Pin failed');
  assert.ok(!JSON.parse(readFileSync(lab.storage, 'utf8'))['project-registry'].pinned_conversation_ids?.includes(item.id));
  await local();
  await w.click('Local only', 'Button', 'right');
  host(999);
  await w.click('Resume', 'MenuItem');
  await w.visible('Cannot resume OMP conversation');
  await w.click('Refresh projects', 'Button');
  await w.wait('a project without local history', async () =>
    !(await w.nodes()).some(n => n.name === 'Local only'));
  await w.visible('Client', 'Button');
  assert.equal((await w.state()).focused.id, shell.id);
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
  const registry = lab.storage;
  chmodSync(registry, 0o444);
  try {
    await menu(w, 'Pinned topic', 'Delete conversation…');
    await w.click(/Delete permanently/, 'ListBoxOption');
    await w.visible('Could not save projects');
    assert.ok(existsSync(item.path));
    await firstInPicker(w, item.id);
  } finally {
    chmodSync(registry, 0o600);
  }
  await menu(w, 'Pinned topic', 'Delete conversation…');
  await w.click(/Delete permanently/, 'ListBoxOption');
  await w.wait('deletion after restoring permissions', async () =>
    !existsSync(item.path) && !(await w.nodes()).some(n => n.name === 'Pinned topic'));
});

desktop('a failed transcript deletion keeps the pin across restart and allows a fresh deletion', async lab => {
  const cwd = lab.project('Atlas');
  const item = transcript(lab, cwd, 'Pinned topic', 'Pinned transcript');
  utimesSync(item.path, 1, 1);
  const newer = transcript(lab, cwd, 'Newer topic', 'Other transcript');
  const original = readFileSync(item.path, 'utf8');
  const w = await register(lab, cwd);
  await menu(w, 'Pinned topic', 'Pin');
  await firstInPicker(w, item.id);
  chmodSync(item.path, 0o444);
  try {
    await menu(w, 'Pinned topic', 'Delete conversation…');
    await w.click(/Delete permanently/, 'ListBoxOption');
    await w.visible(/Access denied/);
    assert.equal(readFileSync(item.path, 'utf8'), original);
  } finally {
    chmodSync(item.path, 0o600);
  }
  await w.close();
  const reopened = await lab.open({ cwd });
  await reopened.visible('Pinned topic', 'Button');
  await firstInPicker(reopened, item.id);
  await menu(reopened, 'Pinned topic', 'Delete conversation…');
  await reopened.click(/Delete permanently/, 'ListBoxOption');
  await reopened.wait('the selected transcript removed', async () => !existsSync(item.path));
  await firstInPicker(reopened, newer.id);
});
