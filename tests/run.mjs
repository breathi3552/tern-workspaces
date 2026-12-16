// npm install --no-save --package-lock=false luau-web@1.5.1; node tests/run.mjs
import {LuauState} from 'luau-web';
import {readFileSync as read} from 'node:fs';
const state = await LuauState.createAsync();
try {
  const host = read('tests/host.luau','utf8');
  const plugin = read('window.luau','utf8');
  for (const scenario of ['restart','workspaces','sidebar']) {
    const test = read(`tests/${scenario}.luau`,'utf8');
    await state.loadstring(`${host}\ndo\n${plugin}\nend\n${test}`, scenario, true)();
  }
  console.log('workspace scenarios passed');
} finally { state.destroy(); }
