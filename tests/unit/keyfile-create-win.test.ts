// ─── WIN-W1 (the agent tools rc.9, Windows testing audit W-1): `wallet create --keyfile` locks the new key file on Windows ───
// Node's mode 0o600 / 0o700 is a no-op on Windows: the key inherited its folder's ACL, so in C:\, ProgramData or
// Temp every local user could read the wallet key. Now: the empty file is locked (owner + SYSTEM + Administrators,
// no inheritance) as it is created, the lock is read back, and any failure leaves no file behind.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, it, expect, afterEach } from 'vitest';
import { Keypair } from '@solana/web3.js';
import { execFileSync } from 'node:child_process';
import { createKeyfile, KeyfileExistsError } from '../../src/core/wallet/new-keyfile';

const SID = 'S-1-5-21-1111-2222-3333-1001';
const OWNER_ONLY = 'DESKTOP-1\\me:(F)\n NT AUTHORITY\\SYSTEM:(F)\n BUILTIN\\Administrators:(F)\n';
const dirs: string[] = [];
const tmp = (): string => { const d = fs.mkdtempSync(path.join(os.tmpdir(), 'ddv-kfw-')); dirs.push(d); return d; };
afterEach(() => { for (const d of dirs.splice(0)) fs.rmSync(d, { recursive: true, force: true }); });

type Call = { cmd: string; args: string[]; content: string | null; input?: string };
/** A fake Windows: whoami prints the user SID, icacls succeeds, and the read-back shows `readBack`. */
function fakeWin(file: string, readBack = OWNER_ONLY, failLock = false) {
  const calls: Call[] = [];
  const run = (cmd: string, args: string[], input?: string): string => {
    calls.push({ cmd, args, input, content: fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null });
    if (cmd === 'powershell.exe') {
      if (failLock) throw new Error('Access is denied.');
      const [p, data] = (input ?? '').trim().split('\n').map((l) => Buffer.from(l, 'base64').toString('utf8'));
      if (fs.existsSync(p)) return 'EXISTS\r\n';
      fs.writeFileSync(p, data);
      return 'CREATED\r\n';
    }
    if (cmd === 'whoami') return `"desktop-1\\me","${SID}"\r\n`;
    if (cmd === 'icacls' && args.length === 1) return `${args[0]} ${readBack}\nSuccessfully processed 1 files; Failed processing 0 files\n`;
    return 'processed file\nSuccessfully processed 1 files; Failed processing 0 files\n';
  };
  return { calls, run };
}

describe('WIN-W1: wallet create --keyfile on win32', () => {
  it('the fixtures carry real backslashes (positive control for the ACE regex)', () => {
    expect(OWNER_ONLY).toContain('NT AUTHORITY\u005cSYSTEM');
  });

  it('the secret goes only to the step that creates the file locked, on stdin, never on a command line', () => {
    const file = path.join(tmp(), 'agent-key.json');
    const w = fakeWin(file);
    const kp = Keypair.generate();
    const r = createKeyfile(file, () => kp, { platform: 'win32', run: w.run });
    const make = w.calls.find((c) => c.cmd === 'powershell.exe');
    expect(make?.content).toBeNull(); // nothing was at that path before it was made
    const script = make?.args.at(-1) ?? '';
    expect(script).toContain('[IO.FileMode]::CreateNew');
    expect(script).toContain('[IO.FileShare]::None');
    expect(script).toContain('D:P(A;;FA;;;$($me))(A;;FA;;;SY)(A;;FA;;;BA)');
    const text = fs.readFileSync(file, 'utf8');
    expect(Keypair.fromSecretKey(Uint8Array.from(JSON.parse(text) as number[])).publicKey.toBase58()).toBe(r.address);
    for (const c of w.calls) expect(c.args.join(' ')).not.toContain(Buffer.from(text).toString('base64'));
  });

  it('a file that appears at the last moment is never replaced', () => {
    const file = path.join(tmp(), 'k.json');
    const run = (cmd: string): string => { if (cmd === 'powershell.exe') { fs.writeFileSync(file, 'theirs'); return 'EXISTS\r\n'; } return ''; };
    expect(() => createKeyfile(file, undefined, { platform: 'win32', run })).toThrow(KeyfileExistsError);
    expect(fs.readFileSync(file, 'utf8')).toBe('theirs');
  });

  it.runIf(process.platform === 'win32')('for real: in a folder every user can read, only this account, SYSTEM and Administrators get in', () => {
    const dir = tmp();
    execFileSync('icacls', [dir, '/grant', '*S-1-5-11:(OI)(CI)M', '*S-1-5-32-545:(OI)(CI)M'], { stdio: 'ignore' });
    const file = path.join(dir, "it's a key.json");
    const r = createKeyfile(file);
    const acl = execFileSync('icacls', [file], { encoding: 'utf8' });
    expect(acl.match(/\(F\)/g)?.length).toBe(3);
    expect(acl).not.toMatch(/\(I\)|\(M\)|\(RX\)/);
    expect(Keypair.fromSecretKey(Uint8Array.from(JSON.parse(fs.readFileSync(file, 'utf8')) as number[])).publicKey.toBase58()).toBe(r.address);
    expect(() => createKeyfile(file)).toThrow(KeyfileExistsError);
  });

  it('a folder it creates is locked the same way, inherited by the file (OI)(CI)', () => {
    const base = tmp();
    const file = path.join(base, 'new', 'k.json');
    const w = fakeWin(file);
    createKeyfile(file, undefined, { platform: 'win32', run: w.run });
    const dirLock = w.calls.find((c) => c.cmd === 'icacls' && c.args[0] === path.join(base, 'new'));
    expect(dirLock?.args).toEqual([path.join(base, 'new'), '/inheritance:r', '/grant:r', `*${SID}:(OI)(CI)F`, '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F']);
  });

  it('the lock fails: no file is left, the error has a code and a runnable next', () => {
    const file = path.join(tmp(), 'k.json');
    const w = fakeWin(file, undefined, true);
    let err: (Error & { code?: string; action?: string }) | null = null;
    try { createKeyfile(file, undefined, { platform: 'win32', run: w.run }); } catch (e) { err = e as Error & { code?: string; action?: string }; }
    expect(err?.code).toBe('keyfile-lock-failed');
    expect(err?.message).toMatch(/Nothing was written/);
    expect(err?.action).toContain('"$HOME\\agent-key.json"');
    expect(fs.existsSync(file)).toBe(false);
  });

  it('the read-back still shows BUILTIN\\Users: no file is left (never a key other users can read)', () => {
    for (const ace of ['BUILTIN\\Users:(I)(RX)', 'NT AUTHORITY\\Authenticated Users:(I)(M)', 'Everyone:(R)', '*S-1-5-32-545:(R)']) {
      const file = path.join(tmp(), 'k.json');
      const w = fakeWin(file, `DESKTOP-1\\me:(F)\n ${ace}\n`);
      expect(() => createKeyfile(file, undefined, { platform: 'win32', run: w.run }), ace).toThrow(/Other users can still read it \(/);
      expect(fs.existsSync(file)).toBe(false);
    }
  });

  it('a DENY ACE for Everyone is not an open file (negative control)', () => {
    const file = path.join(tmp(), 'k.json');
    const w = fakeWin(file, 'DESKTOP-1\\me:(F)\n Everyone:(DENY)(R)\n');
    expect(() => createKeyfile(file, undefined, { platform: 'win32', run: w.run })).not.toThrow();
  });

  it('negative control: off Windows nothing is run and the file is 0600', () => {
    const file = path.join(tmp(), 'k.json');
    const w = fakeWin(file);
    createKeyfile(file, undefined, { platform: 'linux', run: w.run });
    expect(w.calls).toEqual([]);
    if (process.platform !== 'win32') expect(fs.statSync(file).mode & 0o777).toBe(0o600);
  });
});
