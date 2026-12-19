// ─── New key-file wallet (Q0490: wallet create --keyfile <new path>) ───
// A machine with no unlocked keyring (an SSH login, a server) could not get a wallet from this app at all:
// `wallet create` needs the keyring, and a --keyfile wallet is read-only. This writes a NEW solana-keygen
// JSON key file instead: never over an existing file (one atomic 'wx' open), parent folder 0700, file 0600.
// The caller prints the address only; the key stays in the file.
// WIN-W1 (the agent tools rc.9, Windows testing audit W-1): on Windows the modes are a no-op and the file inherited its folder's ACL
// (C:\, ProgramData, Temp: every local user could read it). There the file is CREATED with its own ACL (this user +
// SYSTEM + Administrators, nothing inherited), not shared while it is open, and the secret goes through that same
// handle: no moment at which another user can open it, and no second open by path. The ACL is then read back; any
// failure removes the file.
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { Keypair } from '@solana/web3.js';
import { winTool } from '../../shared/win-tool';

export class KeyfileExistsError extends Error {}

/** Runs one Windows tool with argv, no shell; returns stdout. `input` goes to its stdin. Injected in tests. */
export type WinRunner = (cmd: string, args: string[], input?: string) => string;
const runWin: WinRunner = (cmd, args, input) => {
  // Windows PowerShell 5.1 started from a PowerShell 7 window must not load 7's modules.
  const env = { ...process.env };
  delete env.PSModulePath;
  return execFileSync(winTool(cmd), args, { encoding: 'utf8', windowsHide: true, timeout: 30_000, env, input: input ?? '', stdio: ['pipe', 'pipe', 'pipe'] });
};

/**
 * stdin: line 1 = the path (base64 UTF-8), line 2 = the file text (base64). Prints CREATED or EXISTS.
 * FileMode.CreateNew never opens an existing file; FileShare.None keeps everybody else out until it is closed.
 */
export const CREATE_LOCKED_PS = [
  "$ErrorActionPreference = 'Stop'",
  '$path = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::In.ReadLine()))',
  '$data = [Convert]::FromBase64String([Console]::In.ReadLine())',
  '$me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value',
  '$sec = New-Object Security.AccessControl.FileSecurity',
  '$sec.SetSecurityDescriptorSddlForm("O:$($me)D:P(A;;FA;;;$($me))(A;;FA;;;SY)(A;;FA;;;BA)")',
  "try { $fs = New-Object IO.FileStream($path, [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::FullControl, [IO.FileShare]::None, 4096, [IO.FileOptions]::None, $sec) } catch { if (Test-Path -LiteralPath $path) { 'EXISTS'; exit 0 }; throw }",
  'try { $fs.Write($data, 0, $data.Length); $fs.Flush($true) } finally { $fs.Dispose() }',
  "'CREATED'",
].join('; ');

export interface CreateKeyfileOpts { platform?: string; run?: WinRunner }

const SYSTEM_SID = 'S-1-5-18';
const ADMINS_SID = 'S-1-5-32-544';
// Allow ACEs for the groups every local account is in (names, or the bare SIDs icacls prints when unresolved).
const OPEN_ACE = /(?:^|\s)(BUILTIN\\Users|Everyone|NT AUTHORITY\\Authenticated Users|NT AUTHORITY\\INTERACTIVE|\*?S-1-5-32-545|\*?S-1-1-0|\*?S-1-5-11|\*?S-1-5-4):((?:\([^)]*\))+)/gi;

function lockFailed(abs: string, why: string): Error {
  return Object.assign(new Error(`Could not make ${abs} readable by this account only (${why}). Nothing was written: no key file was left.`), {
    code: 'keyfile-lock-failed',
    action: 'devnet-dvpn wallet create --keyfile "$HOME\\agent-key.json" --yes (a path in your own profile folder)',
  });
}

/** This account's SID from `whoami /user /fo csv /nh` ("domain\name","S-1-5-21-…"). */
function currentSid(run: WinRunner): string {
  const m = /"(S-1-[0-9-]+)"/.exec(run('whoami', ['/user', '/fo', 'csv', '/nh']));
  if (!m) throw new Error('No SID in the whoami /user output.');
  return m[1];
}

/** No group every local account is in may read it. */
function assertClosed(target: string, run: WinRunner): void {
  for (const m of run('icacls', [target]).matchAll(OPEN_ACE)) {
    if (!/\(DENY\)/i.test(m[2])) throw new Error(`Other users can still read it (${m[1]}:${m[2]}).`);
  }
}

/** A folder made for the key file: icacls /inheritance:r /grant:r *me *SYSTEM *Administrators, then read back. */
function lockDir(target: string, sid: string, run: WinRunner): void {
  const p = '(OI)(CI)F';
  run('icacls', [target, '/inheritance:r', '/grant:r', `*${sid}:${p}`, `*${SYSTEM_SID}:${p}`, `*${ADMINS_SID}:${p}`]);
  assertClosed(target, run);
}

export function createKeyfile(file: string, gen: () => Keypair = () => Keypair.generate(), opts: CreateKeyfileOpts = {}): { address: string; path: string } {
  const platform = opts.platform ?? process.platform;
  const run = opts.run ?? runWin;
  const abs = path.resolve(file);
  if (fs.existsSync(abs)) {
    throw new KeyfileExistsError(`${abs} already exists, so nothing was written: a key file is never replaced. Choose a new path, or use this file with --keyfile to sign in with it.`);
  }
  // Node 24 returns the folder it made with a \\?\ prefix.
  const madeDir = fs.mkdirSync(path.dirname(abs), { recursive: true, mode: 0o700 })?.replace(/^\\\\\?\\(?=[a-z]:)/i, '');
  const kp = gen();
  const secret = JSON.stringify(Array.from(kp.secretKey));
  if (platform !== 'win32') {
    try {
      fs.writeFileSync(abs, secret, { mode: 0o600, flag: 'wx' });
    } catch (err) {
      // Created by someone else between the check and the open: same answer as above, nothing replaced.
      if ((err as NodeJS.ErrnoException).code === 'EEXIST') throw new KeyfileExistsError(`${abs} already exists, so nothing was written: a key file is never replaced.`);
      throw new Error(`Could not write the key file ${abs}: ${(err as Error).message}`);
    }
    return { address: kp.publicKey.toBase58(), path: abs };
  }
  // Windows: created with its ACL and written through one handle (CREATE_LOCKED_PS).
  let made = false;
  try {
    if (madeDir) lockDir(madeDir, currentSid(run), run);
    const b64 = (t: string): string => Buffer.from(t, 'utf8').toString('base64');
    const said = run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', CREATE_LOCKED_PS], `${b64(abs)}\n${b64(secret)}\n`).trim();
    if (said === 'EXISTS') throw new KeyfileExistsError(`${abs} already exists, so nothing was written: a key file is never replaced.`);
    if (said !== 'CREATED') throw new Error('The file was not created.');
    made = true;
    assertClosed(abs, run);
  } catch (err) {
    if (err instanceof KeyfileExistsError) throw err;
    if (made) fs.rmSync(abs, { force: true });
    throw lockFailed(abs, (err as Error).message.split('\n')[0].replace(/\.$/, ''));
  }
  return { address: kp.publicKey.toBase58(), path: abs };
}
