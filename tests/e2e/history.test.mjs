import assert from 'node:assert/strict';
import { existsSync, renameSync } from 'node:fs';
import { join } from 'node:path';
import { desktop } from './desktop.mjs';
import { isolateOmp, transcript } from './omp.mjs';

desktop('an in-place OMP switch releases only the previous conversation for resume', async lab => {
  const ready = isolateOmp(lab);
  const cwd = lab.project('Atlas');
  const a = transcript(lab, cwd, 'Same topic', 'Before the switch');
  const b = transcript(lab, cwd, 'Same topic', 'After the switch');
  const c = transcript(lab, cwd, 'Same topic', 'Third conversation');
  // Imported filenames are not authoritative: this file names the *other* UUID.
  renameSync(b.path, join(b.path, '..', `imported_${a.id}.jsonl`));
  const w = await lab.open({ cwd });
  await w.wait('the OMP sandbox', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  const shell = (await w.state()).focused.id;
  const row = item => new RegExp(`Same topic.*${item.id}`);
  await w.click(row(a), 'Button');
  await w.wait('the first conversation', async () =>
    (await w.nodes()).some(n => n.name === 'Before the switch'), 12000);
  const pane = (await w.state()).focused.id;
  await w.visible(row(b), 'Button');
  await w.click('Hide Projects', 'Button');
  await w.ctl('type', JSON.stringify(`/resume ${b.id}`));
  await w.ctl('key', 'Enter');
  await w.wait('the second conversation in the same Agent', async () =>
    (await w.nodes()).some(n => n.name === 'After the switch'), 12000);
  const switched = await w.state();
  assert.equal(switched.focused.id, pane);
  assert.equal(switched.focused.cwd, cwd);
  assert.ok(switched.panes.some(p => p.id === shell));
  await w.command('Toggle Projects View');
  await w.visible(row(a), 'Button');
  assert.ok(!(await w.nodes()).some(n => n.role === 'Button' && row(b).test(n.name)));
  await w.command('Open OMP History');
  await w.visible(row(a), 'ListBoxOption');
  await w.visible(row(c), 'ListBoxOption');
  assert.equal((await w.state()).picker.rows, 2);
  await w.ctl('key', 'Escape');
  // These two switches have identical titles, so Tern emits no title event.
  // While the tree is visible they must not require a manual refresh either.
  for (const [target, marker, released] of [
    [c, 'Third conversation', b], [b, 'After the switch', c],
  ]) {
    await w.ctl('type', JSON.stringify(`/resume ${target.id}`));
    await w.ctl('key', 'Enter');
    await w.visible(marker);
    await w.visible(row(released), 'Button');
    assert.ok(!(await w.nodes()).some(n => n.role === 'Button' && row(target).test(n.name)));
  }
  await w.click(row(a), 'Button');
  await w.wait('the previous conversation reopened beside the current one', async () => {
    const nodes = await w.nodes();
    return ['Before the switch', 'After the switch'].every(text => nodes.some(n => n.name === text));
  }, 12000);
  const reopened = await w.state();
  assert.notEqual(reopened.focused.id, pane);
  assert.equal(reopened.focused.cwd, cwd);
  assert.ok(reopened.panes.some(p => p.id === pane));
  assert.ok(reopened.panes.some(p => p.id === shell));
  await w.command('Close block');
  await w.visible(row(a), 'Button');
  await w.command('Close block');
  await w.visible(row(b), 'Button');

  // An ordinary shell has no Agent launch command to identify /resume switches.
  assert.equal((await w.state()).focused.id, shell);
  await w.ctl('type', JSON.stringify(`omp --resume ${a.id}`));
  await w.ctl('key', 'Enter');
  await w.visible('Before the switch');
  const hidden = async item => !(await w.nodes()).some(n => n.role === 'Button' && row(item).test(n.name));
  await w.wait('shell conversation removed from history', () => hidden(a));
  await w.visible(row(c), 'Button');
  await w.ctl('type', JSON.stringify(`/resume ${c.id}`));
  await w.ctl('key', 'Enter');
  await w.visible('Third conversation');
  await w.visible(row(a), 'Button');
  await w.wait('switched shell conversation removed from history', () => hidden(c));
  assert.equal((await w.state()).focused.id, shell);
});
