# Make sure an admin-written folder under ProgramData is really ours BEFORE anything elevated reads or writes in it.
# ProgramData lets every local user create folders. A standard user who makes %ProgramData%\sentinel-dvpn (or
# "Devnet dVPN") first owns it: they can rewrite its ACL at any time, and plant links or a config the SYSTEM
# service then uses. icacls /grant does not change the owner, so locking the ACL alone is not enough.
#   missing                                    made WITH an admin-only ACL (no moment where a user can open it)
#   owned by an administrator                  kept; owner set to Administrators and the folder ACL locked
#   anything else, empty                       removed and made again
#   anything else with files in it, or a link  refused: nothing is read, changed or deleted
# Dot-sourced by setup-daemon.ps1, apply-daemon-config.ps1 and install-deps.ps1. The installer runs it before
# `daemon migrate`. Exit 0 = ready; 2 = the service home was refused; 3 = only the old (-Legacy) home was refused.
# ASCII only (PowerShell 5.1 reads cp1252).
param(
  [string]$ServiceHome = '',
  [string]$Legacy = ''
)

$script:GuardAdminSids = @('S-1-5-18', 'S-1-5-32-544', 'S-1-3-0', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
$script:GuardWrite = [System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteExtendedAttributes, WriteAttributes, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
$script:GuardMembers = $null

# SIDs of the local Administrators group's members (an elevated shell can leave its own account as the owner).
# ADSI, not Get-LocalGroupMember: that one throws when the group holds a deleted account.
function Get-AdminMemberSids {
  if ($null -ne $script:GuardMembers) { return $script:GuardMembers }
  $sids = @()
  try {
    $name = (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')).Translate([System.Security.Principal.NTAccount]).Value.Split('\')[-1]
    foreach ($m in @(([ADSI]"WinNT://$env:COMPUTERNAME/$name,group").psbase.Invoke('Members'))) {
      $raw = $m.GetType().InvokeMember('objectSid', 'GetProperty', $null, $m, $null)
      $sids += (New-Object System.Security.Principal.SecurityIdentifier([byte[]]$raw, 0)).Value
    }
  } catch { Write-Warning "could not read the Administrators group: $($_.Exception.Message)" }
  $script:GuardMembers = $sids
  return $sids
}

function Test-GuardOwner([string]$sid) {
  return (($GuardAdminSids -contains $sid) -or ((Get-AdminMemberSids) -contains $sid))
}

function Get-GuardOwner([string]$p) {
  return (Get-Acl -LiteralPath $p).GetOwner([System.Security.Principal.SecurityIdentifier]).Value
}

function Test-GuardLink([string]$p) {
  return ((Get-Item -LiteralPath $p -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
}

# Why this one file or folder cannot be trusted, or $null. -Acl also refuses an explicit write right for a user.
function Get-GuardProblem([string]$p, [switch]$Acl) {
  if (Test-GuardLink $p) { return "$p is a link" }
  $owner = Get-GuardOwner $p
  if (-not (Test-GuardOwner $owner)) { return "$p belongs to $owner, who is not an administrator" }
  if ($Acl) {
    foreach ($r in (Get-Acl -LiteralPath $p).GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier])) {
      if ($r.AccessControlType -ne 'Allow') { continue }
      if (Test-GuardOwner $r.IdentityReference.Value) { continue }
      if (($r.FileSystemRights -band $GuardWrite) -ne 0) { return "$p can be changed by $($r.IdentityReference.Value)" }
    }
  }
  return $null
}

# Everything below $dir, never following a link. The first problem, or $null.
function Get-GuardTreeProblem([string]$dir) {
  $todo = New-Object System.Collections.Queue
  $todo.Enqueue($dir)
  while ($todo.Count -gt 0) {
    foreach ($i in @(Get-ChildItem -LiteralPath $todo.Dequeue() -Force -ErrorAction Stop)) {
      # A running service's database files come and go: one that is gone by now is not a problem.
      try { $why = Get-GuardProblem $i.FullName -Acl } catch {
        if (-not (Test-Path -LiteralPath $i.FullName)) { continue }
        throw
      }
      if ($why) { return $why }
      if ($i.PSIsContainer) { $todo.Enqueue($i.FullName) }
    }
  }
  return $null
}

# Owner Administrators; nothing inherited; SYSTEM + Administrators full, Users read.
function New-GuardSecurity {
  $s = New-Object System.Security.AccessControl.DirectorySecurity
  $s.SetOwner((New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')))
  $s.SetAccessRuleProtection($true, $false)
  $inh = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
  foreach ($p in @(@('S-1-5-18', 'FullControl'), @('S-1-5-32-544', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
    $sid = New-Object System.Security.Principal.SecurityIdentifier($p[0])
    $s.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sid, [System.Security.AccessControl.FileSystemRights]$p[1], $inh, [System.Security.AccessControl.PropagationFlags]::None, 'Allow')))
  }
  return $s
}

# One folder right under ProgramData: ours and admin-only when this returns, else it throws.
function Protect-AdminDir([string]$dir) {
  $hint = 'Delete that folder as an administrator if you do not need it, then try again. Nothing was changed.'
  if (Test-Path -LiteralPath $dir) {
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw "HOME-UNTRUSTED: $dir is a file. $hint" }
    if (Test-GuardLink $dir) { throw "HOME-UNTRUSTED: $dir is a link. $hint" }
    $why = Get-GuardProblem $dir
    if ($why) {
      if ($null -ne (Get-ChildItem -LiteralPath $dir -Force | Select-Object -First 1)) { throw "HOME-UNTRUSTED: $why. $hint" }
      [System.IO.Directory]::Delete($dir, $false)
    }
  }
  if (-not (Test-Path -LiteralPath $dir)) { [void][System.IO.Directory]::CreateDirectory($dir, (New-GuardSecurity)) }
  # CreateDirectory returns an existing folder as it is: one a user made at that moment is caught here.
  $why = Get-GuardProblem $dir
  if ($why) { throw "HOME-UNTRUSTED: $why. $hint" }
  & icacls.exe $dir /setowner '*S-1-5-32-544' /Q | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "could not set the owner of $dir (icacls exit $LASTEXITCODE)" }
  & icacls.exe $dir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /Q | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "could not restrict $dir (icacls exit $LASTEXITCODE)" }
  $why = Get-GuardProblem $dir -Acl
  if ($why) { throw "HOME-UNTRUSTED: $why. $hint" }
}

# <ProgramData>\sentinel-dvpn\<instance>: the parent is locked first, so nothing below it can be swapped after the check.
# The home itself may be missing (a first install): it is then made inside the locked parent.
function Protect-ServiceHome([string]$dir) {
  $full = [System.IO.Path]::GetFullPath($dir).TrimEnd('\')
  Protect-AdminDir (Split-Path -Parent $full)
  if (-not (Test-Path -LiteralPath $full)) { return }
  $hint = 'Nothing was changed in it. Move that folder away as an administrator, then set up this device again.'
  $why = Get-GuardProblem $full -Acl
  if ($why -and -not (Test-GuardLink $full) -and $null -eq (Get-ChildItem -LiteralPath $full -Force | Select-Object -First 1)) {
    [System.IO.Directory]::Delete($full, $false)
    return
  }
  if (-not $why) { $why = Get-GuardTreeProblem $full }
  if ($why) { throw "HOME-UNTRUSTED: $why. $hint" }
  if ($GuardAdminSids -notcontains (Get-GuardOwner $full)) {
    & icacls.exe $full /setowner '*S-1-5-32-544' /T /C /L /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Warning "the owner of $full stays an administrator's account (icacls exit $LASTEXITCODE)" }
  }
}

# A log or report file an elevated step is about to write: a link, a second name or a user's file is removed first.
function Clear-UntrustedFile([string]$file) {
  if (-not (Test-Path -LiteralPath $file)) { return }
  $names = @(& fsutil.exe hardlink list $file 2>$null)
  if ((Get-GuardProblem $file -Acl) -or $names.Count -gt 1) { [System.IO.File]::Delete($file) }
}

# Dot-sourcing stops here with the functions defined.
if ($MyInvocation.InvocationName -eq '.') { return }

$ErrorActionPreference = 'Stop'
$env:PSModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine')
Set-Location -LiteralPath $env:SystemRoot
try {
  if ($ServiceHome -ne (Join-Path $env:ProgramData 'sentinel-dvpn\c0')) { throw "unexpected service home $ServiceHome" }
  Protect-ServiceHome $ServiceHome
} catch { Write-Output $_.Exception.Message; exit 2 }
if ($Legacy -and (Test-Path -LiteralPath $Legacy)) {
  try {
    foreach ($d in (Split-Path -Parent $Legacy), $Legacy) {
      $why = Get-GuardProblem $d
      if ($why) { throw "The old service home was not moved: $why." }
    }
    $why = Get-GuardTreeProblem $Legacy
    if ($why) { throw "The old service home was not moved: $why." }
  } catch { Write-Output $_.Exception.Message; exit 3 }
}
Write-Output 'service home ready'
exit 0
