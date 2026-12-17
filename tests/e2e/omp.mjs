import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';

// Tern starts programs with the Windows login environment, not the window's.
// Apply the same sandbox to their environment without changing the executable,
// arguments, working directory or Tern's integration with the real OMP process.
export function isolateOmp({ config, env, home, root }, { separateIndex = false } = {}) {
  const agentDir = join(home, '.omp', 'agent');
  const vars = {
    HOME: home, USERPROFILE: home, APPDATA: home, LOCALAPPDATA: home,
    HOMEDRIVE: home.slice(0, 2), HOMEPATH: home.slice(2), NODE_OPTIONS: '',
    TEMP: root, TMP: root, PI_CODING_AGENT_DIR: separateIndex ? join(home, '.omp', 'other agent') : agentDir,
    OMP_DAEMON_DIR: join(home, '.omp', 'run', 'daemon'), OMP_DAEMON_IDLE_GRACE_MS: '1000',
    OMP_DAEMON_RESUME_LEASE_GRACE_MS: '100',
    OMP_PROFILE: '', PI_SKIP_VERSION_CHECK: '1',
    HTTP_PROXY: 'http://127.0.0.1:1', HTTPS_PROXY: 'http://127.0.0.1:1', NO_PROXY: '',
  };
  for (const name of Object.keys(process.env)) {
    if (/key|secret|token|credentials|^auth_|^omp_auth/i.test(name)) vars[name] = '';
  }
  mkdirSync(vars.PI_CODING_AGENT_DIR, { recursive: true });
  writeFileSync(join(vars.PI_CODING_AGENT_DIR, 'config.yml'), `startup:
  checkUpdate: false
models:
  offline: true
mcp:
  shared: false
telemetry:
  otlpExportEnabled: false
`);
  const dir = join(config, 'plugins', 'isolated-home');
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'plugin.toml'), `schema = 1
id = "isolated-home"
name = "Isolated home"
version = "1.0.0"
host = "host.luau"
`);
  writeFileSync(join(dir, 'env.json'), JSON.stringify(vars));
  writeFileSync(join(dir, 'host.luau'), `local vars = tern.json.decode(tern.fs.read(tern.plugin.dir .. "/env.json"))
tern.on("spawn", function(spec)
  for name, value in vars do spec.env[name] = value end
  return spec
end)
tern.fs.write(tern.plugin.dir .. "/ready", "")
`);
  env.PI_CODING_AGENT_DIR = agentDir;
  env.NODE_OPTIONS = '';
  return join(dir, 'ready');
}

// On Windows, loaded native modules and SQLite files stay locked until the
// isolated daemon exits. Wait only; a PID from an old log can be recycled.
export function waitForOmp(home) {
  const logs = join(home, '.omp', 'logs');
  if (!existsSync(logs)) return;
  const ids = readdirSync(logs).map(name => name.match(/^omp\..*\.(\d+)\.log$/)?.[1]).filter(Boolean);
  if (!ids.length) return;
  execFileSync('pwsh.exe', ['-NoProfile', '-NonInteractive', '-Command',
    `Get-Process -Id ${ids.join(',')} -ErrorAction SilentlyContinue | Where-Object ProcessName -eq omp | Wait-Process -Timeout 15; exit 0`,
  ], { cwd: home, windowsHide: true, timeout: 18000 });
}

// OMP represents folders beneath TEMP as -tmp-<relative path components>.
export function transcript(lab, cwd, title, marker, id = randomUUID()) {
  const dir = join(lab.home, '.omp', 'agent', 'sessions', '-tmp-projects-' + basename(cwd));
  mkdirSync(dir, { recursive: true });
  const timestamp = new Date().toISOString();
  const path = join(dir, `${timestamp.replace(/[:.]/g, '-')}_${id}.jsonl`);
  writeFileSync(path, [
    { type: 'session', version: 3, id, cwd, timestamp, title },
    { type: 'message', id: '12345678', parentId: null, timestamp, message: { role: 'user', content: marker, timestamp: Date.now() } },
  ].map(row => JSON.stringify(row)).join('\n') + '\n');
  return { path, id };
}
