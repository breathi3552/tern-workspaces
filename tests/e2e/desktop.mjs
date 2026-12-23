import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { connect } from 'node:net';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { setTimeout as delay } from 'node:timers/promises';
import { promisify } from 'node:util';
import { waitForOmp } from './omp.mjs';

const exec = promisify(execFile);
const plugin = resolve(import.meta.dirname, '../..');
const pluginId = 'tern-project-space';

async function listening(pipe) {
  const socket = connect(pipe);
  try {
    await once(socket, 'connect');
    return true;
  } catch (error) {
    if (error.code === 'ENOENT') return false;
    throw error;
  } finally {
    socket.destroy();
  }
}

// Read the endpoint announced by this process, never Tern's default socket.
async function endpoint(child) {
  const output = createInterface({ input: child.stdout });
  try {
    for await (const line of output) {
      if (line.startsWith('{"control":')) return String(JSON.parse(line).control.port);
    }
    throw new Error('Tern exited before announcing a window');
  } finally {
    output.close();
  }
}

function matches(node, name, role) {
  return (!role || node.role === role) && (name instanceof RegExp ? name.test(node.name) : node.name === name);
}

class DesktopWindow {
  constructor(child, port, options) {
    this.child = child;
    this.port = port;
    this.options = options;
  }

  async ctl(...args) {
    const { stdout } = await exec('tern', ['ctl', '--control', this.port, ...args.map(String)], this.options);
    const result = JSON.parse(stdout);
    assert.ok(result.ok, `${args.join(' ')}: ${stdout}`);
    return result;
  }

  state() { return this.ctl('state'); }

  async nodes() {
    const tree = await this.ctl('a11y');
    const [, , width, height] = tree.bounds;
    const nodes = [];
    function visit(node) {
      const [left, top, w, h] = node.bounds || [];
      const x = left + w / 2, y = top + h / 2;
      const name = node.name || node.value;
      if (name && w > 0 && h > 0 && x >= 0 && x < width && y >= 0 && y < height) {
        nodes.push({ name, role: node.role, states: node.states, value: node.value, x, y });
      }
      node.children?.forEach(visit);
    }
    tree.children?.forEach(visit);
    return nodes;
  }

  async wait(label, observe, timeout = 5000) {
    const end = performance.now() + timeout;
    do {
      const result = await observe();
      if (result) return result;
      // Yield between observations, including synchronous filesystem probes.
      await delay(16);
    } while (performance.now() < end);
    assert.fail(`Window did not show ${label}`);
  }

  visible(name, role) {
    return this.wait(`${role || 'text'} ${name}`, async () => (await this.nodes()).find(n => matches(n, name, role)));
  }

  async click(name, role, button = 'left') {
    const { x, y } = await this.visible(name, role);
    await this.ctl('click', x, y, ...(button === 'left' ? [] : [button]));
  }

  async command(query) {
    await this.ctl('palette', query);
    await this.click(new RegExp(RegExp.escape(query), 'i'), 'ListBoxOption');
  }

  async close() {
    if (this.child.exitCode !== null || this.child.signalCode !== null) return;
    const exited = once(this.child, 'exit');
    try {
      await this.ctl('quit');
    } finally {
      const deadline = setTimeout(() => this.child.kill(), 3000);
      await exited;
      clearTimeout(deadline);
    }
  }
}

export function desktop(name, run) {
  test(name, async () => {
    assert.equal(process.platform, 'win32', 'UNVERIFIED: requires an interactive Windows desktop with Tern 1.0.2');
    const root = mkdtempSync(join(tmpdir(), 'tern-e2e-'));
    const config = join(root, 'config'), home = join(root, 'home');
    const data = join(config, 'plugin-data', pluginId);
    const storage = join(data, 'kv.json');
    function seedProjects(projects) {
      mkdirSync(data, { recursive: true });
      writeFileSync(storage, JSON.stringify({ 'project-registry': { projects } }));
    }
    const socket = `\\\\.\\pipe\\${basename(root)}`;
    const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^(TERN_|OMP_|PI_|HOME$|USERPROFILE$|TMP$|TEMP$)/i.test(key)));
    Object.assign(env, {
      TERN_CONFIG_DIR: config, TERN_DAEMON_SOCKET: socket,
      STENCIL_LOG_DIR: join(root, 'logs'), HOME: home, USERPROFILE: home,
      TEMP: root, TMP: root,
    });
    const options = { cwd: root, env, windowsHide: true, timeout: 8000, maxBuffer: 8 * 1024 * 1024 };
    const windows = [];
    let launched = false;
    let daemon;
    async function stopDaemon() {
      const stop = exec('tern', ['daemon', 'stop', '--socket', socket], options);
      if (daemon) {
        const [, exit] = await Promise.all([stop, once(daemon, 'exit', { signal: AbortSignal.timeout(8000) })]);
        assert.deepEqual(exit, [0, null], 'the isolated daemon must exit normally');
        assert.equal(await listening(socket), false, 'the daemon pipe must go offline');
        daemon = undefined;
      } else {
        await stop;
      }
      launched = false;
    }
    async function restart(old, beforeStart) {
      assert.ok(windows.includes(old) && daemon && daemon.exitCode === null);
      await old.close();
      await stopDaemon();
      beforeStart?.();
      return open({ ownDaemon: true, restore: true });
    }
    function project(name) {
      const path = join(root, 'projects', name);
      mkdirSync(path, { recursive: true });
      return path;
    }
    async function open({ cwd = project('Atlas'), settings, ownDaemon, restore } = {}) {
      if (settings) writeFileSync(join(config, 'settings.json'), JSON.stringify({ tabs: 'Vertical', ...settings }));
      // Cold-restore cases own the actual daemon process, not just its window.
      if (ownDaemon) {
        assert.equal(await listening(socket), false);
        daemon = spawn('tern.exe', ['daemon', '--socket', socket], { env, cwd: root, stdio: ['ignore', 'ignore', 'inherit'], windowsHide: true });
        await once(daemon, 'spawn');
        launched = true;
        const end = performance.now() + 5000;
        while (!(await listening(socket))) {
          assert.ok(daemon.exitCode === null && performance.now() < end, 'the isolated daemon must start');
          await delay(20);
        }
      }
      // A positional directory adds a new tab even when Tern restored the original tabs.
      const args = ['--control', '0', ...(restore ? ['--dir', cwd] : [cwd])];
      const child = spawn('tern.exe', args, { env, cwd: root, stdio: ['ignore', 'pipe', 'inherit'] });
      const timer = setTimeout(() => child.kill(), 10000);
      try {
        await once(child, 'spawn');
        launched = true;
        const port = await endpoint(child);
        const window = new DesktopWindow(child, port, options);
        windows.push(window);
        await window.wait('the initial tab', async () => (await window.state()).tabs.length);
        return window;
      } catch (error) {
        child.kill();
        throw new Error('UNVERIFIED: could not open a controlled Tern desktop window', { cause: error });
      } finally {
        clearTimeout(timer);
      }
    }
    try {
      mkdirSync(join(home, '.omp', 'agent', 'sessions'), { recursive: true });
      mkdirSync(join(config, 'plugins'), { recursive: true });
      writeFileSync(join(config, 'plugins', `${pluginId}.path`), plugin);
      writeFileSync(join(config, 'settings.json'), '{"tabs":"Vertical"}');
      await run({ root, config, home, env, project, open, restart, storage, seedProjects });
    } catch (error) {
      const evidence = mkdtempSync(join(tmpdir(), 'tern-evidence-'));
      console.error(`Desktop scenario failed; evidence: ${evidence}`);
      for (const [i, w] of windows.entries()) {
        if (w.child.exitCode !== null || w.child.signalCode !== null) continue;
        try {
          writeFileSync(join(evidence, `${i}.json`), JSON.stringify({ state: await w.state(), nodes: await w.nodes() }, null, 2));
        } catch (capture) { console.error(capture); }
        try {
          const { png } = await w.ctl('shot', `window-${i}`);
          renameSync(resolve(root, png), join(evidence, `${i}.png`));
        } catch (capture) { console.error(capture); }
      }
      throw error;
    } finally {
      for (const w of windows) await w.close().catch(console.error);
      try {
        if (launched) await stopDaemon();
      } finally {
        waitForOmp(home);
        rmSync(root, { recursive: true, force: true, maxRetries: 5 });
      }
    }
  });
}
