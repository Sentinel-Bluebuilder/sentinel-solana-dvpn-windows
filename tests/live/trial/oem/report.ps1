# Runs inside the test Windows: reports once after setup, restarts, reports again from a start-up task.
param([string]$Stage)
$s = '\\host.lan\Data'
for ($i = 0; $i -lt 60 -and -not (Test-Path $s); $i++) { Start-Sleep 5 }
$v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue
$r = [ordered]@{
  stage = $Stage; time = (Get-Date).ToString('s'); product = (Get-CimInstance Win32_OperatingSystem).Caption; display = $v.DisplayVersion; build = "$($v.CurrentBuild).$($v.UBR)"
  smartAppControl = $p.VerifiedAndReputablePolicyState; defenderState = (Get-MpComputerStatus -ErrorAction SilentlyContinue).SmartAppControlState
  cards = @(Get-NetAdapter | ForEach-Object { "$($_.Name): $($_.InterfaceDescription) $($_.Status)" })
  internet = [bool](Test-NetConnection 1.1.1.1 -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue)
  user = "$env:USERNAME"; freeGB = [math]::Round((Get-PSDrive C).Free / 1GB)
}
$r | ConvertTo-Json | Set-Content "C:\OEM\$Stage.json"
Copy-Item "C:\OEM\$Stage.json" "$s\$Stage.json"
if ($Stage -eq 'install') {
  $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\OEM\report.ps1 -Stage restarted'
  Register-ScheduledTask -TaskName 'trial-report' -Action $a -Trigger (New-ScheduledTaskTrigger -AtLogOn) -RunLevel Highest -Force | Out-Null
  shutdown /r /t 5
}
