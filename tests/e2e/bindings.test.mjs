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

async function enter(w, cwd) {
  await w.wait('the shell prompt', async () => (await w.state()).focused?.prompt);
  await w.ctl('type', JSON.stringify(`cd "${cwd}"`));
  await w.ctl('key', 'Enter');
  await w.wait('the shell in the registered folder', async () => (await w.state()).focused?.cwd === cwd);
  await w.click('Refresh projects', 'Button');
}

desktop('plugin reload and daemon restart preserve a nested shell and start new splits at the project root', async lab => {
  const cwd = lab.project('Atlas');
  const nested = lab.project('Atlas/nested');
  const setup = await lab.open({ cwd, ownDaemon: true });
  await setup.ctl('locale', 'en-US');
  await setup.click('Add project', 'Button');
  await setup.click(/Add current folder.*Atlas/);
  await setup.visible('Current project: Atlas', 'Button');
  await enter(setup, nested);
  const before = await setup.state();
  async function verifyRestoredShell(w) {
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

  await setup.command('Reload plugins');
  await verifyRestoredShell(setup);
  await setup.command('Close block');
  await setup.wait('only the original nested shell before restart', async () => {
    const { panes, focused } = await setup.state();
    return panes.length === 1 && focused?.id === before.focused.id && focused.cwd === nested;
  });

  const restored = await lab.restart(setup);
  await restored.ctl('locale', 'en-US');
  await verifyRestoredShell(restored);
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
