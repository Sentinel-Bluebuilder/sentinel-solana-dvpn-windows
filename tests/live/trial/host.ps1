# One question per job, so a "no" to one does not hide the others.
param([ValidateSet('facts', 'capture', 'second-card', 'wsl')][string]$What)
$ErrorActionPreference = 'Continue'
function Answer([string]$q, [bool]$yes, [string]$detail = '') { '{0}  {1}  {2}' -f $(if ($yes) { 'YES' } else { 'NO ' }), $q, $detail; if (-not $yes) { $script:no = 1 } }
switch ($What) {
  'facts' {
    $o = Get-CimInstance Win32_OperatingSystem
    "$($o.Caption) $($o.Version), $([math]::Round($o.TotalVisibleMemorySize / 1MB)) GB memory, $([math]::Round((Get-PSDrive C).Free / 1GB)) GB free"
    Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, LinkSpeed -AutoSize | Out-String -Width 160
    Answer 'IPv6 address on the card' ([bool](Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notmatch '^(fe80|::1)' }))
    Answer 'IPv6 internet' ([bool](Test-NetConnection 2606:4700:4700::1111 -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue))
    Answer 'virtualization for VMs' ([bool](Get-CimInstance Win32_ComputerSystem).HypervisorPresent) "features: $((Get-WindowsOptionalFeature -Online | Where-Object { $_.FeatureName -match 'Hyper-V$|Hyper-V-All|VirtualMachinePlatform|Containers$|Subsystem' } | ForEach-Object { $_.FeatureName + '=' + $_.State }) -join ', ')"
    Answer 'administrator' (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators'))
    "session $((Get-Process -Id $PID).SessionId), explorer running: $([bool](Get-Process explorer -ErrorAction SilentlyContinue))"
  }
  'capture' {
    New-Item -ItemType Directory -Force C:\trial | Out-Null
    pktmon filter add trial -t TCP -p 443 | Out-Null
    pktmon start --capture --comp nics --pkt-size 128 --file-name C:\trial\a.etl | Out-Null
    Invoke-WebRequest https://example.com -UseBasicParsing | Out-Null
    pktmon stop | Out-Null
    pktmon etl2txt C:\trial\a.etl --out C:\trial\a.txt | Out-Null
    $n = @(Select-String -Path C:\trial\a.txt -Pattern '\.443[: ]').Count
    Answer 'packet capture on the real card' ($n -gt 0) "$n lines"
    netsh wfp show state file=C:\trial\wfp.xml | Out-Null
    Answer 'Windows filters can be read' ((Test-Path C:\trial\wfp.xml) -and (Get-Item C:\trial\wfp.xml).Length -gt 10000)
  }
  'second-card' {
    $inf = "$env:windir\INF\netloop.inf"
    Answer 'loopback card driver on the machine' (Test-Path $inf)
    $dc = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\Tools' -Recurse -Filter devcon.exe -ErrorAction SilentlyContinue | Where-Object FullName -match 'x64' | Select-Object -First 1
    "devcon: $($dc.FullName)"
    if ($dc) { & $dc.FullName install $inf *MSLOOP; Start-Sleep 5 }
    $c = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object InterfaceDescription -match 'Loopback'
    Answer 'loopback card added' ([bool]$c) "$($c.Name)"
    $sw = $null; try { $sw = New-VMSwitch -Name trial -SwitchType Internal -ErrorAction Stop } catch { "switch: $($_.Exception.Message)" }
    Answer 'Hyper-V internal switch' ([bool]$sw)
    if ($sw) {
      New-NetIPAddress -InterfaceAlias 'vEthernet (trial)' -IPAddress 'fd00:1::2' -PrefixLength 64 -ErrorAction SilentlyContinue | Out-Null
      Answer 'made-up IPv6 network on it' ([bool](Get-NetIPAddress -IPAddress 'fd00:1::2' -ErrorAction SilentlyContinue))
    }
    Get-NetAdapter | Format-Table Name, InterfaceDescription, Status -AutoSize | Out-String -Width 160
  }
  'wsl' {
    $env:WSL_UTF8 = '1'
    wsl --version
    wsl --install -d Ubuntu-24.04 --no-launch 2>&1 | Select-Object -Last 4
    $k = (wsl -d Ubuntu-24.04 -u root -- uname -r 2>&1) -join ' '
    Answer 'WSL2 Linux starts' ($k -match 'microsoft') $k
    $ip = (wsl -d Ubuntu-24.04 -u root -- bash -lc 'curl -s -m 20 -o /dev/null -w "%{http_code}" https://example.com' 2>&1) -join ' '
    Answer 'WSL2 has internet' ($ip -match '200') $ip
    $d = (wsl -d Ubuntu-24.04 -u root -- bash -lc '(apt-get update -qq && apt-get install -y -qq docker.io) >/dev/null 2>&1; (service docker start || (dockerd >/dev/null 2>&1 &)) >/dev/null 2>&1; sleep 8; docker run --rm hello-world 2>&1 | grep -c "Hello from Docker"' 2>&1) -join ' '
    Answer 'Linux containers inside WSL2' ($d -match '1') $d
    $t = (wsl -d Ubuntu-24.04 -u root -- bash -lc 'tc qdisc add dev eth0 root netem delay 100ms loss 5% && tc qdisc show dev eth0' 2>&1) -join ' '
    Answer 'delay and loss can be added in WSL2' ($t -match 'netem') $t
  }
}
if ($script:no) { "::warning::$What has at least one NO" }
exit 0
