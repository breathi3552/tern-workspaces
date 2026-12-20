import assert from 'node:assert/strict';
import { desktop } from './desktop.mjs';

async function atlas(lab) {
  const w = await lab.open({ cwd: lab.project('Atlas') });
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  return w;
}

desktop('the project tree identifies same-title terminals by tab and keeps user Canvas blocks', async lab => {
  const w = await atlas(lab);
  const first = (await w.state()).focused.id;
  await w.command('New tab');
  await w.wait('a second tab', async () => (await w.state()).tabs.length === 2);
  const second = (await w.state()).focused.id;
  await w.command('New canvas block');
  await w.wait('Canvas beside the second terminal', async () => (await w.state()).tabs[1].panes === 2);
  const canvas = (await w.state()).focused.id;
  await w.visible(/Canvas.*Tab 2.*Focused/, 'Button');
  await w.click(/Atlas.*Terminal.*Tab 1/, 'Button');
  await w.visible(/Atlas.*Terminal.*Tab 1.*Focused/, 'Button');
  assert.equal((await w.state()).focused.id, first);
  await w.click(/Atlas.*Terminal.*Tab 2/, 'Button');
  await w.visible(/Atlas.*Terminal.*Tab 2.*Focused/, 'Button');
  assert.equal((await w.state()).focused.id, second);
  await w.click(/Canvas.*Tab 2/, 'Button');
  await w.visible(/Canvas.*Tab 2.*Focused/, 'Button');
  const after = await w.state();
  assert.equal(after.focused.id, canvas);
  assert.deepEqual(after.tabs.map(tab => tab.panes), [1, 2]);
});

desktop('a block closed while its menu is open cannot redirect Close to a same-title sibling', async lab => {
  const w = await atlas(lab);
  const sibling = (await w.state()).focused.id;
  await w.command('New tab');
  await w.click(/Atlas.*Tab 2.*Focused/, 'Button', 'right');
  await w.visible('Close', 'MenuItem');
  await w.ctl('tab', 'close');
  await w.visible(/Atlas.*Tab 1.*Focused/, 'Button');
  await w.click('Close', 'MenuItem');
  await w.visible(/Block no longer available/);
  const after = await w.state();
  assert.equal(after.focused.id, sibling);
  assert.deepEqual(after.tabs.map(tab => tab.panes), [1]);
});

desktop('Focus crosses project spaces and Close removes only the chosen background block', async lab => {
  const w = await atlas(lab);
  const first = (await w.state()).focused.id;
  await w.command('New tab');
  await w.visible(/Atlas.*Tab 2.*Focused/, 'Button');
  const second = (await w.state()).focused.id;
  await w.click('Add project', 'Button');
  await w.click(/Enter path manually/);
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(lab.project('Boreal').replaceAll('\\', '/')));
  await w.ctl('key', 'Enter');
  await w.click('Boreal', 'Button');
  await w.visible(/Boreal.*Terminal.*Focused/, 'Button');
  const boreal = (await w.state()).focused.id;

  await w.click(/Atlas.*Tab 1/, 'Button', 'right');
  await w.click('Focus', 'MenuItem');
  await w.visible('Current project: Atlas', 'Button');
  await w.visible(/Atlas.*Tab 1.*Focused/, 'Button');
  assert.equal((await w.state()).focused.id, first);
  await w.click(/Boreal.*Terminal/, 'Button');
  await w.visible('Current project: Boreal', 'Button');
  assert.equal((await w.state()).focused.id, boreal);

  await w.click(/Atlas.*Tab 1/, 'Button', 'right');
  await w.click('Close', 'MenuItem');
  await w.wait('a single Atlas block', async () =>
    (await w.nodes()).filter(n => n.role === 'Button' && /Atlas.*Terminal/.test(n.name)).length === 1);
  const after = await w.state();
  assert.equal(after.focused.id, boreal);
  assert.deepEqual(after.sessions.map(s => s.tabs), [1, 1]);
  await w.click(/Atlas.*Terminal/, 'Button');
  await w.visible('Current project: Atlas', 'Button');
  assert.equal((await w.state()).focused.id, second);
});

desktop('refreshing a scrolled project space keeps the visible work and terminal focus', async lab => {
  const w = await atlas(lab);
  for (let n = 2; n <= 9; n++) {
    await w.command('New tab');
    await w.wait(`tab ${n}`, async () => (await w.state()).tabs.length === n);
  }
  await w.ctl('resize', 800, 440);
  const row = await w.visible(/Atlas.*Tab 2/, 'Button');
  await w.ctl('move', row.x, row.y);
  await w.ctl('wheel', 0, 500);
  await w.visible(/Atlas.*Tab 9/, 'Button');
  await w.click(/Atlas.*Tab 8/, 'Button');
  await w.visible(/Atlas.*Tab 8.*Focused/, 'Button');
  const focused = (await w.state()).focused.id;
  await w.click('Refresh projects', 'Button');
  await w.visible(/Atlas.*Tab 8.*Focused/, 'Button');
  assert.equal((await w.state()).focused.id, focused);
  assert.ok((await w.nodes()).some(n => n.name === 'Terminal input' && n.states?.includes('focused')));
});
