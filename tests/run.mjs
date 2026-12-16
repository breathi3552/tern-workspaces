// npm install --no-save --package-lock=false luau-web@1.5.1; node tests/run.mjs
import {LuauState} from 'luau-web';
import {readFileSync as read} from 'node:fs';
const state = await LuauState.createAsync();
try {
  const source = ['tests/host.luau','window.luau','tests/workspaces.luau'].map(path=>read(path,'utf8'));
  await state.loadstring(`${source[0]}\ndo\n${source[1]}\nend\n${source[2]}`, 'workspaces', true)();
  console.log('workspace scenarios passed');
} finally { state.destroy(); }
