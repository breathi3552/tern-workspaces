import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, utimesSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { desktop } from './desktop.mjs';
import { isolateOmp, transcript } from './omp.mjs';

function installLegacy(lab, owner = 'tern-workspaces') {
  isolateOmp(lab);
  const link = join(lab.config, 'plugins', 'tern-workspaces.path');
  const current = readFileSync(link, 'utf8');
  const legacy = join(lab.root, 'legacy');
  mkdirSync(legacy);
  for (const file of ['plugin.toml', 'window.luau', 'scan-omp.mjs', 'manage-omp.mjs']) {
    const source = execFileSync('git', ['show', `2bc44405448c40a6b19bd2c98963aee3b61e3490:${file}`], { cwd: current, encoding: 'utf8' });
    writeFileSync(join(legacy, file), source.replaceAll('tern-workspaces', owner));
  }
  writeFileSync(link, legacy);
  return () => writeFileSync(link, current);
}

// A second real plugin offers a same-title Canvas through the command palette.
function installNotes(lab) {
  const dir = join(lab.config, 'plugins', 'planning');
  mkdirSync(dir);
  writeFileSync(join(dir, 'plugin.toml'), `schema = 1
id = "planning"
name = "Planning"
version = "1.0.0"
window = "window.luau"
`);
  writeFileSync(join(dir, 'window.luau'), `tern.command({
  id = "notes", title = "Open planning notes",
  run = function(cx)
    cx.canvas:open({ title = "Projects", md = "Planning notes" })
  end,
})
`);
}

async function renameTab(w, title) {
  await w.command('Rename Tab');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(title));
  await w.ctl('key', 'Enter');
  await w.wait(title, async () => (await w.state()).tabs.some(t => t.title === title && t.active));
}

async function previousWindow(lab, ownDaemon = false) {
  const w = await lab.open({ cwd: lab.project('Atlas'), ownDaemon });
  await w.ctl('locale', 'en-US');
  await w.wait('the previous Projects split', async () => (await w.state()).panes.length === 2);
  await w.command('Project Spaces: Add Project');
  await w.click(/添加当前目录.*Atlas/);
  await w.visible('Collapse', 'Button');
  return w;
}

desktop('upgrading the former tern-project-spaces creator reclaims only its own split', async lab => {
  installNotes(lab);
  const upgrade = installLegacy(lab, 'tern-project-spaces');
  const w = await lab.open();
  await w.ctl('locale', 'en-US');
  await w.wait('the former Projects split', async () => (await w.state()).panes.length === 2);
  const shell = (await w.state()).focused.id;
  await renameTab(w, 'Planning session');
  await w.command('Open planning notes');
  await w.visible('Planning notes');
  const notes = (await w.state()).focused.id;
  await w.close();
  upgrade();
  const next = await lab.open();
  await next.visible('Hide Projects', 'Button');
  await next.click('Hide Projects', 'Button');
  await next.click('Planning session', 'Button');
  await next.visible('Planning notes');
  assert.deepEqual((await next.state()).panes.map(p => p.id).sort(), [shell, notes].sort());
});

desktop('a live upgrade preserves names, pins, widgets and unrelated Projects content', async lab => {
  const upgrade = installLegacy(lab);
  const cwd = lab.project('Atlas');
  const pin = transcript(lab, cwd, 'Older topic', 'First transcript');
  utimesSync(pin.path, 1, 1);
  transcript(lab, cwd, 'Latest topic', 'Recent transcript');
  const w = await previousWindow(lab);
  const before = await w.state();
  const widgets = ['clock', 'tern-workspaces/project', 'cpu@ring'];
  await w.ctl('widgets', 'set', ...widgets);
  await w.click(/^Older topic /, 'ListBoxOption', 'right');
  await w.click('Pin', 'MenuItem');
  await w.click('Atlas', 'ListBoxOption', 'right');
  await w.click('Rename', 'MenuItem');
  await w.ctl('type', '"Observatory"');
  await w.ctl('key', 'Enter');
  await w.visible('Observatory', 'ListBoxOption');
  await w.visible('Observatory', 'Button'); // The previous Projects widget.

  await w.command('New session');
  await w.wait('the unbound session and its old Projects split', async () => {
    const s = await w.state();
    return s.sessions.length === 2 && s.panes.length === 2;
  });
  const unbound = (await w.state()).focused.id;
  await w.command('New canvas block');
  await w.ctl('canvas', 'wait');
  await w.ctl('canvas', 'rect', 100, 100, 80, 60);
  await renameTab(w, 'Projects');
  const board = (await w.state()).canvas_blocks[0].canvas;
  const work = await w.state();
  assert.deepEqual(work.widgets.ids, widgets);

  upgrade();
  await w.command('Reload plugins');
  await w.visible('Hide Projects', 'Button');
  const first = await w.visible('Older topic', 'Button');
  assert.ok(first.y < (await w.visible('Latest topic', 'Button')).y);
  assert.deepEqual((await w.state()).widgets.ids, widgets);
  assert.equal((await w.state()).tabs_width, before.tabs_width);
  await w.click('Observatory', 'Button');
  await w.visible('Current project: Observatory', 'Button');
  const current = await w.state();
  assert.equal(current.focused.cwd, cwd);
  assert.deepEqual(current.panes.map(p => p.id), [before.focused.id]);
  await w.click('Hide Projects', 'Button');
  await w.visible(/./, 'SearchInput');
  await w.click('Projects', 'Button');
  await w.visible('Canvas', 'Application');
  const after = await w.state();
  assert.deepEqual(after.sessions, work.sessions);
  assert.deepEqual(after.panes.map(p => p.id), [unbound]);
  assert.equal(after.canvas_blocks[0].canvas, board);
  assert.equal(after.canvas_blocks[0].shapes, 1);
});

desktop('a cold upgrade reclaims the old Projects split when the daemon restores work', async lab => {
  installNotes(lab);
  const upgrade = installLegacy(lab);
  const cwd = lab.project('Atlas');
  const pin = transcript(lab, cwd, 'Older topic', 'First transcript');
  utimesSync(pin.path, 1, 1);
  transcript(lab, cwd, 'Latest topic', 'Recent transcript');
  const old = await previousWindow(lab, true);
  const primary = (await old.state()).focused.id;
  await old.click(/^Older topic /, 'ListBoxOption', 'right');
  await old.click('Pin', 'MenuItem');
  await old.click('Collapse', 'Button');
  await old.visible('Expand', 'Button');
  await old.ctl('widgets', 'set', 'clock', 'tern-workspaces/project', 'cpu@ring');
  await old.visible('Atlas', 'Button'); // The old Projects widget, not the project list item.
  await renameTab(old, 'Last shift');
  await old.command('Split Right');
  await old.wait('the legacy view and two shells', async () => (await old.state()).panes.length === 3);
  const secondary = (await old.state()).focused.id;
  await old.command('Open planning notes');
  await old.visible('Planning notes');
  const before = await old.state();
  const w = await lab.restart(old, upgrade);
  await w.click('Expand Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  assert.ok((await w.visible('Older topic', 'Button')).y < (await w.visible('Latest topic', 'Button')).y);
  await w.click(/Terminal.*Last shift/, 'Button');
  await w.visible('Planning notes');
  await w.wait('the original shells and same-title Canvas', async () =>
    (await w.state()).tabs.some(t => t.title === 'Last shift' && t.active && t.panes === 3));
  const after = await w.state();
  assert.deepEqual(after.panes.map(p => p.id).sort(), [primary, secondary, before.focused.id].sort());
  assert.equal(after.focused.cwd, cwd);
  assert.equal(after.tabs.length, before.tabs.length);
  assert.deepEqual(after.widgets.ids, before.widgets.ids);
  assert.ok(!(await w.nodes()).some(n => n.role === 'Button' && n.name === 'Atlas'));
  assert.deepEqual(after.sessions.map(s => s.name), before.sessions.map(s => s.name));
});

desktop('without a widget a hidden tree and a collapsed project survive upgrade, reload and restart', async lab => {
  const upgrade = installLegacy(lab);
  const w = await previousWindow(lab);
  await w.click('Collapse', 'Button');
  await w.visible('Expand', 'Button');
  await w.command('Toggle Projects View');
  await w.wait('the hidden legacy view', async () => (await w.state()).panes.length === 1);
  const before = await w.state();
  assert.ok(!before.widgets.ids.includes('tern-workspaces/project'));
  upgrade();
  await w.command('Reload plugins');
  await w.visible(/./, 'SearchInput');
  await w.command('Toggle Projects View');
  await w.visible('Expand Atlas', 'Button');
  await w.click('Hide Projects', 'Button');
  await w.command('Reload plugins');
  await w.visible(/./, 'SearchInput');
  await w.close();

  const restarted = await lab.open();
  await restarted.visible(/./, 'SearchInput');
  await restarted.command('Toggle Projects View');
  await restarted.click('Expand Atlas', 'Button');
  await restarted.visible('Current project: Atlas', 'Button');
  assert.equal((await restarted.nodes()).filter(n => n.name.startsWith('New in ')).length, 1);
  const after = await restarted.state();
  assert.deepEqual(after.sessions.map(s => s.name), before.sessions.map(s => s.name));
  assert.ok(after.tabs.every(tab => tab.panes === 1));
  assert.deepEqual(after.widgets.ids, before.widgets.ids);
});
