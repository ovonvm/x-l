import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { basename, join, resolve } from 'node:path';

import { describe, expect, it } from 'vitest';

import { listFiles } from './list-files';

/*
 * Guards the single Simplified Chinese translation set: every key in zh-CN must be
 * referenced somewhere in the frontend or Go sources (dead keys accumulate
 * silently — this test deleted over two hundred of them when it was
 * introduced), and no other locale may be shipped
 * (missing keys would render raw at runtime, so the canonical file is
 * also checked against the translation directory).
 *
 * References are matched as whole dotted tokens, not substrings, so a dead
 * key cannot hide behind a longer live sibling. Dynamically built keys are
 * covered by harvesting the string-literal prefixes that appear next to
 * concatenation or template-literal interpolation; the prefix needs at
 * least one dot but need not end on one, so a literal that stops mid-leaf
 * right before the interpolation still keeps its subtree alive. This file
 * excludes itself from the scan so the prose above cannot whitelist
 * anything.
 */

const repoRoot = resolve(process.cwd(), '..');
const translationDir = join(repoRoot, 'internal', 'web', 'translation');
const selfPath = fileURLToPath(import.meta.url);

function flattenKeys(obj: Record<string, unknown>, prefix = ''): string[] {
  const keys: string[] = [];
  for (const [k, v] of Object.entries(obj)) {
    const key = `${prefix}${k}`;
    if (v !== null && typeof v === 'object') {
      keys.push(...flattenKeys(v as Record<string, unknown>, `${key}.`));
    } else {
      keys.push(key);
    }
  }
  return keys;
}

const skippedDirs = ['node_modules', 'dist', 'generated', '.git', '.local', 'storybook-static'];

function readSources(dir: string, extensions: string[]): string[] {
  return listFiles(dir, { extensions, skipDir: (path) => skippedDirs.includes(basename(path)) })
    .filter((file) => resolve(file) !== selfPath)
    .map((file) => readFileSync(file, 'utf8'));
}

describe('i18n keys', () => {
  const zhCN = JSON.parse(readFileSync(join(translationDir, 'zh-CN.json'), 'utf8'));
  const zhKeys = flattenKeys(zhCN);

  const blob = [
    ...readSources(join(repoRoot, 'frontend', 'src'), ['.ts', '.tsx']),
    ...readSources(join(repoRoot, 'internal'), ['.go']),
  ].join('\n');

  const tokens = new Set(blob.match(/[A-Za-z][A-Za-z0-9_.]*/g) ?? []);

  const prefixes: string[] = [];
  for (const match of blob.matchAll(
    /['"`]([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+\.?)['"`]\s*\+/g,
  )) {
    prefixes.push(match[1]);
  }
  for (const match of blob.matchAll(/[`']([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+\.?)\$\{/g)) {
    prefixes.push(match[1]);
  }

  it('every zh-CN key is referenced by the frontend or Go sources', () => {
    const dead = zhKeys.filter(
      (key) => !tokens.has(key) && !prefixes.some((p) => key.startsWith(p)),
    );
    expect(dead, `dead i18n keys (delete from zh-CN):\n  ${dead.join('\n  ')}`).toEqual(
      [],
    );
  });

  it('every literal t() key is a zh-CN string', () => {
    const leaves = new Set(zhKeys);
    const literalKeys = new Set(
      Array.from(blob.matchAll(/\bt\(\s*(['"`])([\w.-]+)\1\s*[,)]/g), (m) => m[2]),
    );
    const unresolved = [...literalKeys].filter((key) => !leaves.has(key));
    expect(
      unresolved,
      `t() keys that are not a zh-CN string (a missing key renders raw, a group renders "key '…' returned an object instead of string."):\n  ${unresolved.join('\n  ')}`,
    ).toEqual([]);
  });

  it('ships only the zh-CN translation', () => {
    const locales = readdirSync(translationDir).filter((file) => file.endsWith('.json'));
    expect(locales).toEqual(['zh-CN.json']);
  });

  it('every {placeholder} is a name i18next can fill, not text it would print raw', () => {
    const raw = readdirSync(translationDir)
      .filter((file) => file.endsWith('.json'))
      .flatMap((file) =>
        Array.from(
          readFileSync(join(translationDir, file), 'utf8').matchAll(/(?<!\{)\{([^{}\n]*)\}(?!\})/g),
          (m) => m[1],
        )
          .filter((name) => !/^\w+$/.test(name))
          .map((name) => `${file}: {${name}}`),
      );
    expect(raw).toEqual([]);
  });
});
