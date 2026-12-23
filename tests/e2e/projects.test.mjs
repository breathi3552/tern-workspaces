import assert from 'node:assert/strict';
import { chmodSync, readFileSync, writeFileSync } from 'node:fs';
import { desktop } from './desktop.mjs';

async function submit(w, text) {
  await w.visible(/./, 'TextInput');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(text));
  await w.ctl('key', 'Enter');
}

async function rename(w, project, name) {
  await w.click(project, 'Button', 'right');
  await w.click('Rename project', 'MenuItem');
  await submit(w, name);
}

desktop('registry failures preserve projects across hide and restart and permit retry', async lab => {
  lab.seedProjects([]);
  let w = await lab.open();
  await w.visible('No projects yet');
  chmodSync(lab.storage, 0o444);
  try {
    await w.click('Add project', 'Button');
    await w.click(/Add current folder.*Atlas/);
    await w.visible('Could not save projects');
    await w.visible('No projects yet');
  } finally {
    chmodSync(lab.storage, 0o600);
  }
  await w.click('Hide Projects', 'Button');
  await w.visible(/./, 'SearchInput');
  await w.close();
  w = await lab.open();
  await w.command('Toggle Projects View');
  await w.visible('No projects yet');
  await w.click('Add project', 'Button');
  await w.click(/Add current folder.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');

  const file = lab.storage;
  const saved = readFileSync(file, 'utf8');
  const damaged = JSON.stringify({ 'project-registry': { projects: 'unreadable' } });
  writeFileSync(file, damaged);
  await w.click('Collapse Atlas', 'Button');
  await w.visible('Could not read projects');
  // Repeated reads of the same damaged file must not obscure the next failure.
  await w.click('Refresh projects', 'Button');
  assert.equal(readFileSync(file, 'utf8'), damaged);
  await w.visible('Collapse Atlas', 'Button');

  writeFileSync(file, saved);
  chmodSync(file, 0o444);
  try {
    await rename(w, 'Current project: Atlas', 'Not saved');
    await w.visible('Could not save projects');
    await w.visible('Current project: Atlas', 'Button');
    assert.equal(readFileSync(file, 'utf8'), saved);
  } finally {
    chmodSync(file, 0o600);
  }
  await rename(w, 'Current project: Atlas', 'Recovered');
  await w.visible('Current project: Recovered', 'Button');
  await w.close();
  await (await lab.open()).visible('Collapse Recovered', 'Button');
});
