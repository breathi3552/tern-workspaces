import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, existsSync, readFileSync, utimesSync, writeFileSync } from 'node:fs';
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
  const choice = new RegExp(id);
  await w.visible(choice, 'ListBoxOption');
  const { picker } = await w.state();
  assert.match(picker.selected, choice);
  await w.ctl('key', 'Escape');
  return picker.rows;
}

async function submit(w, title) {
  await w.visible(/./, 'TextInput');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(title));
  await w.ctl('key', 'Enter');
}

desktop('a stale, cancelled, or failed deletion preserves history until a fresh confirmation removes only the selected namesake', async lab => {
  const cwd = lab.project('Atlas');
  const first = transcript(lab, cwd, 'Prev topic', 'First transcript');
  const second = transcript(lab, cwd, 'Same topic', 'Second transcript');
  utimesSync(first.path, 1, 1);
  const edited = readFileSync(first.path, 'utf8').replace('Prev topic', 'Same topic');
  const untouched = readFileSync(second.path, 'utf8');
  let w = await register(lab, cwd);
  const stale = new RegExp(`Delete permanently.*${first.id}.*Prev topic`);
  await menu(w, 'Prev topic', 'Delete conversation…');
  await w.visible(stale, 'ListBoxOption');
  writeFileSync(first.path, edited);
  utimesSync(first.path, 1, 1);
  await w.click(stale, 'ListBoxOption');
  await w.visible('Delete failed');
  await w.visible(/Conversation changed/);
  assert.equal(readFileSync(first.path, 'utf8'), edited);

  const row = new RegExp(`Same topic.*${first.id}`);
  const confirm = new RegExp(`Delete permanently.*${first.id}.*Same topic`);
  await menu(w, row, 'Pin');
  await w.wait('the pinned namesake first', async () =>
    (await w.nodes()).find(n => n.role === 'Button' && n.name.startsWith('Same topic'))?.name.includes(first.id));
  await menu(w, row, 'Delete conversation…');
  await w.visible(confirm, 'ListBoxOption');
  await w.click('Cancel', 'ListBoxOption');
  await firstInPicker(w, first.id);
  assert.equal(readFileSync(first.path, 'utf8'), edited);

  for (const [file, error] of [[lab.storage, 'Could not save projects'], [first.path, /Access denied/]]) {
    chmodSync(file, 0o444);
    try {
      await menu(w, row, 'Delete conversation…');
      await w.click(confirm, 'ListBoxOption');
      await w.visible(error);
      assert.equal(readFileSync(first.path, 'utf8'), edited);
      await firstInPicker(w, first.id);
    } finally {
      if (existsSync(file)) chmodSync(file, 0o600);
    }
  }
  await w.close();
  w = await lab.open({ cwd });
  await firstInPicker(w, first.id);
  await menu(w, row, 'Delete conversation…');
  await w.click(confirm, 'ListBoxOption');
  await w.wait('the selected transcript and its row removed', async () =>
    !existsSync(first.path) && !(await w.nodes()).some(n => n.role === 'Button' && row.test(n.name)));
  assert.equal(readFileSync(second.path, 'utf8'), untouched);
  assert.equal(await firstInPicker(w, second.id), 1);

  // Reimporting an old copy must not resurrect a pin left behind on deletion.
  writeFileSync(first.path, edited);
  utimesSync(first.path, 1, 1);
  await w.click('Refresh projects', 'Button');
  await w.visible(row, 'Button');
  await firstInPicker(w, second.id);
});

const pendingActions = [
  {
    action: 'Delete conversation…', failure: 'Delete failed',
    ready: (w, id) => w.visible(new RegExp(`Delete permanently.*${id}`), 'ListBoxOption'),
    finish: (w, id) => w.click(new RegExp(`Delete permanently.*${id}`), 'ListBoxOption'),
  },
  {
    action: 'Rename', failure: 'Rename failed',
    ready: w => w.visible(/./, 'TextInput'),
    finish: w => submit(w, 'Stale edit'),
  },
  { finishMenu: 'Pin', failure: 'Pin failed' },
  { finishMenu: 'Resume', failure: 'Cannot resume OMP conversation' },
];

async function rejectPending(w, row, item, scenario, invalidate, reason) {
  await w.click(row, 'Button', 'right');
  if (scenario.action) {
    await w.click(scenario.action, 'MenuItem');
    await scenario.ready(w, item.id);
  }
  await invalidate();
  const before = readFileSync(item.path);
  if (scenario.finishMenu) await w.click(scenario.finishMenu, 'MenuItem');
  else await scenario.finish(w, item.id);
  await w.visible(scenario.failure);
  await w.visible(reason);
  assert.deepEqual(readFileSync(item.path), before, `${scenario.failure} must preserve the transcript`);
}

async function expectUnpinned(w, row) {
  await w.click(row, 'Button', 'right');
  await w.visible('Pin', 'MenuItem');
  await w.ctl('key', 'Escape');
}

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
  const paneIds = (await w.state()).panes.map(p => String(p.id)).sort();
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
  const targets = [[next, 'Next topic'], [first, 'Starting topic']];
  for (const [index, scenario] of pendingActions.entries()) {
    const [item, title] = targets[index % targets.length];
    await w.visible(title, 'Button');
    await rejectPending(w, title, item, scenario, () => switchTo(item), /already open/);
    const state = await w.state();
    assert.equal(String(state.focused.id), pane, scenario.failure);
    assert.deepEqual(state.panes.map(p => String(p.id)).sort(), paneIds, scenario.failure);
  }
  await expectUnpinned(w, 'Next topic');
});
