import { execFileSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { desktop } from './desktop.mjs';

function register({ seedProjects, project }, ...entries) {
  const projects = entries.map(({ name, folder = name, ...binding }) => {
    const cwd = project(folder);
    return { name, cwd, key: cwd.replaceAll('\\', '/').toLowerCase(), id: folder, host: 0, session_name: '', ...binding };
  });
  seedProjects(projects);
}

desktop('a reused Tern Session name and stale ID do not grant ownership of another directory', async lab => {
  register(lab, { name: 'Default', folder: 'Registered', session_name: 'Default', session_id: 4 });
  const cwd = lab.project('Unrelated');
  const w = await lab.open({ cwd });
  await w.visible('New in Default', 'Button');
  assert.doesNotMatch((await w.ctl('system')).title, /\[Default\]/);
  await w.click('Default', 'Button');
  await w.visible(/Rename the project or the conflicting Tern Session/);
  const state = await w.state();
  assert.deepEqual(state.sessions.map(s => s.name), ['Default']);
  assert.equal(state.focused.cwd, cwd);
});

async function enter(w, cwd) {
  await w.wait('the shell prompt', async () => (await w.state()).focused?.prompt);
  await w.ctl('type', JSON.stringify(`cd "${cwd}"`));
  await w.ctl('key', 'Enter');
  await w.wait('the shell in the registered folder', async () => (await w.state()).focused?.cwd === cwd);
  await w.click('Refresh projects', 'Button');
}

async function restoreNested(lab, cold) {
  const cwd = lab.project('Atlas');
  const nested = lab.project('Atlas/nested');
  const setup = await lab.open({ cwd, ownDaemon: cold });
  await setup.ctl('locale', 'en-US');
  await setup.click('Add project', 'Button');
  await setup.click(/Add current folder.*Atlas/);
  await setup.visible('Current project: Atlas', 'Button');
  await enter(setup, nested);
  const before = await setup.state();
  const w = cold ? await lab.restart(setup) : setup;
  if (cold) await w.ctl('locale', 'en-US');
  else await w.command('Reload plugins');
  await w.wait('the original shell in nested', async () => (await w.state()).focused?.cwd === nested);
  await w.visible('Current project: Atlas', 'Button');
  await w.visible(/nested.*Terminal.*Focused/, 'Button');
  const restored = await w.state();
  assert.deepEqual(restored.sessions, before.sessions);
  assert.equal(restored.focused.id, before.focused.id);
  assert.equal(restored.focused.cwd, nested);
  assert.match((await w.ctl('system')).title, /^\[Atlas\]/);

  await w.command('Split right');
  await w.wait('a second shell at the project root', async () => (await w.state()).focused?.cwd === cwd);
  const split = await w.state();
  assert.deepEqual(split.tabs.map(t => t.panes), [2]);
  assert.notEqual(split.focused.id, before.focused.id);
  assert.ok(split.panes.some(p => p.id === before.focused.id));
}

desktop('reloading after cd keeps the same active terminal and roots the next split in the project',
  lab => restoreNested(lab, false));
desktop('a daemon restart after cd keeps the same active terminal and roots the next split in the project',
  lab => restoreNested(lab, true));

desktop('a conflicting restored Tern Session stays unrelated after a split changes directory', async lab => {
  register(lab, { name: 'Atlas', session_name: 'Default', session_id: 4 });
  const w = await lab.open({ cwd: lab.project('Elsewhere') });
  await w.ctl('locale', 'en-US');
  await w.visible('Atlas', 'Button');
  await w.command('Split right');
  await w.wait('two unrelated shells', async () => (await w.state()).panes.length === 2);
  await enter(w, lab.project('Atlas'));
  await w.command('New session');
  await w.command('Reload plugins');
  await w.click('Atlas', 'Button', 'right');
  await w.visible('Open project space', 'MenuItem');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Close Tern Session'));
});

desktop('a recycled Tern Session ID cannot regain ownership by changing the first shell directory', async lab => {
  const cwd = lab.project('Atlas/unrelated');
  const setup = await lab.open({ cwd, ownDaemon: true });
  const other = await setup.wait('the original named Tern Session', async () =>
    JSON.parse(execFileSync('tern', ['ls', '--json'], setup.options)).sessions[0]);
  assert.ok(Number.isInteger(other.id));
  const shell = (await setup.state()).focused.id;
  const w = await lab.restart(setup, () => {
    register(lab, { name: 'Atlas', session_name: other.name, session_id: other.id });
  });
  await w.wait('the unrelated shell in a subdirectory', async () => {
    const { focused } = await w.state();
    return focused?.id === shell && focused.cwd === cwd;
  });
  assert.equal(JSON.parse(execFileSync('tern', ['ls', '--json'], w.options)).sessions[0].id, other.id);
  await w.ctl('locale', 'en-US');
  await w.visible('Atlas', 'Button');
  await enter(w, lab.project('Atlas'));
  assert.doesNotMatch((await w.ctl('system')).title, /\[Atlas\]/);
  await w.command('Reload plugins');
  await w.click('Atlas', 'Button', 'right');
  await w.visible('Open project space', 'MenuItem');
  assert.doesNotMatch((await w.ctl('system')).title, /\[Atlas\]/);
});

desktop('a manual registration cannot claim an unrelated Tern Session after cd or reload', async lab => {
  const cwd = lab.project('Default');
  const w = await lab.open();
  await w.ctl('locale', 'en-US');
  await w.command('Add Project');
  await w.click(/Enter path manually/);
  await w.visible(/./, 'TextInput');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(cwd));
  await w.ctl('key', 'Enter');
  await w.visible('Collapse Default', 'Button');
  await enter(w, cwd);
  assert.doesNotMatch((await w.ctl('system')).title, /\[Default\]/);
  await w.command('Reload plugins');
  await w.visible('New in Default', 'Button');
  assert.doesNotMatch((await w.ctl('system')).title, /\[Default\]/);
  await w.click('Default', 'Button');
  await w.visible(/Rename the project or the conflicting Tern Session/);
  assert.deepEqual((await w.state()).sessions.map(s => s.name), ['Default']);
});

desktop('a saved binding wins over a second Tern Session with the project name and root', async lab => {
  const cwd = lab.project('Atlas');
  const setup = await lab.open({ cwd });
  await setup.ctl('locale', 'en-US');
  await rename(setup, 'Atlas');
  await setup.command('New session');
  await rename(setup, 'Atlas-2');
  const { sessions } = JSON.parse(execFileSync('tern', ['ls', '--json'], setup.options));
  const bound = sessions.find(s => s.name === 'Atlas-2');
  await setup.close();
  register(lab, { name: 'Atlas', session_name: bound.name, session_id: bound.id });
  const w = await lab.open({ cwd });
  await w.click(/^(Current project: )?Atlas$/, 'Button');
  await w.visible('Current project: Atlas', 'Button');
  const state = await w.state();
  assert.equal(state.sessions.find(s => s.current).name, 'Atlas-2');
  assert.deepEqual(state.sessions.map(s => s.name).sort(), ['Atlas', 'Atlas-2']);
});

async function rename(w, name) {
  await w.command('Rename session');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(name));
  await w.ctl('key', 'Enter');
  await w.wait(`Tern Session ${name}`, async () => (await w.state()).sessions.some(s => s.current && s.name === name));
}

desktop('restoring a renamed Tern Session in stages preserves the project binding through a daemon restart', async lab => {
  register(lab, { name: 'Atlas', session_name: 'Custom', session_id: 99 });
  const cwd = lab.project('Atlas');
  const w = await lab.open({ cwd, ownDaemon: true });
  await w.ctl('locale', 'en-US');
  await w.visible('Atlas', 'Button');
  assert.equal((await w.state()).sessions.length, 1);
  await rename(w, 'Custom');
  await w.click('Refresh projects', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  await rename(w, 'Atlas-2');
  await w.wait('the project title after a native rename', async () => (await w.ctl('system')).title.startsWith('[Atlas]'));
  await w.command('New session');
  await rename(w, 'Atlas');
  await w.visible('Atlas', 'Button');
  assert.doesNotMatch((await w.ctl('system')).title, /\[Atlas\]/);
  const restarted = await lab.restart(w);
  await restarted.command('Tern Project Space: Switch Project Space');
  await restarted.click(`Atlas${cwd}`, 'ListBoxOption');
  await restarted.visible('Current project: Atlas', 'Button');
  const state = await restarted.state();
  assert.equal(state.sessions.find(s => s.current).name, 'Atlas-2');
  assert.equal(state.sessions.length, 2);
  assert.equal(state.focused.cwd, cwd);
  assert.match((await restarted.ctl('system')).title, /^\[Atlas\]/);
});

desktop('a stale close menu reports a vanished Tern Session; only opening the project space recreates it', async lab => {
  register(lab, { name: 'Atlas' });
  const cwd = lab.project('Atlas');
  const w = await lab.open({ cwd: lab.project('Unrelated') });
  await w.click('Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  await w.click('Current project: Atlas', 'Button', 'right');
  await w.visible('Close Tern Session', 'MenuItem');
  execFileSync('tern', ['kill', 'session', 'Atlas'], w.options);
  await w.wait('the surviving Tern Session', async () => (await w.state()).sessions.length === 1);
  await w.click('Close Tern Session', 'MenuItem');
  await w.visible(/Tern Session no longer available/);
  await w.click('Atlas', 'Button');
  await w.click('Current project: Atlas', 'Button', 'right');
  await w.click('Close Tern Session', 'MenuItem');
  await w.wait('the other Tern Session', async () => (await w.state()).sessions.length === 1);
  await w.click('Refresh projects', 'Button');
  assert.deepEqual((await w.state()).sessions.map(s => s.name), ['Default']);
  await w.click('Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  const rebuilt = await w.state();
  assert.equal(rebuilt.focused.cwd, cwd);
  assert.deepEqual(rebuilt.sessions.map(s => s.name).sort(), ['Atlas', 'Default']);
  await w.click('Current project: Atlas', 'Button');
  const reused = await w.state();
  assert.equal(reused.focused.id, rebuilt.focused.id);
  assert.deepEqual(reused.sessions, rebuilt.sessions);
});

desktop('a project binding survives a native rename followed immediately by a restart', async lab => {
  const cwd = lab.project('Default');
  const w = await lab.open({ cwd });
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Default/);
  await w.visible('Current project: Default', 'Button');
  await rename(w, 'Custom');
  await w.close();
  const restarted = await lab.open({ cwd });
  await restarted.click(/^(Current project: )?Default$/, 'Button');
  await restarted.visible('Current project: Default', 'Button');
  assert.deepEqual((await restarted.state()).sessions.map(s => s.name), ['Custom']);
});
