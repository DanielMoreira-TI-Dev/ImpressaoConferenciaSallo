$ErrorActionPreference = "SilentlyContinue"
$taskName = "EtiquetasSallo-ZebraA4Guard"

try {
  Stop-ScheduledTask -TaskName $taskName
} catch {}

try {
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
} catch {}

Get-CimInstance Win32_Process | Where-Object {
  $_.CommandLine -like "*zebra-a4-guard.ps1*"
} | ForEach-Object {
  Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
}

Write-Host "Servico $taskName removido."
