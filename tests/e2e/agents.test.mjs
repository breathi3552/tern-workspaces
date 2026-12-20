import assert from 'node:assert/strict';
import { copyFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { desktop } from './desktop.mjs';

desktop('Projects tracks concurrent Agent turns independently of their live processes', async lab => {
  const cwd = lab.project('Atlas');
  copyFileSync(join(import.meta.dirname, 'validate.mjs'), join(cwd, 'validate.mjs'));
  const command = 'node ./validate.mjs';
  const w = await lab.open({ cwd, settings: { agent_command: command, confirm_close: 'never' } });
  await w.ctl('prefs', 'agents');
  await w.wait('custom Agent command', async () =>
    (await w.nodes()).some(n => n.role === 'TextInput' && n.value === command));
  await w.ctl('prefs', 'close');
  const output = text => w.wait(text, async () =>
    (await w.nodes()).some(n => n.role === 'MultilineTextInput' && n.value?.includes(text)));
  async function newTab() {
    await w.ctl('palette', 'New tab');
    await w.click(/新建标签页|New tab/i, 'ListBoxOption');
  }
  // Configure native Agent blocks before binding this Tern Session to a project.
  for (const name of ['orders', 'stock']) {
    writeFileSync(join(cwd, 'upload.json'), JSON.stringify({ name, approval: name === 'stock' }));
    await w.ctl('palette', 'New agent block');
    await w.click(/新建智能体块|New agent block/i, 'ListBoxOption');
    await output(`Validating ${name}`);
    await newTab();
  }
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  // Read stdin without an interactive REPL or any Agent status reporting.
  await w.ctl('type', '"node -"');
  await w.ctl('key', 'Enter');
  await w.visible(/Terminal.*Tab 3.*Running.*Focused/, 'Button');
  await w.visible(/Agent.*Tab 2.*Waiting$/, 'Button');
  await w.visible('1 waiting', 'Label');
  await w.visible('1 running', 'Label');
  const running = /Agent.*Tab 1.*Running (\d+)s/;
  const seconds = (await w.visible(running, 'Button')).name.match(running)[1];
  await w.wait('the running Agent’s elapsed time to advance', async () =>
    (await w.nodes()).some(n => n.role === 'Button' && Number(n.name.match(running)?.[1]) > Number(seconds)));
  assert.ok((await w.nodes()).some(n => n.role === 'Button' && /Terminal.*Tab 3.*Focused/.test(n.name)));
  // Keep the tree taller than Tern's minimum window for the live scroll check.
  for (let tab = 4; tab <= 6; tab++) {
    await newTab();
    await w.visible(new RegExp(`Terminal.*Tab ${tab}.*Focused`), 'Button');
  }

  function deliver(file, data = '') {
    const staging = join(cwd, 'upload.part');
    writeFileSync(staging, data);
    renameSync(staging, join(cwd, file));
  }
  deliver('stock.approved');
  await w.visible('2 running', 'Label');
  deliver('orders.1.json', '{"order": 7}');
  deliver('stock.1.json', '{');
  await w.visible('1 done', 'Label');
  await w.visible('1 failed', 'Label');
  await w.visible('2 unread', 'Label');
  await w.visible(/Agent.*Tab 2.*Failed · Unread$/, 'Button');
  await w.click(/Agent.*Tab 1.*Done · Unread$/, 'Button');
  await output('Validated 1 entries');
  await w.visible(/Agent.*Tab 1.*Done · Focused$/, 'Button');
  assert.equal((await w.state()).focused.exited, null);
  await w.visible('1 unread', 'Label');
  await w.click(/Agent.*Tab 2.*Failed · Unread$/, 'Button');
  await w.visible(/Agent.*Tab 2.*Failed · Focused$/, 'Button');
  assert.equal((await w.state()).focused.exited, null);
  assert.ok(!(await w.nodes()).some(n => /unread/i.test(n.name)));

  const stock = (await w.state()).focused.id;
  await w.click('Collapse Atlas', 'Button');
  await w.click('Hide Projects', 'Button');
  await w.visible(/./, 'SearchInput');
  deliver('stock.2.start');
  await output('Validating stock batch 2');
  await w.command('Toggle Projects View');
  await w.visible('1 running', 'Label');
  await w.click('Expand Atlas', 'Button');
  await w.visible(/Agent.*Tab 2.*Running .*Focused$/, 'Button');
  const { viewport } = await w.state();
  await w.ctl('resize', 800, 440);
  const bottom = /Terminal.*Tab 6/;
  await w.wait('a viewport shorter than the project', async () =>
    !(await w.nodes()).some(n => bottom.test(n.name)));
  const first = await w.visible(/Terminal.*Tab 1/, 'Button');
  await w.ctl('move', first.x, first.y);
  await w.ctl('wheel', 0, 500);
  await w.visible(bottom, 'Button');
  const turn = /Agent.*Tab 2.*Running .*Focused$/;
  const initial = await w.visible(turn, 'Button');
  await w.wait('the new turn to advance while scrolled', async () =>
    (await w.nodes()).some(n => turn.test(n.name) && n.name !== initial.name));
  assert.ok((await w.nodes()).some(n => bottom.test(n.name)));
  assert.equal((await w.state()).focused.id, stock);
  await w.ctl('resize', ...viewport);
  await w.click('Hide Projects', 'Button');
  await w.visible(/./, 'SearchInput');
  deliver('stock.2.json', '{"a":1,"b":2}');
  await output('Validated 2 entries');
  await w.command('Toggle Projects View');
  await w.visible('2 done', 'Label');
  await w.visible(/Agent.*Tab 2.*Done · Focused$/, 'Button');
  assert.equal((await w.state()).focused.id, stock);
  assert.ok(!(await w.nodes()).some(n => /unread/i.test(n.name)));
});
