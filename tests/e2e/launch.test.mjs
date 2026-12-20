import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { dirname, join, normalize } from 'node:path';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { desktop } from './desktop.mjs';
import { isolateOmp } from './omp.mjs';

async function atlas(lab) {
  const w = await lab.open();
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  return w;
}

desktop('a launch menu cannot recreate a Tern Session closed after the menu opened', async lab => {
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
  await w.wait('an empty Tern Session', async () => !(await w.state()).tabs.length);
  rmSync(cwd, { recursive: true, maxRetries: 5 });
  await w.command('Split down');
  await w.visible('Project root unavailable');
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
    assert.ok(names.includes(block), `Missing ${block} in the project space menu`);
  }
}

desktop('both project space menus target Atlas while unbound splits follow the shell', async lab => {
  const w = await atlas(lab);
  const original = await w.state();
  await w.command('New session');
  await w.visible('Atlas', 'Button');
  await enterSubfolder(w, lab);
  await w.command('Split right');
  await w.wait('an unbound split', async () => (await w.state()).panes.length === 2);
  assert.equal((await w.state()).focused.cwd, lab.project('Atlas/nested'));
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*nested/);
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

// Observe real shell starts, including a shell closed before the next ctl state.
function observeSpawns(lab) {
  const dir = join(lab.config, 'plugins', 'launch-observer');
  const path = join(lab.root, 'shell-starts');
  mkdirSync(dir);
  writeFileSync(join(dir, 'plugin.toml'), `schema = 1
id = "launch-observer"
name = "Launch observer"
version = "1.0.0"
host = "host.luau"
`);
  writeFileSync(join(dir, 'host.luau'), `local count = 0
tern.on("spawn", function(spec)
  count += 1
  tern.fs.write(${JSON.stringify(path)}, tostring(count))
  return spec
end)
`);
  return () => Number(readFileSync(path, 'utf8'));
}

desktop('an empty Atlas opens only the requested notebook without starting another shell', async lab => {
  const spawns = observeSpawns(lab);
  const w = await atlas(lab);
  await w.ctl('session', 'close');
  await w.wait('an empty Tern Session', async () => !(await w.state()).tabs.length);
  await w.click('New in Atlas', 'Button');
  await w.click('Notebook', 'MenuItem');
  const state = await w.wait('a ready notebook', async () => {
    const s = await w.state();
    return s.notebook_blocks[0]?.phase === 'ready' && s;
  });
  assert.equal(dirname(state.notebook_blocks[0].path), lab.project('Atlas'));
  assert.deepEqual(state.tabs.map(t => t.panes), [1]);
  assert.equal(spawns(), 1);
});

desktop('both Atlas menus open the Atlas repository and files after cd to Beacon', async lab => {
  const spawns = observeSpawns(lab);
  const atlasRoot = lab.project('Atlas');
  const beaconRoot = lab.project('Beacon');
  for (const cwd of [atlasRoot, beaconRoot]) {
    execFileSync('git', ['init', '--quiet'], { cwd, env: lab.env, windowsHide: true });
  }
  const w = await atlas(lab);
  const shell = (await w.state()).focused.id;
  async function enterBeacon() {
    await w.wait('the shell prompt', async () => (await w.state()).focused?.prompt);
    await w.ctl('type', '"cd ../Beacon"');
    await w.ctl('key', 'Enter');
    await w.wait('the shell in Beacon', async () => (await w.state()).focused?.cwd === beaconRoot);
  }
  await enterBeacon();
  await w.command('New session');
  await enterBeacon();
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Beacon/);
  await w.visible('Current project: Beacon', 'Button');
  const beaconShell = (await w.state()).focused.id;

  for (const menu of ['right', '+']) {
    for (const kind of ['Git', 'Notebook', 'Board', 'Terminal']) {
      const before = spawns();
      if (menu === 'right') await w.click('Atlas', 'Button', 'right');
      else await w.click('New in Atlas', 'Button');
      await w.click(kind, 'MenuItem');
      await w.visible('Current project: Atlas', 'Button');
      const state = await w.wait(`${menu} opens ${kind}`, async () => {
        const s = await w.state();
        const id = s.focused?.id;
        if (kind === 'Git') return s.git_blocks.blocks.find(b => b.id === id)?.repo.ready && s;
        if (kind === 'Notebook') return s.notebook_blocks.find(b => b.id === id)?.phase === 'ready' && s;
        if (kind === 'Board') return s.board_blocks.find(b => b.id === id)?.phase === 'ready' && s;
        return id !== shell && id !== beaconShell && s.focused?.prompt && s;
      });
      assert.deepEqual(state.tabs.map(t => t.panes).sort(), [1, 2]);
      const focused = b => b.id === state.focused.id;
      if (kind === 'Git') assert.equal(normalize(state.git_blocks.blocks.find(focused).repo.path), atlasRoot);
      if (kind === 'Notebook') assert.equal(dirname(state.notebook_blocks.find(focused).path), atlasRoot);
      if (kind === 'Board') assert.equal(normalize(state.board_blocks.find(focused).path), join(atlasRoot, 'TODO.md'));
      if (kind === 'Terminal') assert.equal(state.focused.cwd, atlasRoot);
      await w.command('Close block');
      await w.wait('the original shell in Beacon', async () => {
        const s = await w.state();
        return s.focused?.id === shell && s.focused.cwd === beaconRoot;
      });
      await w.click('Beacon', 'Button');
      await w.visible('Current project: Beacon', 'Button');
      assert.equal((await w.state()).focused.id, beaconShell);
      assert.equal(spawns() - before, kind === 'Terminal' ? 1 : 0);
    }
  }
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
