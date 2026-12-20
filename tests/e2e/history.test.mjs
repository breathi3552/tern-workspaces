import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, renameSync, unlinkSync, utimesSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { desktop } from './desktop.mjs';
import { isolateOmp, transcript } from './omp.mjs';

// Imported OMP conversations may live outside OMP's default folder for this project.
function imported(lab, cwd, title, marker) {
  const item = transcript(lab, cwd, title, marker);
  const dir = join(lab.home, '.omp', 'agent', 'sessions', "O'Brien & $draft");
  mkdirSync(dir, { recursive: true });
  const path = join(dir, `${marker}.jsonl`);
  renameSync(item.path, path);
  return { path, id: item.id };
}

desktop('resuming one OMP conversation leaves its namesake available and preserves the shell', async lab => {
  const ready = isolateOmp(lab, { separateIndex: true });
  const cwd = lab.project('Atlas');
  const first = imported(lab, cwd, 'Same topic', 'First transcript');
  const second = imported(lab, cwd, 'Same topic', 'Second transcript');
  const w = await lab.open({ cwd });
  await w.wait('the OMP sandbox', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.command('Open OMP History');
  await w.click(/Add current folder.*Atlas/);
  const shell = (await w.state()).focused;
  await w.visible('OMP history');
  const rows = async () => (await w.nodes()).filter(n =>
    n.role === 'Button' && (n.name.includes(first.id) || n.name.includes(second.id)));
  assert.equal((await rows()).length, 2);
  // A vanished file must not count as opened, or stop a later retry.
  renameSync(first.path, first.path + '.offline');
  await w.click(new RegExp('Same topic.*' + first.id), 'Button');
  await w.visible(/no longer available/);
  assert.equal((await w.state()).focused.id, shell.id);
  await w.visible('Same topic', 'Button');
  renameSync(first.path + '.offline', first.path);
  await w.click('Refresh projects');
  await w.click(new RegExp('Same topic.*' + first.id), 'Button');
  await w.wait('the first OMP transcript', async () => (await w.nodes()).some(n => n.name === 'First transcript'), 12000);
  const state = await w.state();
  assert.equal(state.focused.cwd, cwd);
  assert.ok(state.panes.some(p => p.id === shell.id));
  await w.visible(new RegExp('Same topic.*' + second.id), 'Button');
  assert.equal((await rows()).length, 1);
  await w.command('Open OMP History');
  await w.visible(new RegExp(second.id), 'ListBoxOption');
  assert.equal((await w.state()).picker.rows, 1);
  await w.ctl('key', 'Escape');
  await w.command('Close block');
  await w.visible(new RegExp('Same topic.*' + first.id), 'Button');
  assert.equal((await w.state()).focused.id, shell.id);
  await w.command('Open OMP History');
  await w.click(new RegExp(second.id), 'ListBoxOption');
  await w.wait('the second OMP transcript', async () => (await w.nodes()).some(n => n.name === 'Second transcript'), 12000);
  const resumed = await w.state();
  assert.equal(resumed.focused.cwd, cwd);
  assert.ok(resumed.panes.some(p => p.id === shell.id));
  await w.command('Close block');
  await w.visible(new RegExp('Same topic.*' + second.id), 'Button');
});

desktop('an in-place OMP switch releases only the previous conversation for resume', async lab => {
  const ready = isolateOmp(lab);
  const cwd = lab.project('Atlas');
  const a = transcript(lab, cwd, 'Same topic', 'Before the switch');
  const b = transcript(lab, cwd, 'Same topic', 'After the switch');
  const c = transcript(lab, cwd, 'Same topic', 'Third conversation');
  // Imported filenames are not authoritative: this file names the *other* UUID.
  renameSync(b.path, join(b.path, '..', `imported_${a.id}.jsonl`));
  const w = await lab.open({ cwd });
  await w.wait('the OMP sandbox', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  const shell = (await w.state()).focused.id;
  const row = item => new RegExp(`Same topic.*${item.id}`);
  await w.click(row(a), 'Button');
  await w.wait('the first conversation', async () =>
    (await w.nodes()).some(n => n.name === 'Before the switch'), 12000);
  const pane = (await w.state()).focused.id;
  await w.visible(row(b), 'Button');
  await w.click('Hide Projects', 'Button');
  await w.ctl('type', JSON.stringify(`/resume ${b.id}`));
  await w.ctl('key', 'Enter');
  await w.wait('the second conversation in the same Agent', async () =>
    (await w.nodes()).some(n => n.name === 'After the switch'), 12000);
  const switched = await w.state();
  assert.equal(switched.focused.id, pane);
  assert.equal(switched.focused.cwd, cwd);
  assert.ok(switched.panes.some(p => p.id === shell));
  await w.command('Toggle Projects View');
  await w.visible(row(a), 'Button');
  assert.ok(!(await w.nodes()).some(n => n.role === 'Button' && row(b).test(n.name)));
  await w.command('Open OMP History');
  await w.visible(row(a), 'ListBoxOption');
  await w.visible(row(c), 'ListBoxOption');
  assert.equal((await w.state()).picker.rows, 2);
  await w.ctl('key', 'Escape');
  // These two switches have identical titles, so Tern emits no title event.
  // While the tree is visible they must not require a manual refresh either.
  for (const [target, marker, released] of [
    [c, 'Third conversation', b], [b, 'After the switch', c],
  ]) {
    await w.ctl('type', JSON.stringify(`/resume ${target.id}`));
    await w.ctl('key', 'Enter');
    await w.visible(marker);
    await w.visible(row(released), 'Button');
    assert.ok(!(await w.nodes()).some(n => n.role === 'Button' && row(target).test(n.name)));
  }
  await w.click(row(a), 'Button');
  await w.wait('the previous conversation reopened beside the current one', async () => {
    const nodes = await w.nodes();
    return ['Before the switch', 'After the switch'].every(text => nodes.some(n => n.name === text));
  }, 12000);
  const reopened = await w.state();
  assert.notEqual(reopened.focused.id, pane);
  assert.equal(reopened.focused.cwd, cwd);
  assert.ok(reopened.panes.some(p => p.id === pane));
  assert.ok(reopened.panes.some(p => p.id === shell));
  await w.command('Close block');
  await w.visible(row(a), 'Button');
  await w.command('Close block');
  await w.visible(row(b), 'Button');
});

desktop('Files uses only its pinned folder, and the picker resumes an OMP conversation in its project space', async lab => {
  const ready = isolateOmp(lab, { separateIndex: true });
  const atlas = lab.project('Atlas'), other = lab.project('Other');
  transcript(lab, atlas, 'Atlas topic', 'Atlas transcript');
  const target = imported(lab, other, 'Other topic', 'Other transcript');
  const w = await lab.open({ cwd: atlas });
  await w.wait('the OMP sandbox', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  const shell = (await w.state()).focused;
  await w.ctl('files', 'show');
  await w.ctl('files', 'root', JSON.stringify(other));
  await w.ctl('files', 'wait');
  const header = await w.visible('Other', 'Button');
  async function files(button) {
    await w.ctl('move', header.x, header.y);
    await w.click(button, 'Button');
  }
  await files('Open OMP history');
  await w.visible('Add this folder as a project first');
  assert.equal((await w.state()).focused.id, shell.id);
  await files('Add current folder as project');
  await w.visible('Other topic', 'Button');
  await files('Open OMP history');
  await w.click(new RegExp(target.id), 'ListBoxOption');
  await w.wait('the Other transcript', async () => (await w.nodes()).some(n => n.name === 'Other transcript'), 12000);
  await w.visible('Current project: Other', 'Button');
  assert.equal((await w.state()).focused.cwd, other);
  await w.command('Close block');
  await w.visible('Other topic', 'Button');
  await w.click('Atlas', 'Button');
  await w.wait('the original Atlas shell', async () => (await w.state()).focused.id === shell.id);
});

desktop('bad OMP records do not hide usable conversations and scanning can be retried', async lab => {
  const cwd = lab.project('Atlas');
  const w = await lab.open({ cwd });
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  const shell = (await w.state()).focused;
  await w.command('Open OMP History');
  await w.visible('No OMP history');
  transcript(lab, cwd, 'Readable topic', 'First transcript');
  const broken = transcript(lab, cwd, 'Broken topic', 'Bad record', 'not a valid ID');
  await w.click('Refresh projects');
  await w.visible('Incomplete OMP history');
  await w.visible('Readable topic', 'Button');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Broken topic'));
  unlinkSync(broken.path);
  const dir = join(lab.home, '.omp', 'agent', 'sessions');
  renameSync(dir, dir + '.bak');
  writeFileSync(dir, 'not a directory');
  await w.click('Refresh projects');
  await w.visible('OMP history scan failed');
  await w.visible('Readable topic', 'Button');
  unlinkSync(dir);
  renameSync(dir + '.bak', dir);
  transcript(lab, cwd, 'Recovered topic', 'Another transcript');
  await w.click('Refresh projects');
  await w.visible('Recovered topic', 'Button');
  assert.equal((await w.state()).focused.id, shell.id);
});

desktop('old pins lead both the paged tree and the truncated OMP picker', async lab => {
  const cwd = lab.project('Atlas');
  const pin = transcript(lab, cwd, 'Original', 'Oldest transcript');
  utimesSync(pin.path, 1, 1);
  const w = await lab.open({ cwd });
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.click('Original', 'Button', 'right');
  await w.click('Pin');
  for (let i = 1; i <= 26; i++) {
    const item = transcript(lab, cwd, `Topic ${i}`, `Message ${i}`);
    utimesSync(item.path, i + 1, i + 1);
  }
  await w.click('Refresh projects');
  await w.visible('Topic 26', 'Button');
  const first = await w.visible('Original', 'Button');
  assert.ok(first.y < (await w.visible('Topic 26', 'Button')).y);
  await w.click(/^More \(/, 'Button');
  await w.visible('Topic 16', 'Button');
  await w.click('Collapse', 'Button');
  await w.visible(/^More \(/, 'Button');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Topic 16'));
  await w.command('Open OMP History');
  await w.visible(new RegExp(pin.id), 'ListBoxOption');
  assert.match((await w.state()).picker.selected, new RegExp(pin.id));
});

desktop('a freshly launched Agent has an identity before its first OMP transcript arrives', async lab => {
  const ready = isolateOmp(lab);
  const cwd = lab.project('Atlas');
  const w = await lab.open({ cwd });
  await w.wait('the OMP sandbox', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.click('New in Atlas', 'Button');
  await w.click('Agent');
  await w.visible('Agent block', 'Region');
  await w.wait('isolated OMP startup', async () =>
    (await w.nodes()).some(n => /Sign in to your providers|no-model/.test(n.name)), 12000);
  const state = execFileSync('tern', ['inspect', '--json'], {
    cwd: lab.root, env: lab.env, encoding: 'utf8', windowsHide: true, timeout: 5000,
  });
  const id = state.match(/omp --session-id ([a-f0-9-]{36})"/)?.[1];
  assert.ok(id, 'New OMP agents need an explicit conversation UUID');
  // Supply a first turn on disk without signing into a provider or sending a prompt.
  transcript(lab, cwd, 'Started here', 'Open transcript', id);
  transcript(lab, cwd, 'From yesterday', 'Closed transcript');
  await w.click('Refresh projects');
  await w.visible('From yesterday', 'Button');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Started here'));
  await w.command('Open OMP History');
  await w.visible(/^From yesterday/, 'ListBoxOption');
  assert.equal((await w.state()).picker.rows, 1);
  await w.ctl('key', 'Escape');
  await w.command('Close block');
  await w.visible('Started here', 'Button');
});
