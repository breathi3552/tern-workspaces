import assert from 'node:assert/strict';
import { existsSync, rmSync } from 'node:fs';
import { desktop } from './desktop.mjs';
import { isolateOmp } from './omp.mjs';

async function atlas(lab) {
  const w = await lab.open();
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/添加当前目录.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  return w;
}

desktop('a launch menu cannot recreate a session closed after the menu opened', async lab => {
  const w = await atlas(lab);
  await w.command('New session');
  await w.click('Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  await w.click('New in Atlas', 'Button');
  await w.visible('Terminal', 'MenuItem');
  await w.ctl('session', 'close');
  const remaining = await w.state();
  await w.click('Terminal', 'MenuItem');
  await w.visible('Project changed');
  const after = await w.state();
  assert.deepEqual(after.sessions, remaining.sessions);
  assert.equal(after.focused.id, remaining.focused.id);
  assert.deepEqual(after.tabs.map(t => t.panes), [1]);
});

async function enterSubfolder(w, lab) {
  const path = lab.project('Atlas/nested');
  await w.wait('the shell prompt', async () => (await w.state()).focused?.prompt);
  await w.ctl('type', '"cd nested"');
  await w.ctl('key', 'Enter');
  await w.wait('the shell in nested', async () => (await w.state()).focused?.cwd === path);
}

desktop('native splits use a rooted tab without content and preserve the shell after cd', async lab => {
  const w = await atlas(lab);
  const cwd = lab.project('Atlas');
  await w.ctl('session', 'close');
  await w.wait('an empty session', async () => !(await w.state()).tabs.length);
  rmSync(cwd, { recursive: true, maxRetries: 5 });
  await w.command('Split down');
  await w.visible('Project folder unavailable');
  assert.deepEqual((await w.state()).tabs, []);
  lab.project('Atlas');
  await w.command('Split down');
  await w.wait('a new shell in Atlas', async () => (await w.state()).focused?.cwd === cwd);
  assert.deepEqual((await w.state()).tabs.map(t => t.panes), [1]);
  for (const command of ['Split right', 'Split down', 'New shell block', 'New tab']) {
    await enterSubfolder(w, lab);
    const before = await w.state();
    await w.command(command);
    await w.wait(`${command} in Atlas`, async () => (await w.state()).focused?.cwd === cwd);
    const after = await w.state();
    if (command === 'New tab') {
      assert.deepEqual(after.tabs.map(t => t.panes), [4, 1]);
    } else {
      const axis = command === 'Split down' ? 'rows' : 'cols';
      const original = before.panes.find(p => p.id === before.focused.id);
      await w.wait(`${command} leaves the original shell alongside`, async () => {
        const shell = (await w.state()).panes.find(p => p.id === original.id);
        return shell && shell[axis] < original[axis];
      });
      assert.equal(after.tabs.length, 1);
      assert.equal(after.tabs[0].panes, before.tabs[0].panes + 1);
    }
  }
});

async function checkMenu(w) {
  await w.visible('Agent', 'MenuItem');
  const names = (await w.nodes()).filter(n => n.role === 'MenuItem').map(n => n.name);
  for (const block of ['Agent', 'Terminal', 'Browser', 'Note', 'Database', 'Notebook', 'Board', 'Canvas', 'Task Manager', 'Screen', 'Git']) {
    assert.ok(names.includes(block), `Missing ${block} in the project menu`);
  }
}

desktop('both project menus target Atlas while unbound splits follow the shell', async lab => {
  const w = await atlas(lab);
  const original = await w.state();
  await w.command('New session');
  await w.visible('Atlas', 'Button');
  await enterSubfolder(w, lab);
  await w.command('Split right');
  await w.wait('an unbound split', async () => (await w.state()).panes.length === 2);
  assert.equal((await w.state()).focused.cwd, lab.project('Atlas/nested'));
  await w.click('Add project', 'Button');
  await w.click(/添加当前目录.*nested/);
  await w.visible('Current project: nested', 'Button');
  const nested = await w.state();

  await w.click('Atlas', 'Button', 'right');
  await checkMenu(w);
  await w.click('Canvas', 'MenuItem');
  await w.visible('Current project: Atlas', 'Button');
  const canvas = await w.wait('a focused Canvas', async () => {
    const state = await w.state();
    return state.canvas_blocks.some(b => b.focused) && state;
  });
  assert.equal(canvas.sessions.find(s => s.current).name, original.sessions[0].name);
  assert.equal(canvas.focused.cwd, lab.project('Atlas'));
  assert.deepEqual(canvas.tabs.map(t => t.panes), [2, 2]);
  assert.ok(canvas.panes.some(p => p.id === original.focused.id));

  await w.ctl('session', 'close');
  await w.visible('Current project: nested', 'Button');
  assert.equal((await w.state()).focused.id, nested.focused.id);
  await w.click('New in Atlas', 'Button');
  await checkMenu(w);
  await w.click('Terminal', 'MenuItem');
  await w.visible('Current project: Atlas', 'Button');
  await w.wait('a shell prompt in Atlas', async () => (await w.state()).focused?.prompt);
  const reopened = await w.state();
  assert.equal(reopened.focused.cwd, lab.project('Atlas'));
  assert.equal(reopened.sessions.length, 2);
  assert.deepEqual(reopened.tabs.filter(t => t.active).map(t => t.panes), [1]);
});

desktop('the Agent menu and New agent block start isolated OMP in the project root', async lab => {
  const ready = isolateOmp(lab);
  const w = await atlas(lab);
  await w.wait('the OMP sandbox', () => existsSync(ready));
  await enterSubfolder(w, lab);
  const shell = (await w.state()).focused.id;
  for (const source of ['menu', 'command']) {
    if (source === 'menu') {
      await w.click('New in Atlas', 'Button');
      await w.click('Agent', 'MenuItem');
    } else {
      await w.command('New agent block');
    }
    await w.visible('Agent block');
    const launched = await w.wait('OMP ready without a prompt submission', async () => {
      const state = await w.state();
      return state.focused?.label === 'omp' && state.focused.prompt && state;
    }, 12000);
    assert.equal(launched.focused.cwd, lab.project('Atlas'));
    assert.ok(launched.panes.some(p => p.id === shell));
    assert.equal(launched.tabs.find(t => t.active).panes, 2);
    await w.command('Close block');
    await w.wait('the original shell', async () => (await w.state()).focused?.id === shell);
  }
});
