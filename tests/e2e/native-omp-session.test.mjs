import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { desktop } from './desktop.mjs';
import { isolateOmp, transcript } from './omp.mjs';

desktop('OMP history tracks same-title conversation switches inside an ordinary terminal', async lab => {
  const ready = isolateOmp(lab);
  const cwd = lab.project('Atlas');
  const first = transcript(lab, cwd, 'Same topic', 'Original conversation');
  const second = transcript(lab, cwd, 'Same topic', 'Next conversation');
  const w = await lab.open({ cwd });
  await w.wait('isolated OMP', () => existsSync(ready));
  await w.ctl('locale', 'en-US');
  await w.command('Add Project…');
  await w.click(/添加当前目录.*Atlas/);
  const pane = (await w.state()).focused.id;
  const row = item => new RegExp(`Same topic.*${item.id}`);

  await w.visible(row(first), 'Button');
  await w.visible(row(second), 'Button');
  await w.ctl('type', JSON.stringify(`omp --resume ${first.id}`));
  await w.ctl('key', 'Enter');
  await w.visible('Original conversation');
  const hidden = async item => !(await w.nodes()).some(n => n.role === 'Button' && row(item).test(n.name));
  await w.wait('the open conversation to leave history', () => hidden(first));
  await w.visible(row(second), 'Button');

  await w.ctl('type', JSON.stringify(`/resume ${second.id}`));
  await w.ctl('key', 'Enter');
  await w.visible('Next conversation');
  await w.visible(row(first), 'Button');
  await w.wait('the new live conversation to leave history', () => hidden(second));
  assert.equal((await w.state()).focused.id, pane);
});
