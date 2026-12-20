import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, sep } from 'node:path';
import { desktop } from './desktop.mjs';

async function submit(w, text) {
  await w.visible(/./, 'TextInput');
  await w.ctl('key', 'Ctrl+a');
  await w.ctl('type', JSON.stringify(text));
  await w.ctl('key', 'Enter');
}

async function manual(w, path) {
  await w.command('Add Project');
  await w.click(/手动输入路径/);
  await submit(w, path);
}

async function rename(w, project, name) {
  await w.click(project, 'Button', 'right');
  await w.click('Rename', 'MenuItem');
  await submit(w, name);
}

desktop('same-name directories require distinct, nonblank project names', async lab => {
  const other = lab.project('Second copy/ATLAS');
  const w = await lab.open();
  await w.click('Add a project folder', 'Button');
  await w.click(/添加当前目录.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  await manual(w, other);
  await w.visible('Project name already in use');
  assert.ok(!(await w.nodes()).some(n => n.name === 'Collapse ATLAS'));

  await rename(w, 'Current project: Atlas', '  Client  ');
  await w.visible('Current project: Client', 'Button');
  await manual(w, other);
  await w.visible('ATLAS', 'Button');
  await rename(w, 'ATLAS', '   ');
  await w.visible('Project name required');
  await rename(w, 'ATLAS', '  CLIENT ');
  await w.visible(/Client — .*Atlas/);
  await w.visible('ATLAS', 'Button');
});

const store = lab => join(lab.config, 'plugin-data', 'tern-workspaces', 'kv.json');

desktop('legacy duplicate names do not displace existing names or folders after reopening', async lab => {
  const projects = ['app', ' APP ', 'app (2)'].map((name, i) => {
    const cwd = lab.project(`source-${i}`);
    return { id: `legacy-${i}`, name, cwd, key: cwd.replaceAll(sep, '/').toLowerCase(), session_name: '' };
  });
  mkdirSync(dirname(store(lab)), { recursive: true });
  writeFileSync(store(lab), JSON.stringify({ 'registry:v1': { projects } }));
  const w = await lab.open();
  await w.visible('app', 'Button');
  await w.visible('app (2)', 'Button');
  await w.visible('APP (3)', 'Button');
  await w.click('Collapse APP (3)', 'Button');
  await w.visible('Expand APP (3)', 'Button');
  await w.click('Refresh projects', 'Button');
  await w.visible('Expand APP (3)', 'Button');
  await w.close();

  const reopened = await lab.open();
  await reopened.click('Expand APP (3)', 'Button');
  await reopened.visible('Collapse APP (3)', 'Button');
  await reopened.click('APP (3)', 'Button');
  await reopened.wait('the original project directory', async () => (await reopened.state()).focused.cwd === projects[1].cwd);
});

async function addFromFiles(w, folder) {
  const { x, y } = await w.visible(folder, 'Button');
  await w.ctl('move', x, y);
  await w.click('Add current folder as project', 'Button');
}

desktop('Files registers its root only; removing the project preserves all work', async lab => {
  const cwd = lab.project('Primary');
  const file = join(cwd, 'draft.txt');
  writeFileSync(file, 'in progress');
  const dir = join(lab.home, '.omp', 'agent', 'sessions', 'primary');
  mkdirSync(dir);
  const history = join(dir, 'note.jsonl');
  const note = JSON.stringify({ type: 'session', id: 'note', title: 'Draft notes', cwd }) + '\n';
  writeFileSync(history, note);
  const w = await lab.open();
  await w.click('Hide Projects', 'Button');
  await w.visible(/./, 'SearchInput');
  await w.ctl('files', 'show');
  await w.ctl('files', 'root', JSON.stringify(cwd));
  await addFromFiles(w, 'Primary');
  await w.visible('Collapse Primary', 'Button');
  await w.visible('Draft notes', 'Button');
  await rename(w, 'Primary', 'First');
  await w.click('Collapse First', 'Button');
  await w.visible('Expand First', 'Button');
  await addFromFiles(w, 'Primary');
  await w.click('Refresh projects', 'Button');
  await w.visible('Expand First', 'Button');
  assert.deepEqual((await w.nodes()).filter(n => n.name.startsWith('New in ')).map(n => n.name), ['New in First']);

  await w.click('First', 'Button');
  await w.visible('Current project: First', 'Button');
  const before = await w.state();
  assert.equal(before.focused.cwd, cwd);
  await w.click('Current project: First', 'Button', 'right');
  await w.click('Remove', 'MenuItem');
  await w.visible('No projects yet');
  const after = await w.state();
  assert.deepEqual(after.sessions, before.sessions);
  assert.equal(after.focused.cwd, cwd);
  assert.equal(readFileSync(file, 'utf8'), 'in progress');
  assert.equal(readFileSync(history, 'utf8'), note);
});

desktop('project storage errors preserve registration and permit retry', async lab => {
  const w = await lab.open();
  await w.click('Add project', 'Button');
  await w.click(/添加当前目录.*Atlas/);
  await w.visible('Current project: Atlas', 'Button');
  const file = store(lab);
  const saved = readFileSync(file, 'utf8');
  const damaged = JSON.stringify({ 'registry:v1': { projects: 'unreadable' } });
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

desktop('cancel leaves the registry empty; a recent OMP folder reveals its history', async lab => {
  const cwd = lab.project('Recent');
  const dir = join(lab.home, '.omp', 'agent', 'sessions', 'recent');
  mkdirSync(dir);
  writeFileSync(join(dir, 'idea.jsonl'), JSON.stringify({ type: 'session', id: 'idea', title: 'Research idea', cwd }) + '\n');
  const w = await lab.open();
  await w.click('Add project', 'Button');
  await w.visible(/Browse on Windows host/);
  await w.click(/手动输入路径/);
  await w.visible(/./, 'TextInput');
  await w.ctl('key', 'Escape');
  await w.visible('No projects yet');
  await manual(w, '    ');
  await w.visible('Project name required');
  await w.visible('No projects yet');
  await w.click('Hide Projects', 'Button');
  await w.visible(/./, 'SearchInput');
  await w.command('Add Project');
  await w.click(/Recent.*omp/i);
  await w.visible('Collapse Recent', 'Button');
  await w.visible('Research idea', 'Button');
  await w.click('Recent', 'Button');
  await w.wait('the registered OMP folder', async () => (await w.state()).focused.cwd === cwd);
});

// The Windows folder dialog belongs to pwsh, outside Tern's control endpoint.
// Invoke its real Select Folder button through MSAA, never global keyboard input.
function acceptFolder(w) {
  const script = `using namespace System.Windows.Automation
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -Name Dialog -Namespace Native -MemberDefinition '
      [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hwnd, int id);
      [DllImport("oleacc.dll")] public static extern int AccessibleObjectFromWindow(
        IntPtr hwnd, uint id, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out object accessible);'
    $deadline = [datetime]::UtcNow.AddSeconds(8)
    try {
      do {
        $picker = Get-CimInstance Win32_Process -Filter "ParentProcessId = ${w.child.pid} AND Name = 'pwsh.exe'" |
          Where-Object CommandLine -like '*FolderBrowserDialog*'
        if ($picker) {
          $owned = [PropertyCondition]::new([AutomationElement]::ProcessIdProperty, [int]$picker.ProcessId)
          $dialog = [AutomationElement]::RootElement.FindAll('Children', $owned) |
            Where-Object { $_.Current.Name -eq 'Select a project folder' }
        }
      } until ($dialog -or [datetime]::UtcNow -gt $deadline)
      if (!$dialog) { throw 'No folder picker for the test window' }
      $handle = [Native.Dialog]::GetDlgItem($dialog.Current.NativeWindowHandle, 1)
      $iid = [guid]'618736E0-3C3D-11CF-810C-00AA00389B71'
      $button = $null
      [Native.Dialog]::AccessibleObjectFromWindow($handle, 4294967292, [ref]$iid, [ref]$button)
      $button.accDoDefaultAction(0)
    } catch {
      if ($picker) { Stop-Process -Id $picker.ProcessId }
      throw
    }`;
  execFileSync('pwsh', ['-NoProfile', '-NonInteractive', '-Command', script], { ...w.options, timeout: 15000 });
}

desktop('Windows folder picker reconnects an unbound directory without losing its name', async lab => {
  const cwd = lab.project("Client's app");
  const project = { id: 'client', name: 'Client', cwd, key: cwd.replaceAll(sep, '/').toLowerCase(), session_name: '' };
  mkdirSync(dirname(store(lab)), { recursive: true });
  writeFileSync(store(lab), JSON.stringify({ 'registry:v1': { projects: [project] } }));
  const w = await lab.open({ cwd });
  await w.visible('Client', 'Button');
  const before = await w.state();
  await w.click('Add project', 'Button');
  await w.click(/Browse on Windows host/);
  acceptFolder(w);
  await w.click('Current project: Client', 'Button');
  assert.deepEqual((await w.state()).sessions, before.sessions);
});
