import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempDisposableSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Tern 1.0.2 uses the system temp directory for plugins load on Windows.
// Give each invocation its own registry and keep the scanner away from real OMP history.
using scratch = mkdtempDisposableSync(join(tmpdir(), 'tern-project-space-'));
const home = scratch.path;
mkdirSync(join(home, '.omp', 'agent', 'sessions'), { recursive: true });
const result = spawnSync('tern', ['plugin', 'test', '.', ...process.argv.slice(2)], {
  stdio: 'inherit',
  env: { ...process.env, TEMP: home, TMP: home, HOME: home, USERPROFILE: home },
});
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
