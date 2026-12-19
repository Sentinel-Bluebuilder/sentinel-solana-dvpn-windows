import { describe, it, expect } from 'vitest';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { elevatedArgLine, longTempDir } from '../../../src/main/system/elevate';

// A short 8.3 temp path (C:\\Users\\JOHNSM~1\\...) made every administrator step refuse its result file.
describe.runIf(process.platform === 'win32')('elevated result file with a short 8.3 temp folder', () => {
  it('uses the long name', (ctx) => {
    const base = fs.realpathSync.native(os.tmpdir());
    const dir = fs.mkdtempSync(path.join(base, 'long folder name '));
    try {
      const short = spawnSync('cmd.exe', ['/d', '/c', `for %I in ("${dir}") do @echo %~sI`], { windowsVerbatimArguments: true, encoding: 'utf8' }).stdout.trim();
      if (!short.includes('~')) { ctx.skip(); return; } // 8.3 names are off on this drive
      expect(() => elevatedArgLine('C:\\a.ps1', { Result: path.join(short, 'r.json') })).toThrow(/unsafe argument/);
      expect(longTempDir(short)).toBe(dir);
      expect(elevatedArgLine('C:\\a.ps1', { Result: path.join(longTempDir(short), 'r.json') })).toContain('r.json');
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
  it('a folder that does not exist is returned as given', () => {
    expect(longTempDir('C:\\no\\such~1')).toBe('C:\\no\\such~1');
  });
});
