import assert from 'node:assert/strict';
import { desktop } from './desktop.mjs';

desktop('disabling Tern Project Space restores native navigation to unbound work', async lab => {
  const w = await lab.open();
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  await w.command('New session');
  await w.visible('Atlas', 'Button');
  await w.command('Rename Tab');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', '"Independent work"');
  await w.ctl('key', 'Enter');
  const unbound = await w.wait('a named unbound tab', async () => {
    const state = await w.state();
    return state.tabs.some(t => t.active && t.title === 'Independent work') && state.focused.id;
  });
  await w.click('Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  assert.ok(!(await w.nodes()).some(n => n.role === 'SearchInput'));
  await w.ctl('prefs', 'plugins');
  // Tern parses the control line again, so quote the whole selector as one argument.
  const pluginSwitch = JSON.stringify('[aria-label="Tern Project Space"]');
  await w.ctl('a11y', 'click', pluginSwitch);
  await w.ctl('prefs', 'close');
  await w.visible(/./, 'SearchInput');
  await w.click('Independent work', 'Button');
  await w.wait('the original unbound shell', async () => (await w.state()).focused?.id === unbound);
  assert.ok(!(await w.nodes()).some(n => n.name === 'Hide Projects'));
  await w.ctl('prefs', 'plugins');
  await w.ctl('a11y', 'click', pluginSwitch);
  await w.ctl('prefs', 'close');
  await w.click('Atlas', 'Button');
  await w.visible('Current project: Atlas', 'Button');
  assert.deepEqual((await w.state()).tabs.map(t => t.panes), [1, 1]);
});
