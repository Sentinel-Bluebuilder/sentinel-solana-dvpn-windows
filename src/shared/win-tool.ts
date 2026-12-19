// ─── Windows' own tools by full path ───
// Started by bare name, Windows looks in the CURRENT folder before System32: a powershell.exe left in a folder
// where someone runs the CLI was started instead, with the wallet key on its stdin. Every Windows tool is
// started through this. On another system the name comes back unchanged.
import path from 'node:path';

const POWERSHELL = /^powershell(\.exe)?$/i;

export function winTool(name: string, platform: string = process.platform, env: NodeJS.ProcessEnv = process.env): string {
  if (platform !== 'win32' || /[\\/]/.test(name)) return name;
  const root = env.SystemRoot && /^[a-z]:\\/i.test(env.SystemRoot) ? env.SystemRoot : 'C:\\Windows';
  const exe = /\.[a-z]+$/i.test(name) ? name : `${name}.exe`;
  return POWERSHELL.test(name)
    ? path.win32.join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
    : path.win32.join(root, 'System32', exe);
}
