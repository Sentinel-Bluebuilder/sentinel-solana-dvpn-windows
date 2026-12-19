// ─── The administrator steps' result file ───
// It sits in the user's temp folder and is written with administrator rights, so a file or link planted under that
// name must be refused, never written through.
import { afterEach, describe, expect, it } from 'vitest';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const DIR = path.join(process.cwd(), 'resources', 'scripts');
const SCRIPTS = fs.readdirSync(DIR).filter((f) => f.endsWith('.ps1'));
const read = (f: string): string => fs.readFileSync(path.join(DIR, f), 'utf8');
const tmp: string[] = [];
afterEach(() => { for (const d of tmp.splice(0)) fs.rmSync(d, { recursive: true, force: true }); });

/** Runs only the script's own Write-Result, in a scratch folder. */
function writeResult(script: string, file: string): number {
  const fn = /function Write-Result[\s\S]*?\r?\n\}/.exec(read(script))?.[0];
  if (!fn) throw new Error(`no Write-Result in ${script}`);
  const ps = path.join(path.dirname(file), 'run.ps1');
  fs.writeFileSync(ps, `param([string]$Result)\n$ErrorActionPreference = 'Stop'\n${fn}\nWrite-Result 'ok' 'done'\n`);
  try {
    execFileSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps, '-Result', file], { stdio: 'pipe', timeout: 60_000 });
    return 0;
  } catch (err) {
    return (err as { status?: number }).status ?? -1;
  }
}

describe('administrator step result file', () => {
  it('every script that writes one creates it new', () => {
    const writers = SCRIPTS.filter((f) => /Open\(\$Result, 'CreateNew'/.test(read(f)));
    expect(writers).toContain('setup-daemon.ps1');
    expect(writers.length).toBeGreaterThanOrEqual(6);
    for (const f of SCRIPTS) expect(read(f), f).not.toMatch(/(WriteAllText\(\$Result|(Set-Content|Out-File)[^\n]*\$Result\b)/);
  });

  it.runIf(process.platform === 'win32').each(['grant-pipe.ps1', 'setup-daemon.ps1'])('%s: writes a new file, refuses an existing one', (script) => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ddv-result-'));
    tmp.push(dir);
    const fresh = path.join(dir, 'fresh.json');
    expect(writeResult(script, fresh)).toBe(0);
    expect(JSON.parse(fs.readFileSync(fresh, 'utf8'))).toMatchObject({ status: 'ok', detail: 'done' });
    const planted = path.join(dir, 'planted.json');
    fs.writeFileSync(planted, 'keep me');
    expect(writeResult(script, planted)).not.toBe(0);
    expect(fs.readFileSync(planted, 'utf8')).toBe('keep me');
  }, 120_000);
});
