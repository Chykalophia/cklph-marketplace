// The design-md skill's commands run in the user's project, which can hold planted npm packages.
//
//   node --test plugins/cklph-figma/tests/*.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

test('design-md never runs npx in the project directory', () => {
  const lines = fs.readFileSync(new URL('../skills/design-md/SKILL.md', import.meta.url), 'utf8').split('\n').filter((l) => /npx [^`]*@\d/.test(l));
  assert.equal(lines.length, 2);
  for (const l of lines) assert.match(l, /^\(cd "\$\(mktemp -d\)" && /);
});
