param(
  [string]$InstallDir = ""
)

$ErrorActionPreference = "Stop"
$taskName = "EtiquetasSallo-ZebraA4Guard"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$guardScript = Join-Path $scriptDir "zebra-a4-guard.ps1"
$dataDir = Join-Path $env:ProgramData "EtiquetasSallo"

if (-not (Test-Path $guardScript) -and $InstallDir) {
  $guardScript = Join-Path $InstallDir "resources\service\zebra-a4-guard.ps1"
}

if (-not (Test-Path $guardScript)) {
  throw "Script do servico nao encontrado: $guardScript"
}

New-Item -ItemType Directory -Path $dataDir -Force | Out-Null

try {
  $acl = Get-Acl $dataDir
  $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
    "Users",
    "Modify",
    "ContainerInherit,ObjectInherit",
    "None",
    "Allow"
  )
  $acl.SetAccessRule($rule)
  Set-Acl -Path $dataDir -AclObject $acl
} catch {
  Write-Host "Nao foi possivel ajustar permissao de $dataDir"
}

$argument = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$guardScript`""

try {
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
} catch {}

$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $argument
$triggerStart = New-ScheduledTaskTrigger -AtStartup
$triggerLogon = New-ScheduledTaskTrigger -AtLogOn
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet `
  -AllowStartIfOnBatteries `
  -DontStopIfGoingOnBatteries `
  -DontStopOnIdleEnd `
  -StartWhenAvailable `
  -RestartCount 5 `
  -RestartInterval (New-TimeSpan -Minutes 1) `
  -ExecutionTimeLimit ([TimeSpan]::Zero) `
  -MultipleInstances IgnoreNew

Register-ScheduledTask `
  -TaskName $taskName `
  -Action $action `
  -Trigger @($triggerStart, $triggerLogon) `
  -Principal $principal `
  -Settings $settings `
  -Description "Bloqueia envio de papel A4 para a impressora Zebra configurada no Etiquetas Sallo e envia um aviso." `
  -Force | Out-Null

Start-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
Write-Host "Servico $taskName instalado e iniciado."
