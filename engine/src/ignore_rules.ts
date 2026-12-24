import ignore from '../vendor/ignore.cjs';

export type Rule = { base: string; matcher: ReturnType<typeof ignore> };
type Hit = { path: string; relative: string; line: number; preview: string };

export function parseRules(text: string, base = ''): Rule[] {
  return [{ base, matcher:ignore().add(text) }];
}
export function ignored(relative: string, directory: boolean, rules: Rule[]): boolean {
  const name = relative.replaceAll('\\', '/');
  let result = false;
  for (const rule of rules) {
    if (rule.base && !name.startsWith(rule.base + '/')) continue;
    const local = rule.base ? name.slice(rule.base.length + 1) : name;
    const match = rule.matcher.test(local + (directory ? '/' : ''));
    if (match.ignored) result = true;
    else if (match.unignored) result = false;
  }
  return result;
}

