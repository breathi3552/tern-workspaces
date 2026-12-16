// A long-lived local Agent: validate JSON uploads as they arrive in this project.
import { once } from 'node:events';
import { existsSync, readFileSync, watch } from 'node:fs';

const { name, approval } = JSON.parse(readFileSync('upload.json', 'utf8'));
const status = state => process.stdout.write(`\x1b]7501;state=${state}\x07`);
async function received(file) {
  const uploads = watch('.');
  try {
    while (!existsSync(file)) await once(uploads, 'change');
  } finally {
    uploads.close();
  }
}

console.log(`Validating ${name}`);
if (approval) {
  status('blocked:kind=permission');
  await received(`${name}.approved`);
}
for (let batch = 1; ; batch++) {
  if (batch > 1) await received(`${name}.${batch}.start`);
  console.log(`Validating ${name} batch ${batch}`);
  status('working');
  const file = `${name}.${batch}.json`;
  await received(file);
  try {
    const data = JSON.parse(readFileSync(file, 'utf8'));
    console.log(`Validated ${Object.keys(data).length} entries`);
    status('done');
  } catch (error) {
    console.error(error.message);
    status('error');
  }
}
