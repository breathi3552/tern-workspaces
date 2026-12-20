import assert from 'node:assert/strict';
import { desktop } from './desktop.mjs';

desktop('first install offers a project folder without consuming a content pane', async lab => {
  const w = await lab.open();
  await w.visible('No projects yet');
  await w.visible('Add project', 'Button');
  assert.deepEqual((await w.state()).tabs.map(tab => tab.panes), [1]);
});

desktop('the project tree yields native navigation to unbound Tern Sessions on demand', async lab => {
  const w = await lab.open();
  await w.visible('Projects', 'Label');
  assert.ok(!(await w.nodes()).some(n => n.role === 'SearchInput' || n.name === 'Atlas'));
  await w.command('Toggle Projects View');
  await w.visible(/./, 'SearchInput');
  await w.click('Atlas', 'Button');
  await w.command('Toggle Projects View');
  await w.click('Add project', 'Button');
  await w.visible(/Add current folder.*Atlas/);
});

desktop('switching to an open project space restores its Tern Session and preserves user splits', async lab => {
  const cwd = lab.project('Atlas');
  const w = await lab.open({ cwd });
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  await w.command('Split Right');
  await w.wait('two content panes', async () => (await w.state()).panes.length === 2);
  const before = await w.state();
  const current = state => state.sessions.find(s => s.current).name;
  const contents = state => state.panes.map(p => p.id).sort();

  await w.command('New session');
  await w.wait('an unbound Tern Session', async () => current(await w.state()) !== current(before));
  await w.command('Rename Tab');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', '"Unbound"');
  await w.ctl('key', 'Enter');
  await w.wait('the renamed tab', async () => (await w.state()).tabs.some(t => t.active && t.title === 'Unbound'));
  const unbound = await w.state();
  await w.click('Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  const after = await w.state();
  assert.equal(current(after), current(before));
  assert.equal(after.focused.cwd, cwd);
  assert.deepEqual(contents(after), contents(before));
  assert.equal((await w.nodes()).filter(n => n.name === 'Projects').length, 1);

  await w.command('Toggle Projects View');
  await w.click('Unbound', 'Button');
  await w.wait('the original unbound Tern Session', async () => current(await w.state()) === current(unbound));
  assert.deepEqual(contents(await w.state()), contents(unbound));
});
