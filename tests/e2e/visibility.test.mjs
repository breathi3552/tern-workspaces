import assert from 'node:assert/strict';
import { desktop } from './desktop.mjs';

async function projects(w) {
  await w.visible('Hide Projects', 'Button');
  const nodes = await w.nodes();
  assert.equal(nodes.filter(n => n.name === 'Projects' && n.role === 'Label').length, 1);
  assert.ok(!nodes.some(n => n.role === 'SearchInput'));
}

async function layout(w) {
  const state = await w.state();
  return { panes: state.panes.map(p => p.id).sort(), focused: state.focused?.id };
}

async function native(w) {
  await w.visible(/./, 'SearchInput');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Hide Projects'));
}

desktop('rapid toggles and plugin reload respect each window’s own navigation', async lab => {
  const a = await lab.open();
  await a.ctl('locale', 'en-US');
  await a.click('Hide Projects', 'Button');
  await native(a);
  const b = await lab.open({ cwd: lab.project('Beacon') });
  await b.ctl('locale', 'en-US');
  await projects(b);
  await native(a);
  const before = await Promise.all([layout(a), layout(b)]);
  async function checkOtherWindow(w, shown, expectedWork) {
    const nodes = await w.nodes();
    assert.equal(nodes.some(n => n.name === 'Hide Projects'), shown);
    assert.equal(nodes.some(n => n.role === 'SearchInput'), !shown);
    assert.deepEqual(await layout(w), expectedWork);
  }
  await b.command('Show Files');
  const files = await b.visible(/Files.*Beacon/, 'Tree');
  await b.ctl('move', files.x, files.y);
  const { x, y } = await b.visible(/^Toggle Projects/, 'Button');
  const clickFilesToggle = () => b.ctl('click', x, y);
  // Submit inputs to both windows before awaiting either UI transition.
  await Promise.all([a.command('Toggle Projects View'), clickFilesToggle()]);
  await Promise.all([projects(a), native(b)]);
  await checkOtherWindow(a, true, before[0]);
  for (const shown of [true, false, true]) {
    await clickFilesToggle();
    await (shown ? projects(b) : native(b));
    await checkOtherWindow(a, true, before[0]);
  }
  await a.click('Hide Projects', 'Button');
  await native(a);
  await checkOtherWindow(b, true, before[1]);
  await a.command('Reload plugins');
  await checkOtherWindow(b, true, before[1]);
  await a.command('Show Files');
  const reloadedFiles = await a.visible(/Files.*Atlas/, 'Tree');
  await a.ctl('move', reloadedFiles.x, reloadedFiles.y);
  await a.visible(/^Toggle Projects/, 'Button');
  await checkOtherWindow(a, false, before[0]);
  await checkOtherWindow(b, true, before[1]);
  await b.command('Hide Files');
  await b.click('Hide Projects', 'Button');
  await native(b);
  await a.command('Toggle Projects View');
  await projects(a);
  await checkOtherWindow(b, false, before[1]);
  assert.deepEqual(await layout(a), before[0]);
});
