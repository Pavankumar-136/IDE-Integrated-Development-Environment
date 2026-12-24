import test from 'node:test';
import assert from 'node:assert/strict';
import { parseRules, ignored } from '../src/cli.ts';

test('ignore rules support directory and negation patterns', () => {
  const rules = parseRules('*.log\n!keep.log\ncache/\n');
  assert.equal(ignored('a.log', false, rules), true);
  assert.equal(ignored('keep.log', false, rules), false);
  assert.equal(ignored('cache', true, rules), true);
});
test('nested rules apply within their directory', () => {
  const rules = parseRules('*.tmp', 'src');
  assert.equal(ignored('src/a.tmp', false, rules), true);
  assert.equal(ignored('other/a.tmp', false, rules), false);
});

