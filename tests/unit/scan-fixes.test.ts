// ─── Security scan 2026-12-18: what it found, kept closed ───
import { describe, expect, it } from 'vitest';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { winTool } from '../../src/shared/win-tool';
import { pickQuickNode } from '../../src/shared/quick-pick';
import { runCliLine } from '../../src/main/services/cli-exec';
import { historyCsv } from '../../src/main/services/history';
import type { HistoryEntry, NodeView } from '../../src/shared/types';

const walk = (d: string): string[] => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]));

describe('Windows tools are started by full path', () => {
  it('winTool', () => {
    const env = { SystemRoot: 'D:\\Win' };
    expect(winTool('powershell.exe', 'win32', env)).toBe('D:\\Win\\System32\\WindowsPowerShell\\v1.0\\powershell.exe');
    expect(winTool('whoami', 'win32', env)).toBe('D:\\Win\\System32\\whoami.exe');
    expect(winTool('sc.exe', 'win32', { SystemRoot: '.' })).toBe('C:\\Windows\\System32\\sc.exe');
    expect(winTool('C:\\x\\dvpnd.exe', 'win32', env)).toBe('C:\\x\\dvpnd.exe');
    expect(winTool('whoami', 'linux', env)).toBe('whoami');
  });

  it('no source file starts one by bare name', () => {
    const bare = /\b(?:execFile|execFileSync|spawn|spawnSync)\(\s*['"`](?:powershell|cmd|whoami|icacls|sc|net|netsh|tasklist|taskkill|ipconfig|reg|route|schtasks)(?:\.exe)?['"`]/;
    expect(bare.test("execFile('sc.exe', [])")).toBe(true);
    const bad = walk('src').filter((f) => /\.ts$/.test(f) && bare.test(fs.readFileSync(f, 'utf8').replace(/^\s*(\/\/|\*).*$/gm, '')));
    expect(bad).toEqual([]);
  });

  it.runIf(process.platform === 'win32')('a planted powershell.exe in the current folder is not started', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ddv-plant-'));
    const win = process.env.SystemRoot ?? 'C:\\Windows';
    fs.copyFileSync(path.join(win, 'System32', 'hostname.exe'), path.join(dir, 'powershell.exe'));
    const env = { ...process.env };
    for (const k of Object.keys(env)) if (/^(NoDefaultCurrentDirectoryInExePath|PSModulePath)$/i.test(k)) delete env[k];
    const run = (exe: string): string => {
      const js = `process.stdout.write(require('child_process').execFileSync(${JSON.stringify(exe)},${exe.includes('\\') ? "['-NoProfile','-Command','40+2']" : '[]'},{encoding:'utf8'}))`;
      return execFileSync(process.execPath, ['-e', js], { cwd: dir, env, encoding: 'utf8' }).trim();
    };
    expect(run('powershell.exe').toLowerCase()).toBe(os.hostname().toLowerCase()); // positive control: the plant does run by bare name
    expect(run(winTool('powershell.exe'))).toBe('42');
    fs.rmSync(dir, { recursive: true, force: true });
  });
});

describe('connect on launch', () => {
  const node = (address: string, price: string, latencyMs: number, favourite = false): NodeView => ({ address, pricePerGb: price, pricePerHour: '0', favourite, countryCode: 'DE', listingFresh: true, probe: { ok: true, latencyMs } } as unknown as NodeView);
  it('takes the cheapest band, not the nearest expensive server', () => {
    const list = [node('dear', '50000', 5), node('cheap', '2', 90), node('cheap2', '3', 80)];
    const price = { basis: 'per_gb' as const, units: 1 };
    expect(pickQuickNode(list, null, price)?.address).toBe('cheap2');
    expect(pickQuickNode(list, null)?.address).toBe('dear');
    expect(pickQuickNode([...list, node('mine', '50000', 70, true)], null, price)?.address).toBe('mine');
  });
});

describe('the app terminal', () => {
  it('a flag before the subcommand does not get past the block', async () => {
    for (const l of ['wallet create --yes', 'wallet -y create', 'wallet --yes create', 'wallet --json=true import x', 'wallet --json import x']) {
      const r = await runCliLine(l);
      expect(r.ok, l).toBe(false);
      expect(r.text, l).toContain('Not available in the app terminal');
    }
  });
});

describe('history export', () => {
  it('text a spreadsheet would run is kept as text; numbers are untouched', () => {
    const csv = historyCsv([{ id: 'a', closeReason: '=HYPERLINK("http://x")', rxBytes: -1 } as unknown as HistoryEntry]);
    expect(csv).toContain(`"'=HYPERLINK(""http://x"")"`);
    expect(csv).toContain(',-1,');
  });
});
