# Turns the machine's own network card off for a while. A SYSTEM task turns it back on even if this script dies.
param([int]$Seconds = 3)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force C:\trial | Out-Null
$ix = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1).InterfaceIndex
$nic = Get-NetAdapter -InterfaceIndex $ix
"card '$($nic.Name)' $($nic.InterfaceDescription)"
$net = Get-NetIPAddress -InterfaceIndex $ix -AddressFamily IPv4
"address from: $($net.PrefixOrigin)"
$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -Command `"Enable-NetAdapter -Name '$($nic.Name)' -Confirm:`$false`""
Register-ScheduledTask -TaskName 'trial-card-on' -Action $a -Trigger (New-ScheduledTaskTrigger -Once -At (Get-Date).AddSeconds($Seconds + 45)) -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
$log = { param($m) Add-Content C:\trial\card.log ('{0:HH:mm:ss.fff} {1}' -f (Get-Date), $m) }
& $log 'off'
Disable-NetAdapter -Name $nic.Name -Confirm:$false
Start-Sleep $Seconds
& $log "still off: $((Get-NetAdapter -Name $nic.Name).Status)"
Enable-NetAdapter -Name $nic.Name -Confirm:$false
& $log 'on'
$ok = $false
for ($i = 0; $i -lt 90 -and -not $ok; $i++) {
  $ok = Test-NetConnection 1.1.1.1 -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue
  if (-not $ok) { Start-Sleep 1 }
}
& $log "internet back: $ok"
Get-Content C:\trial\card.log
if (-not $ok) { exit 1 }
