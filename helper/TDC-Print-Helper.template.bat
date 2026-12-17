@echo off
title TDC Print Helper
rem Double-click to run. Needs nothing installed (uses the PowerShell that is part of Windows).
rem Leave this window open while printing. Close it to stop the helper.
set "TDCBAT=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:TDCBAT); iex $s.Substring($s.IndexOf('#'+'==PS==#'))"
echo.
echo Helper stopped.
pause
exit /b
#==PS==#
$ErrorActionPreference = 'Stop'
$Origins = @('__ORIGINS__'.Split(',') | ForEach-Object { $_.Trim().TrimEnd('/') } | Where-Object { $_ })
$Port = 9101

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class RawPrinter {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public class DOCINFO {
    [MarshalAs(UnmanagedType.LPWStr)] public string pDocName;
    [MarshalAs(UnmanagedType.LPWStr)] public string pOutputFile;
    [MarshalAs(UnmanagedType.LPWStr)] public string pDataType;
  }
  [DllImport("winspool.drv", EntryPoint = "OpenPrinterW", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern bool OpenPrinter(string name, out IntPtr h, IntPtr defaults);
  [DllImport("winspool.drv", SetLastError = true)] static extern bool ClosePrinter(IntPtr h);
  [DllImport("winspool.drv", EntryPoint = "StartDocPrinterW", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern int StartDocPrinter(IntPtr h, int level, [In] DOCINFO di);
  [DllImport("winspool.drv", SetLastError = true)] static extern bool EndDocPrinter(IntPtr h);
  [DllImport("winspool.drv", SetLastError = true)] static extern bool StartPagePrinter(IntPtr h);
  [DllImport("winspool.drv", SetLastError = true)] static extern bool EndPagePrinter(IntPtr h);
  [DllImport("winspool.drv", SetLastError = true)] static extern bool WritePrinter(IntPtr h, byte[] buf, int count, out int written);

  public static void Send(string printer, byte[] bytes) {
    IntPtr h;
    if (!OpenPrinter(printer, out h, IntPtr.Zero))
      throw new Exception("Cannot open printer '" + printer + "' (Win32 error " + Marshal.GetLastWin32Error() + ")");
    try {
      var di = new DOCINFO { pDocName = "TDC label", pOutputFile = null, pDataType = "RAW" };
      if (StartDocPrinter(h, 1, di) == 0) throw new Exception("StartDocPrinter failed (Win32 error " + Marshal.GetLastWin32Error() + ")");
      try {
        if (!StartPagePrinter(h)) throw new Exception("StartPagePrinter failed (Win32 error " + Marshal.GetLastWin32Error() + ")");
        int written;
        if (!WritePrinter(h, bytes, bytes.Length, out written) || written != bytes.Length)
          throw new Exception("WritePrinter failed, wrote " + written + " of " + bytes.Length + " bytes (Win32 error " + Marshal.GetLastWin32Error() + ")");
        EndPagePrinter(h);
      } finally { EndDocPrinter(h); }
    } finally { ClosePrinter(h); }
  }
}
'@

function Get-Printers {
  @(Get-CimInstance Win32_Printer | ForEach-Object {
    [ordered]@{ Name = $_.Name; PortName = $_.PortName; DriverName = $_.DriverName; Default = [bool]$_.Default }
  })
}

function Send-Json($res, [int]$status, $obj) {
  $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $obj -Depth 5 -Compress))
  $res.StatusCode = $status
  $res.ContentType = 'application/json'
  $res.ContentLength64 = $bytes.Length
  $res.OutputStream.Write($bytes, 0, $bytes.Length)
  $res.Close()
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Prefixes.Add("http://localhost:$Port/")
try { $listener.Start() } catch {
  $other = $null
  try { $other = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/ping" -TimeoutSec 3 } catch {}
  if ($other -and $other.app -eq 'tdc-print-helper') {
    $same = (@($other.origins | Sort-Object) -join ',') -eq (@($Origins | Sort-Object) -join ',')
    if ($same) {
      Write-Host 'The print helper is ALREADY RUNNING on this PC (another window).' -ForegroundColor Green
      Write-Host 'Nothing more to do: close this window, go back to the web page and press "Refresh printers".'
    } else {
      Write-Host 'A print helper for a DIFFERENT web address is already running on this PC:' -ForegroundColor Yellow
      Write-Host ('  it allows: ' + ($other.origins -join ', '))
      Write-Host ('  this one allows: ' + ($Origins -join ', '))
      Write-Host 'Close the other helper window (or sign out/in), then run this file again.'
    }
  } else {
    Write-Host "Port $Port is in use by something that is not this helper." -ForegroundColor Red
    Write-Host 'Find it with:  netstat -ano | findstr :9101   then   tasklist /fi "PID eq <pid>"'
    Write-Host $_.Exception.Message
  }
  return
}
Write-Host "TDC Print Helper is running on http://127.0.0.1:$Port" -ForegroundColor Green
Write-Host "Allowed web page(s): $($Origins -join ', ')"
Write-Host 'Leave this window open while printing.'
Write-Host ''

while ($listener.IsListening) {
  $ctx = $listener.GetContext()
  $req = $ctx.Request; $res = $ctx.Response
  try {
    $origin = ([string]$req.Headers['Origin']).TrimEnd('/')
    if ($origin -and ($Origins -notcontains $origin)) {
      Send-Json $res 403 @{ error = "Origin $origin is not allowed. Download the helper again from the web page." }
      continue
    }
    if ($origin) {
      $res.Headers.Add('Access-Control-Allow-Origin', $origin)
      $res.Headers.Add('Vary', 'Origin')
      $res.Headers.Add('Access-Control-Allow-Methods', 'GET,POST,OPTIONS')
      $res.Headers.Add('Access-Control-Allow-Headers', 'content-type')
      $res.Headers.Add('Access-Control-Allow-Private-Network', 'true')
      $res.Headers.Add('Access-Control-Max-Age', '600')
    }
    $path = $req.Url.AbsolutePath
    if ($req.HttpMethod -eq 'OPTIONS') { $res.StatusCode = 204; $res.ContentLength64 = 0; $res.Close(); continue }

    if ($req.HttpMethod -eq 'GET' -and $path -eq '/ping') {
      Send-Json $res 200 @{ app = 'tdc-print-helper'; origins = $Origins }
    }
    elseif ($req.HttpMethod -eq 'GET' -and $path -eq '/printers') {
      Send-Json $res 200 @{ printers = (Get-Printers) }
    }
    elseif ($req.HttpMethod -eq 'POST' -and $path -eq '/print') {
      if (-not $origin) { Send-Json $res 403 @{ error = 'Missing Origin.' }; continue }
      if ($req.ContentLength64 -gt 1048576) { Send-Json $res 413 @{ error = 'Too large.' }; continue }
      $reader = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
      $body = $reader.ReadToEnd()
      try { $j = $body | ConvertFrom-Json } catch { Send-Json $res 400 @{ error = 'Bad JSON.' }; continue }
      if (-not $j.printer -or -not $j.data) { Send-Json $res 400 @{ error = 'printer and data are required.' }; continue }
      if (-not ((Get-Printers) | Where-Object { $_.Name -eq $j.printer })) {
        Send-Json $res 404 @{ error = "Printer ""$($j.printer)"" not found." }; continue
      }
      $bytes = [Text.Encoding]::GetEncoding(28591).GetBytes([string]$j.data)
      [RawPrinter]::Send([string]$j.printer, $bytes)
      Write-Host ("{0}  sent {1} bytes to {2}" -f (Get-Date -Format 'HH:mm:ss'), $bytes.Length, $j.printer)
      Send-Json $res 200 @{ ok = $true; bytes = $bytes.Length }
    }
    else { Send-Json $res 404 @{ error = 'Not found.' } }
  } catch {
    $msg = $_.Exception.Message
    Write-Host ("{0}  ERROR: {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg) -ForegroundColor Red
    try { Send-Json $res 500 @{ error = $msg } } catch {}
  }
}
