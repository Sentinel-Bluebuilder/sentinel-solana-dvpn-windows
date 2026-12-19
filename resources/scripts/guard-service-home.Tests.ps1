# Pester cases for guard-service-home.ps1. Run on Windows as an administrator:
#   Invoke-Pester -Path resources\scripts\guard-service-home.Tests.ps1
# On a test machine it makes one throwaway standard account and plants folders AS that account: the real attack.
# With GSH_NO_ACCOUNT=1 (a person's own computer) no account is made: what is planted is given to the Users group,
# and "can a user write here" is asked from a process without administrator rights (runas /trustlevel).
# ASCII only.

BeforeAll {
  . (Join-Path $PSScriptRoot 'guard-service-home.ps1')
  $script:root = Join-Path $env:ProgramData ('gsh-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $root | Out-Null
  icacls.exe $root /grant '*S-1-5-32-545:(OI)(CI)M' /Q | Out-Null
  $script:noAccount = $env:GSH_NO_ACCOUNT -eq '1'
  if (-not $noAccount) {
    $script:user = 'gsh' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $pw = ConvertTo-SecureString ('Aa1!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
    New-LocalUser -Name $user -Password $pw | Out-Null
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user -ErrorAction SilentlyContinue
    $script:cred = New-Object System.Management.Automation.PSCredential("$env:COMPUTERNAME\$user", $pw)
  }
  # Runs $command as the standard user; $made = the path it makes (given to Users when there is no account).
  function Invoke-AsUser([string]$command, [string]$made) {
    if ($noAccount) {
      & ([scriptblock]::Create($command.Replace('; exit 0', ''))) | Out-Null
      icacls.exe $made /setowner '*S-1-5-32-545' /T /L /Q | Out-Null
      return $LASTEXITCODE
    }
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Credential $cred -WorkingDirectory $env:SystemRoot -Wait -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -EncodedCommand $enc"
    return $p.ExitCode
  }
  function Test-UserCanWrite([string]$dir) {
    $f = Join-Path $dir ('w-' + [guid]::NewGuid().ToString('N'))
    if ($noAccount) {
      runas.exe /trustlevel:0x20000 "$env:SystemRoot\System32\cmd.exe /c echo x> $f" | Out-Null
      Start-Sleep -Seconds 2
    } else { [void](Invoke-AsUser "try { [IO.File]::WriteAllText('$f','x') } catch { }; exit 0") }
    $can = Test-Path -LiteralPath $f
    if ($can) { [System.IO.File]::Delete($f) }
    return $can
  }
  function New-Case { Join-Path $root ([guid]::NewGuid().ToString('N')) }
}

AfterAll {
  takeown.exe /F $root /R /D Y | Out-Null
  icacls.exe $root /grant '*S-1-5-32-544:(OI)(CI)F' /T /C /Q | Out-Null
  Remove-Item -LiteralPath $root -Recurse -Force
  if (-not $noAccount) { Remove-LocalUser -Name $user }
}

Describe 'Protect-ServiceHome' {
  It 'positive control: the standard account can plant and change its own folder' {
    $b = New-Case
    Invoke-AsUser "New-Item -ItemType Directory '$b\c0'; exit 0" "$b\c0" | Should -Be 0
    Test-GuardOwner (Get-GuardOwner "$b\c0") | Should -BeFalse
    Test-UserCanWrite "$b\c0" | Should -BeTrue
  }
  It 'makes a missing parent that a standard user cannot write to' {
    $b = New-Case
    Protect-ServiceHome "$b\c0"
    Get-GuardOwner $b | Should -Be 'S-1-5-32-544'
    Test-UserCanWrite $b | Should -BeFalse
  }
  It 'refuses a home planted by a standard user and leaves it as it was' {
    $b = New-Case
    Invoke-AsUser "New-Item -ItemType Directory '$b\c0'; Set-Content '$b\c0\config.toml' 'evil'; exit 0" "$b\c0" | Should -Be 0
    { Protect-ServiceHome "$b\c0" } | Should -Throw 'HOME-UNTRUSTED*'
    Get-Content "$b\c0\config.toml" | Should -Be 'evil'
  }
  It 'replaces an empty planted parent' {
    $b = New-Case
    Invoke-AsUser "New-Item -ItemType Directory '$b'; exit 0" "$b" | Should -Be 0
    Protect-ServiceHome "$b\c0"
    Get-GuardOwner $b | Should -Be 'S-1-5-32-544'
    Test-UserCanWrite $b | Should -BeFalse
  }
  It 'refuses a home planted inside an administrator-made parent that still lets users create folders' {
    $b = New-Case
    New-Item -ItemType Directory $b | Out-Null
    Invoke-AsUser "New-Item -ItemType Directory '$b\c0'; Set-Content '$b\c0\config.toml' 'evil'; exit 0" "$b\c0" | Should -Be 0
    { Protect-ServiceHome "$b\c0" } | Should -Throw 'HOME-UNTRUSTED*'
  }
  It 'refuses a junction and leaves its target alone' {
    $b = New-Case; $t = New-Case
    New-Item -ItemType Directory $t | Out-Null; Set-Content "$t\keep.txt" 'keep'
    Invoke-AsUser "New-Item -ItemType Directory '$b'; New-Item -ItemType Junction -Path '$b\c0' -Target '$t'; exit 0" "$b" | Should -Be 0
    { Protect-ServiceHome "$b\c0" } | Should -Throw 'HOME-UNTRUSTED*'
    Get-Content "$t\keep.txt" | Should -Be 'keep'
  }
  It 'refuses an administrator home holding a file a standard user owns' {
    $b = New-Case
    New-Item -ItemType Directory "$b\c0" | Out-Null; Set-Content "$b\c0\config.toml" 'ours'
    Invoke-AsUser "Set-Content '$b\c0\switch.json' 'theirs'; exit 0" "$b\c0\switch.json" | Should -Be 0
    { Protect-ServiceHome "$b\c0" } | Should -Throw 'HOME-UNTRUSTED*'
  }
  It 'keeps a genuine home with the stock ProgramData rights, and closes the parent to users' {
    $b = New-Case
    New-Item -ItemType Directory "$b\c0\keys" -Force | Out-Null; Set-Content "$b\c0\config.toml" 'ours'
    Protect-ServiceHome "$b\c0"
    Get-Content "$b\c0\config.toml" | Should -Be 'ours'
    Test-UserCanWrite $b | Should -BeFalse
    Protect-ServiceHome "$b\c0"
  }
  It 'keeps a genuine home owned by an administrator account and gives it to Administrators' {
    $b = New-Case
    New-Item -ItemType Directory "$b\c0" -Force | Out-Null; Set-Content "$b\c0\config.toml" 'ours'
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    icacls.exe "$b\c0" /setowner "*$me" /T /Q | Out-Null
    Protect-ServiceHome "$b\c0"
    Get-GuardOwner "$b\c0\config.toml" | Should -Be 'S-1-5-32-544'
  }
}

Describe 'Clear-UntrustedFile' {
  It 'removes a planted log but not what a hard link points at, and keeps our own' {
    $b = New-Case; New-Item -ItemType Directory $b | Out-Null
    Set-Content "$b\ours.log" 'a'; icacls.exe "$b\ours.log" /inheritance:r /grant '*S-1-5-32-544:F' /Q | Out-Null
    Set-Content "$b\target.txt" 'keep'; New-Item -ItemType HardLink -Path "$b\linked.log" -Target "$b\target.txt" | Out-Null
    Invoke-AsUser "Set-Content '$b\theirs.log' 'x'; exit 0" "$b\theirs.log" | Should -Be 0
    foreach ($f in 'ours', 'linked', 'theirs') { Clear-UntrustedFile "$b\$f.log" }
    Test-Path "$b\ours.log" | Should -BeTrue
    Test-Path "$b\linked.log" | Should -BeFalse
    Test-Path "$b\theirs.log" | Should -BeFalse
    Get-Content "$b\target.txt" | Should -Be 'keep'
  }
}
