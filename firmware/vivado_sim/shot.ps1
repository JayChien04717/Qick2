# Starts Vivado with shot.tcl and saves its waveform window as PNG files. Only the Vivado window itself is captured.
param([string]$Vivado = "C:\Xilinx\Vivado\2023.1\bin\vivado.bat", [string[]]$Kinds = @("mux", "flux", "pfb", "spec", "sel", "rx", "m1m2"), [int]$Width = 2560, [int]$Height = 1440, [int]$Limit = 600, [string]$Work = "")
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System; using System.Collections.Generic; using System.Drawing; using System.Runtime.InteropServices; using System.Text;
public static class Win {
  delegate bool CB(IntPtr h, IntPtr p);
  [DllImport("user32.dll")] static extern bool EnumWindows(CB c, IntPtr p);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int c, uint f);
  [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public struct RECT { public int L, T, R, B; }
  public static List<string> List() { var o = new List<string>(); EnumWindows((h, p) => { if (IsWindowVisible(h)) { var s = new StringBuilder(300); GetWindowText(h, s, 300); uint id; GetWindowThreadProcessId(h, out id); if (s.Length > 0) o.Add(h.ToInt64() + "|" + id + "|" + s); } return true; }, IntPtr.Zero); return o; }
  public static void Size(IntPtr h, int w, int c) { ShowWindow(h, 4); SetWindowPos(h, new IntPtr(1), 0, 0, w, c, 0x10); }
  public static void Save(IntPtr h, string f, int x, int y, int w, int c) { RECT r; GetWindowRect(h, out r); using (var b = new Bitmap(r.R - r.L, r.B - r.T)) { using (var g = Graphics.FromImage(b)) { var dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); } b.Save(f + "_window.png"); using (var p = b.Clone(new Rectangle(x, y, w, c), b.PixelFormat)) p.Save(f + ".png"); } }
}
"@
[void][Win]::SetProcessDPIAware()
$here = Split-Path -Parent $MyInvocation.MyCommand.Path; if (-not $Work) { $Work = Join-Path $here "work" }; $work = (Resolve-Path $Work).Path; $img = Join-Path $work "png"
[void](New-Item -ItemType Directory -Force $img); Remove-Item "$work\shot.req", "$work\shot.end" -ErrorAction SilentlyContinue
$old = @(Get-Process vivado -ErrorAction SilentlyContinue | ForEach-Object Id)
Start-Process $Vivado -ArgumentList (@("-mode", "gui", "-nojournal", "-nolog", "-source", "$here\shot.tcl".Replace("\", "/"), "-tclargs") + $Kinds) -WorkingDirectory $work -WindowStyle Hidden
$t0 = Get-Date
while (-not (Test-Path "$work\shot.end") -and ((Get-Date) - $t0).TotalSeconds -lt $Limit) {
  Start-Sleep -Milliseconds 300
  if (-not (Test-Path "$work\shot.req")) { continue }
  Start-Sleep -Milliseconds 200; $name = (Get-Content "$work\shot.req").Trim()
  $mine = @(Get-Process vivado | Where-Object { $old -notcontains $_.Id } | ForEach-Object Id)
  $w = [Win]::List() | Where-Object { $mine -contains [int]$_.Split("|")[1] -and $_.Split("|")[2] -match "^Vivado 20" } | Select-Object -First 1
  if (-not $w) { "no Vivado window found"; [Win]::List() | Where-Object { $mine -contains [int]$_.Split("|")[1] }; continue }
  $p = [IntPtr][int64]$w.Split("|")[0]
  if ($name -eq "start") { [Win]::Size($p, $Width, $Height); Start-Sleep -Seconds 2 }
  [Win]::Save($p, "$img\$name", 752, 160, $Width - 772, $Height - 464); "saved $name"
  Remove-Item "$work\shot.req"
}
if (Test-Path "$work\shot.end") { "finished: " + (Get-Content "$work\shot.end") } else { "stopped after $Limit s" }
