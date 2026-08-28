$ErrorActionPreference = "Continue"
$programData = Join-Path $env:ProgramData "EtiquetasSallo"
$logFile = Join-Path $programData "zebra-a4-guard.log"
$configFile = Join-Path $programData "config.json"
$taskName = "EtiquetasSallo-ZebraA4Guard"

New-Item -ItemType Directory -Path $programData -Force | Out-Null

function Write-GuardLog {
  param([string]$Message)
  $line = "{0} {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
  try { Add-Content -Path $logFile -Value $line -Encoding UTF8 } catch { }
}

function Show-A4Warning {
  param(
    [string]$PrinterName,
    [string]$Document
  )

  $title = "Etiquetas Sallo"
  $text = "Impressao A4 bloqueada na Zebra '$PrinterName'. Documento: $Document. Esta impressora aceita apenas etiqueta 100 x 65 mm."

  try {
    $msg = Get-Command msg.exe -ErrorAction SilentlyContinue
    if ($msg) {
      Start-Process -FilePath $msg.Source -ArgumentList @("*", "/TIME:20", $text) -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null
    }
  } catch { }

  try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    $notify = New-Object System.Windows.Forms.NotifyIcon
    $notify.Icon = [System.Drawing.SystemIcons]::Warning
    $notify.Visible = $true
    $notify.BalloonTipTitle = $title
    $notify.BalloonTipText = $text
    $notify.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Warning
    $notify.ShowBalloonTip(12000)
    Start-Sleep -Milliseconds 800
    $notify.Dispose()
  } catch { }

  try {
    [console]::Beep(880, 280)
    [console]::Beep(660, 280)
  } catch { }
}

$paperHelperSource = @"
using System;
using System.Runtime.InteropServices;

public static class ZebraJobPaper {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
  public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
    public string dmDeviceName;
    public short dmSpecVersion;
    public short dmDriverVersion;
    public short dmSize;
    public short dmDriverExtra;
    public int dmFields;
    public short dmOrientation;
    public short dmPaperSize;
    public short dmPaperLength;
    public short dmPaperWidth;
    public short dmScale;
    public short dmCopies;
    public short dmDefaultSource;
    public short dmPrintQuality;
  }

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
  public struct JOB_INFO_2 {
    public int JobId;
    public IntPtr pPrinterName;
    public IntPtr pMachineName;
    public IntPtr pUserName;
    public IntPtr pDocument;
    public IntPtr pNotifyName;
    public IntPtr pDatatype;
    public IntPtr pPrintProcessor;
    public IntPtr pParameters;
    public IntPtr pDriverName;
    public IntPtr pDevMode;
    public IntPtr pStatus;
    public IntPtr pSecurityDescriptor;
    public int Status;
    public int Priority;
    public int Position;
    public int StartTime;
    public int UntilTime;
    public int TotalPages;
    public int Size;
    public short wYear;
    public short wMonth;
    public short wDayOfWeek;
    public short wDay;
    public short wHour;
    public short wMinute;
    public short wSecond;
    public short wMilliseconds;
    public int Time;
    public int PagesPrinted;
  }

  [DllImport("winspool.drv", CharSet = CharSet.Auto, SetLastError = true)]
  public static extern bool OpenPrinter(string pPrinterName, out IntPtr phPrinter, IntPtr pDefault);

  [DllImport("winspool.drv", SetLastError = true)]
  public static extern bool ClosePrinter(IntPtr hPrinter);

  [DllImport("winspool.drv", CharSet = CharSet.Auto, SetLastError = true)]
  public static extern bool GetJob(IntPtr hPrinter, int JobId, int Level, IntPtr pJob, int cbBuf, out int pcbNeeded);

  public static string Inspect(string printerName, int jobId) {
    IntPtr hPrinter;
    if (!OpenPrinter(printerName, out hPrinter, IntPtr.Zero)) {
      return "error=open";
    }
    try {
      int needed;
      GetJob(hPrinter, jobId, 2, IntPtr.Zero, 0, out needed);
      if (needed <= 0) return "error=size";
      IntPtr pJob = Marshal.AllocHGlobal(needed);
      try {
        int needed2;
        if (!GetJob(hPrinter, jobId, 2, pJob, needed, out needed2)) {
          return "error=getjob";
        }
        JOB_INFO_2 info = (JOB_INFO_2)Marshal.PtrToStructure(pJob, typeof(JOB_INFO_2));
        string document = info.pDocument == IntPtr.Zero ? "" : (Marshal.PtrToStringAuto(info.pDocument) ?? "");
        document = document.Replace(";", " ");
        int paper = 0;
        int width = 0;
        int height = 0;
        if (info.pDevMode != IntPtr.Zero) {
          DEVMODE dm = (DEVMODE)Marshal.PtrToStructure(info.pDevMode, typeof(DEVMODE));
          paper = dm.dmPaperSize;
          width = dm.dmPaperWidth;
          height = dm.dmPaperLength;
        }
        return string.Format("doc={0};paper={1};w={2};h={3};pages={4}", document, paper, width, height, info.TotalPages);
      } finally {
        Marshal.FreeHGlobal(pJob);
      }
    } finally {
      ClosePrinter(hPrinter);
    }
  }
}
"@

try {
  if (-not ("ZebraJobPaper" -as [type])) {
    Add-Type -TypeDefinition $paperHelperSource -Language CSharp -ErrorAction Stop
  }
} catch {
  Write-GuardLog "Falha ao carregar detector de papel: $($_.Exception.Message)"
}

function Get-GuardConfig {
  $paths = New-Object System.Collections.Generic.List[string]
  [void]$paths.Add($configFile)
  [void]$paths.Add((Join-Path $env:APPDATA "etiquetas-sallo\config.json"))
  [void]$paths.Add((Join-Path $env:APPDATA "Etiquetas Sallo\config.json"))

  Get-ChildItem -Path "C:\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    [void]$paths.Add((Join-Path $_.FullName "AppData\Roaming\etiquetas-sallo\config.json"))
    [void]$paths.Add((Join-Path $_.FullName "AppData\Roaming\Etiquetas Sallo\config.json"))
  }

  foreach ($path in $paths) {
    if (-not (Test-Path $path)) { continue }
    try {
      return Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch { }
  }

  return $null
}

function Get-WatchedPrinters {
  $config = Get-GuardConfig
  $printers = @()

  try {
    $installed = @(Get-CimInstance Win32_Printer -ErrorAction Stop)
  } catch {
    $installed = @()
  }

  $wantedName = ""
  $wantedAddress = ""
  $wantedHost = ""
  if ($config) {
    if ($config.printerName) { $wantedName = [string]$config.printerName }
    if ($config.printerAddress) { $wantedAddress = [string]$config.printerAddress }
    if ($wantedAddress -match '^(\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?$') {
      $wantedHost = $Matches[1]
    } elseif ($wantedAddress -match '^([^:]+):\d+$') {
      $wantedHost = $Matches[1]
    }
  }

  foreach ($printer in $installed) {
    $name = [string]$printer.Name
    $port = [string]$printer.PortName
    $driver = [string]$printer.DriverName
    $match = $false

    if ($wantedName -and ($name -eq $wantedName)) { $match = $true }
    if ($wantedAddress -and ($name -eq $wantedAddress)) { $match = $true }
    if ($wantedHost -and $port -and ($port -like "*$wantedHost*")) { $match = $true }
    if ($wantedHost -and ($name -like "*$wantedHost*")) { $match = $true }
    if ($wantedAddress -and $port -and ($port -like "*$wantedAddress*")) { $match = $true }
    if (-not $wantedName -and -not $wantedAddress -and ($name, $driver, $port -join " ") -match "zebra|zdesigner|zd220|zd230|zd420|zd621|gk420|gt800|zt") {
      $match = $true
    }

    if ($match) {
      $printers += $name
    }
  }

  return @($printers | Select-Object -Unique)
}

function Convert-PaperInfo {
  param([string]$Raw)

  $info = @{
    Document = ""
    PaperSize = 0
    Width = 0
    Height = 0
    Pages = 0
    Error = ""
  }

  if (-not $Raw) { return $info }

  foreach ($part in $Raw.Split(";")) {
    $pair = $part.Split("=", 2)
    if ($pair.Count -lt 2) { continue }
    $key = $pair[0]
    $value = $pair[1]
    switch ($key) {
      "doc" { $info.Document = $value }
      "paper" { $info.PaperSize = [int]($value -as [int]) }
      "w" { $info.Width = [int]($value -as [int]) }
      "h" { $info.Height = [int]($value -as [int]) }
      "pages" { $info.Pages = [int]($value -as [int]) }
      "error" { $info.Error = $value }
    }
  }

  return $info
}

function Test-IsA4Job {
  param($PaperInfo, [string]$Document)

  $a4Ids = 9, 10, 53, 55, 60, 68, 77
  if ($a4Ids -contains $PaperInfo.PaperSize) {
    return $true
  }

  $width = [Math]::Max([int]$PaperInfo.Width, 0)
  $height = [Math]::Max([int]$PaperInfo.Height, 0)
  if ($width -gt 0 -and $height -gt 0) {
    $longSide = [Math]::Max($width, $height)
    $shortSide = [Math]::Min($width, $height)
    if ($longSide -gt 0 -and $longSide -lt 1800) {
      return $false
    }
    if ($shortSide -ge 1900 -and $longSide -ge 2700) {
      return $true
    }
  }

  $text = ("{0} {1}" -f $Document, $PaperInfo.Document).ToLowerInvariant()
  if ($text -match "etiquetas sallo|conferencia sallo") {
    return $false
  }

  if ($text -match "microsoft word|microsoft excel|microsoft powerpoint|adobe|chrome|msedge|edge|firefox|acrobat|pdf") {
    return $true
  }

  return $false
}

function Remove-PrintJobSafe {
  param(
    [string]$PrinterName,
    [int]$JobId
  )

  $removed = $false

  try {
    Remove-PrintJob -PrinterName $PrinterName -ID $JobId -ErrorAction Stop
    $removed = $true
  } catch { }

  if (-not $removed) {
    try {
      Get-CimInstance Win32_PrintJob -ErrorAction Stop |
        Where-Object { $_.JobId -eq $JobId -or $_.Name -eq "$PrinterName,$JobId" -or $_.Name -eq "$PrinterName, $JobId" } |
        ForEach-Object {
          Invoke-CimMethod -InputObject $_ -MethodName Delete -ErrorAction SilentlyContinue | Out-Null
          $removed = $true
        }
    } catch { }
  }

  return $removed
}

function Get-JobIdFromPrinterJob {
  param($Job, [string]$PrinterName)

  if ($Job.JobId) { return [int]$Job.JobId }
  if ($Job.Id) { return [int]$Job.Id }

  $name = [string]$Job.Name
  if ($name -match ",\s*(\d+)$") {
    return [int]$Matches[1]
  }

  return 0
}

$warnedJobs = @{}

function Invoke-GuardCycle {
  $printers = Get-WatchedPrinters
  if (-not $printers.Count) {
    return
  }

  $jobs = @()
  try {
    $jobs += @(Get-PrintJob -ErrorAction SilentlyContinue)
  } catch { }

  try {
    $jobs += @(Get-CimInstance Win32_PrintJob -ErrorAction SilentlyContinue)
  } catch { }

  foreach ($job in $jobs) {
    $printerName = [string]($job.PrinterName)
    if (-not $printerName) {
      $rawName = [string]$job.Name
      if ($rawName -match "^(.*),\s*(\d+)$") {
        $printerName = $Matches[1].Trim()
      }
    }

    if (-not ($printers -contains $printerName)) {
      continue
    }

    $jobId = Get-JobIdFromPrinterJob -Job $job -PrinterName $printerName
    if ($jobId -le 0) { continue }

    $key = "$printerName|$jobId"
    if ($warnedJobs.ContainsKey($key)) { continue }

    $document = [string]($job.Document)
    if (-not $document) { $document = [string]$job.Name }

    $paperRaw = ""
    try {
      if ("ZebraJobPaper" -as [type]) {
        $paperRaw = [ZebraJobPaper]::Inspect($printerName, $jobId)
      }
    } catch {
      $paperRaw = "error=inspect"
    }

    $paperInfo = Convert-PaperInfo -Raw $paperRaw
    if (-not $paperInfo.Document) {
      $paperInfo.Document = $document
    }

    if (-not (Test-IsA4Job -PaperInfo $paperInfo -Document $document)) {
      continue
    }

    $warnedJobs[$key] = Get-Date
    $removed = Remove-PrintJobSafe -PrinterName $printerName -JobId $jobId
    Write-GuardLog "A4 bloqueado impressora='$printerName' job=$jobId doc='$document' paper=$($paperInfo.PaperSize) $($paperInfo.Width)x$($paperInfo.Height) removed=$removed"
    Show-A4Warning -PrinterName $printerName -Document $document
  }

  $limit = (Get-Date).AddMinutes(-20)
  foreach ($old in @($warnedJobs.Keys)) {
    if ($warnedJobs[$old] -lt $limit) {
      $warnedJobs.Remove($old)
    }
  }
}

Write-GuardLog "Guarda A4 iniciado ($taskName)."

while ($true) {
  try {
    Invoke-GuardCycle
  } catch {
    Write-GuardLog "Erro no ciclo: $($_.Exception.Message)"
  }
  Start-Sleep -Milliseconds 700
}
