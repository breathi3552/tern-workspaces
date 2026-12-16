import assert from 'node:assert/strict';
import { desktop } from './desktop.mjs';
import { transcript } from './omp.mjs';

// Tern's control protocol uses Meta for the PC primary shortcut modifier
// (Ctrl), e.g. Meta+Shift+t is Windows' Ctrl+Shift+T. Check the advertised
// Windows chord as well as sending the key event through the window keymap.
async function shortcut(w, title, letter) {
  await w.ctl('palette', title);
  await w.visible(new RegExp(`${RegExp.escape(title)}.*Ctrl Alt ${letter}$`, 'i'), 'ListBoxOption');
  await w.ctl('key', 'Escape');
  return () => w.ctl('key', `Meta+Alt+${letter.toLowerCase()}`);
}

async function projects(w) {
  await w.visible('Hide Projects', 'Button');
  const nodes = await w.nodes();
  assert.equal(nodes.filter(n => n.name === 'Projects' && n.role === 'Label').length, 1);
  assert.ok(!nodes.some(n => n.role === 'SearchInput'));
}

async function native(w) {
  await w.visible(/./, 'SearchInput');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Hide Projects'));
}

async function cycle(w, toggle) {
  await toggle();
  await projects(w);
  await toggle();
  await native(w);
  await toggle();
  await projects(w);
  await w.click('Hide Projects', 'Button');
  await native(w);
}

desktop('the palette reveals Projects from top tabs only on request', async lab => {
  const w = await lab.open({ settings: { tabs: 'Horizontal' } });
  await w.ctl('locale', 'en-US');
  await w.command('New tab');
  await w.wait('two top tabs', async () => (await w.nodes()).filter(n => n.role === 'Tab').length === 2);
  await cycle(w, () => w.command('Toggle Projects View'));
  assert.deepEqual((await w.state()).tabs.map(t => t.panes), [1, 1]);
});

desktop('Files reveals the offscreen tree without disabling auto-hide on startup', async lab => {
  const w = await lab.open({ settings: { tabs_autohide: true } });
  await w.ctl('locale', 'en-US');
  await w.command('Show Files');
  async function hoverFiles() {
    const files = await w.visible(/Files.*Atlas/, 'Tree');
    await w.ctl('move', files.x, files.y);
    await w.visible(/^Toggle Projects/, 'Button');
  }
  await hoverFiles();
  assert.ok(!(await w.nodes()).some(n => n.name === 'Hide Projects'));
  await cycle(w, async () => {
    await hoverFiles();
    await w.click(/^Toggle Projects/, 'Button');
  });
  assert.deepEqual((await w.state()).tabs.map(t => t.panes), [1]);
});

desktop('Ctrl+Alt+B opens, hides and reopens Projects in the active window', async lab => {
  const w = await lab.open();
  await w.click('Hide Projects', 'Button');
  await native(w);
  await cycle(w, await shortcut(w, 'Toggle Projects View', 'B'));
  assert.deepEqual((await w.state()).tabs.map(t => t.panes), [1]);
});

desktop('Ctrl+Alt+A, P and H open the add, switch and OMP history pickers', async lab => {
  const cwd = lab.project('Atlas');
  transcript(lab, cwd, 'Investigate the aurora', 'Check the forecast');
  const w = await lab.open({ cwd });
  await w.ctl('locale', 'en-US');
  const add = await shortcut(w, 'Add Project', 'A');
  await add();
  await w.click(/添加当前目录.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  const switchProject = await shortcut(w, 'Switch Project', 'P');
  await switchProject();
  await w.visible(new RegExp(RegExp.escape(cwd), 'i'), 'ListBoxOption');
  await w.ctl('key', 'Escape');
  const history = await shortcut(w, 'Resume OMP History', 'H');
  await history();
  await w.visible(/Investigate the aurora/, 'ListBoxOption');
});

desktop('rapid toggles and plugin reload respect each window’s own navigation', async lab => {
  const a = await lab.open();
  await a.ctl('locale', 'en-US');
  await a.click('Hide Projects', 'Button');
  await native(a);
  const b = await lab.open({ cwd: lab.project('Beacon') });
  await b.ctl('locale', 'en-US');
  await projects(b);
  const work = async w => (await w.state()).panes.map(p => p.id);
  const before = await Promise.all([work(a), work(b)]);
  await b.command('Show Files');
  const files = await b.visible(/Files.*Beacon/, 'Tree');
  await b.ctl('move', files.x, files.y);
  const { x, y } = await b.visible(/^Toggle Projects/, 'Button');
  for (let i = 0; i < 3; i++) await b.ctl('click', x, y);
  await native(b);
  await b.ctl('click', x, y);
  await projects(b);
  await native(a);
  await a.command('Reload plugins');
  await a.command('Show Files');
  await native(a);
  await b.command('Hide Files');
  await a.command('Toggle Projects View');
  await projects(a);
  await projects(b);
  assert.deepEqual(await Promise.all([work(a), work(b)]), before);
});

desktop('only hiding Projects changes navigation across tabs, sessions and restart', async lab => {
  const w = await lab.open();
  await w.ctl('locale', 'en-US');
  await w.command('New tab');
  await w.wait('two tabs', async () => (await w.state()).tabs.length === 2);
  await w.command('Close tab');
  await w.wait('one tab', async () => (await w.state()).tabs.length === 1);
  await projects(w);
  await w.click('Hide Projects', 'Button');
  await native(w);
  await w.command('New tab');
  await w.wait('a second active tab', async () => (await w.state()).tabs[1]?.active);
  await w.command('Next tab');
  await w.wait('the original tab', async () => (await w.state()).tabs[0].active);
  await native(w);
  const session = state => state.sessions.find(s => s.current).name;
  const first = session(await w.state());
  await w.command('New session');
  await w.wait('a different session', async () => session(await w.state()) !== first);
  await native(w);
  await w.close();
  const restarted = await lab.open();
  await native(restarted);
  await restarted.command('Toggle Projects View');
  await projects(restarted);
});
