# DSH session completion alert - native helper (Windows PowerShell 5.1)
# ASCII only: user-visible text arrives through state.json as UTF-8.
#
# Owns two topmost tool windows in the DSH desktop process tree:
#   1. a small blue dot anchored to the DSH taskbar button
#   2. a bottom-right completion popup with a click-through to the main window
#
# It polls state.json written by the Host plugin and writes status.json back.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class DshAlertNative {
  public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

  [StructLayout(LayoutKind.Sequential)]
  public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder text, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int command);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int index);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int index, int value);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

  public static IntPtr FindMainWindow(int processId) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((hWnd, lParam) => {
      uint owner;
      GetWindowThreadProcessId(hWnd, out owner);
      if (owner != (uint)processId) return true;
      StringBuilder cls = new StringBuilder(256);
      GetClassName(hWnd, cls, 256);
      if (cls.ToString() != "Chrome_WidgetWin_1") return true;
      StringBuilder title = new StringBuilder(512);
      GetWindowText(hWnd, title, 512);
      RECT rect;
      GetWindowRect(hWnd, out rect);
      int width = rect.Right - rect.Left;
      int height = rect.Bottom - rect.Top;
      string text = title.ToString();
      if (text.IndexOf("DeepSeek Harness", StringComparison.OrdinalIgnoreCase) >= 0 ||
          (text.Length > 0 && width > 400 && height > 300)) {
        found = hWnd;
        return false;
      }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}

[ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090")]
public class CTaskbarList {}

[ComImport, Guid("EA1AFB91-9E28-4B86-90E9-9E9F8A5EEFAF"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ITaskbarList3 {
  [PreserveSig] int HrInit();
  [PreserveSig] int AddTab(IntPtr hwnd);
  [PreserveSig] int DeleteTab(IntPtr hwnd);
  [PreserveSig] int ActivateTab(IntPtr hwnd);
  [PreserveSig] int SetActiveAlt(IntPtr hwnd);
  [PreserveSig] int MarkFullscreenWindow(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool fullscreen);
  [PreserveSig] int SetProgressValue(IntPtr hwnd, ulong completed, ulong total);
  [PreserveSig] int SetProgressState(IntPtr hwnd, int flags);
  [PreserveSig] int RegisterTab(IntPtr tab, IntPtr mdi);
  [PreserveSig] int UnregisterTab(IntPtr tab);
  [PreserveSig] int SetTabOrder(IntPtr tab, IntPtr before);
  [PreserveSig] int SetTabActive(IntPtr tab, IntPtr mdi, uint reserved);
  [PreserveSig] int ThumbBarAddButtons(IntPtr hwnd, uint count, IntPtr buttons);
  [PreserveSig] int ThumbBarUpdateButtons(IntPtr hwnd, uint count, IntPtr buttons);
  [PreserveSig] int ThumbBarSetImageList(IntPtr hwnd, IntPtr imageList);
  [PreserveSig] int SetOverlayIcon(IntPtr hwnd, IntPtr icon, [MarshalAs(UnmanagedType.LPWStr)] string description);
}

public static class DshTaskbarOverlay {
  public static int Set(IntPtr hwnd, IntPtr icon, string description) {
    ITaskbarList3 taskbar = (ITaskbarList3)new CTaskbarList();
    int hr = taskbar.HrInit();
    if (hr != 0) return hr;
    return taskbar.SetOverlayIcon(hwnd, icon, description);
  }
}

public static class DshBlur {
  public static Bitmap Blur(Bitmap source, int radius) {
    int width = source.Width;
    int height = source.Height;
    if (radius < 1) radius = 1;
    int window = radius * 2 + 1;
    Bitmap result = new Bitmap(width, height, PixelFormat.Format32bppArgb);
    BitmapData sourceData = source.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
    BitmapData targetData = result.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
    int stride = sourceData.Stride;
    byte[] input = new byte[stride * height];
    byte[] horizontal = new byte[stride * height];
    byte[] output = new byte[stride * height];
    Marshal.Copy(sourceData.Scan0, input, 0, input.Length);
    for (int y = 0; y < height; y++) {
      int row = y * stride;
      int blue = 0, green = 0, red = 0, alpha = 0;
      for (int k = -radius; k <= radius; k++) {
        int xx = Math.Min(width - 1, Math.Max(0, k));
        int index = row + xx * 4;
        blue += input[index]; green += input[index + 1]; red += input[index + 2]; alpha += input[index + 3];
      }
      for (int x = 0; x < width; x++) {
        int index = row + x * 4;
        horizontal[index] = (byte)(blue / window);
        horizontal[index + 1] = (byte)(green / window);
        horizontal[index + 2] = (byte)(red / window);
        horizontal[index + 3] = (byte)(alpha / window);
        int removeX = Math.Min(width - 1, Math.Max(0, x - radius));
        int addX = Math.Min(width - 1, Math.Max(0, x + radius + 1));
        int removeIndex = row + removeX * 4;
        int addIndex = row + addX * 4;
        blue += input[addIndex] - input[removeIndex];
        green += input[addIndex + 1] - input[removeIndex + 1];
        red += input[addIndex + 2] - input[removeIndex + 2];
        alpha += input[addIndex + 3] - input[removeIndex + 3];
      }
    }
    for (int x = 0; x < width; x++) {
      int blue = 0, green = 0, red = 0, alpha = 0;
      for (int k = -radius; k <= radius; k++) {
        int yy = Math.Min(height - 1, Math.Max(0, k));
        int index = yy * stride + x * 4;
        blue += horizontal[index]; green += horizontal[index + 1]; red += horizontal[index + 2]; alpha += horizontal[index + 3];
      }
      for (int y = 0; y < height; y++) {
        int index = y * stride + x * 4;
        output[index] = (byte)(blue / window);
        output[index + 1] = (byte)(green / window);
        output[index + 2] = (byte)(red / window);
        output[index + 3] = (byte)(alpha / window);
        int removeY = Math.Min(height - 1, Math.Max(0, y - radius));
        int addY = Math.Min(height - 1, Math.Max(0, y + radius + 1));
        int removeIndex = removeY * stride + x * 4;
        int addIndex = addY * stride + x * 4;
        blue += horizontal[addIndex] - horizontal[removeIndex];
        green += horizontal[addIndex + 1] - horizontal[removeIndex + 1];
        red += horizontal[addIndex + 2] - horizontal[removeIndex + 2];
        alpha += horizontal[addIndex + 3] - horizontal[removeIndex + 3];
      }
    }
    Marshal.Copy(output, 0, targetData.Scan0, output.Length);
    source.UnlockBits(sourceData);
    result.UnlockBits(targetData);
    return result;
  }

  public static Bitmap CreateNoise(int size, int alpha) {
    Random random = new Random(20261128);
    Bitmap noise = new Bitmap(size, size, PixelFormat.Format32bppArgb);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        int value = random.Next(0, alpha + 1);
        noise.SetPixel(x, y, Color.FromArgb(value, 255, 255, 255));
      }
    }
    return noise;
  }
}
"@ -ReferencedAssemblies System.Drawing

[void][DshAlertNative]::SetProcessDPIAware()

$script:statePath = [string]$env:DSH_ALERT_STATE
$script:statusPath = [string]$env:DSH_ALERT_STATUS
$script:parentPid = [int]$env:DSH_ALERT_PARENT_PID
$script:mutex = New-Object System.Threading.Mutex($false, 'Local\DshSessionCompletionAlert')
if (-not $script:mutex.WaitOne(0)) { exit 0 }
$script:scale = 1.0
$script:tick = 0
$script:count = 0
$script:windowVisible = $true
$script:mainHwnd = [IntPtr]::Zero
$script:electronPid = 0
$script:lastPopupId = -1
$script:popupQueue = New-Object System.Collections.Queue
$script:popupVisible = $false
$script:popupTitle = ''
$script:popupBody = ''
$script:popupHint = 'Session completed'
$script:popupBackdrop = $null
$script:captureExcluded = $false
$script:popupX = 0
$script:popupY = 0
$script:backdropRefreshes = 0

function Write-Log([string]$message) {
  try {
    if (-not $script:statusPath) { return }
    $log = Join-Path (Split-Path -Parent $script:statusPath) 'helper.log'
    $line = ('{0:o} {1}' -f (Get-Date), $message)
    [IO.File]::AppendAllText($log, $line + [Environment]::NewLine, (New-Object Text.UTF8Encoding($false)))
  } catch {
    # Logging must never take the helper down.
  }
}

function Write-Status {
  try {
    if (-not $script:statusPath) { return }
    $payload = [pscustomobject]@{
      windowVisible = [bool]$script:windowVisible
      windowFound = ($script:mainHwnd -ne [IntPtr]::Zero)
      overlayVisible = [bool]$script:overlayVisible
      captureExcluded = [bool]$script:captureExcluded
      backdropRefreshes = [int]$script:backdropRefreshes
      count = [int]$script:count
      helperPid = $PID
      updatedAt = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    } | ConvertTo-Json -Compress
    $temporary = $script:statusPath + '.tmp'
    [IO.File]::WriteAllText($temporary, $payload, (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $temporary -Destination $script:statusPath -Force
  } catch {
    # Status is advisory; the Host keeps its last known visibility.
  }
}

function Read-State {
  try {
    if (-not (Test-Path -LiteralPath $script:statePath)) { return $null }
    $text = [IO.File]::ReadAllText($script:statePath, [Text.Encoding]::UTF8)
    if (-not $text.Trim()) { return $null }
    return ($text | ConvertFrom-Json)
  } catch {
    return $null
  }
}

function Resolve-MainWindow {
  if ($script:mainHwnd -ne [IntPtr]::Zero -and [DshAlertNative]::IsWindow($script:mainHwnd)) {
    return $script:mainHwnd
  }
  $processes = Get-Process -Name 'DeepSeek Harness' -ErrorAction SilentlyContinue
  foreach ($process in $processes) {
    $handle = [DshAlertNative]::FindMainWindow([int]$process.Id)
    if ($handle -ne [IntPtr]::Zero) {
      $script:mainHwnd = $handle
      $script:electronPid = [int]$process.Id
      return $handle
    }
  }
  $script:mainHwnd = [IntPtr]::Zero
  $script:electronPid = 0
  return [IntPtr]::Zero
}

function Set-RoundedRegion($form, [int]$radius) {
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $width = $form.Width
  $height = $form.Height
  $diameter = [Math]::Max(2, $radius * 2)
  $path.AddArc(0, 0, $diameter, $diameter, 180, 90)
  $path.AddArc($width - $diameter, 0, $diameter, $diameter, 270, 90)
  $path.AddArc($width - $diameter, $height - $diameter, $diameter, $diameter, 0, 90)
  $path.AddArc(0, $height - $diameter, $diameter, $diameter, 90, 90)
  $path.CloseFigure()
  $form.Region = New-Object System.Drawing.Region($path)
}

function Set-NoActivate($form) {
  $handle = $form.Handle
  $style = [DshAlertNative]::GetWindowLong($handle, -20)
  $style = $style -bor 0x08000000 -bor 0x00000080
  [void][DshAlertNative]::SetWindowLong($handle, -20, $style)
}

function Open-MainWindow {
  $handle = Resolve-MainWindow
  if ($handle -eq [IntPtr]::Zero) { return }
  [void][DshAlertNative]::ShowWindow($handle, 9)
  [void][DshAlertNative]::SetWindowPos($handle, [IntPtr](-1), 0, 0, 0, 0, 0x0001 -bor 0x0002 -bor 0x0010)
  [void][DshAlertNative]::SetForegroundWindow($handle)
}

# ---------- taskbar overlay ----------

$dpiForm = New-Object System.Windows.Forms.Form
$null = $dpiForm.Handle
$script:scale = [double]$dpiForm.CreateGraphics().DpiX / 96.0
if ($script:scale -lt 1) { $script:scale = 1 }
$dpiForm.Dispose()

$script:overlayVisible = $false
$script:overlayInitialized = $false
$script:overlayHwnd = [IntPtr]::Zero
$script:overlayBitmap = New-Object System.Drawing.Bitmap 32, 32
$overlayGraphics = [System.Drawing.Graphics]::FromImage($script:overlayBitmap)
$overlayGraphics.Clear([System.Drawing.Color]::Transparent)
$overlayGraphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$overlayBlue = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 65, 118, 230))
$overlayWhite = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 2
$overlayGraphics.FillEllipse($overlayBlue, 3, 3, 26, 26)
$overlayGraphics.DrawEllipse($overlayWhite, 4, 4, 24, 24)
$overlayGraphics.Dispose()
$script:overlayHicon = $script:overlayBitmap.GetHicon()

function Set-Overlay([bool]$visible) {
  $main = Resolve-MainWindow
  if ($main -eq [IntPtr]::Zero) {
    $script:overlayVisible = $false
    return
  }
  if (-not $script:overlayInitialized -or $script:overlayHwnd -ne $main) {
    [void][DshTaskbarOverlay]::Set($main, [IntPtr]::Zero, '')
    $script:overlayInitialized = $true
    $script:overlayHwnd = $main
    $script:overlayVisible = $false
  }
  if ($visible) {
    if (-not $script:overlayVisible) {
      $hr = [DshTaskbarOverlay]::Set($main, $script:overlayHicon, 'DeepSeek Harness: conversation completed')
      if ($hr -eq 0) { $script:overlayVisible = $true }
    }
  } elseif ($script:overlayVisible) {
    [void][DshTaskbarOverlay]::Set($main, [IntPtr]::Zero, '')
    $script:overlayVisible = $false
  }
}

function Get-PopupBackdrop([int]$x, [int]$y, [int]$width, [int]$height) {
  try {
    $bitmap = [System.Drawing.Bitmap]::new($width, $height)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($x, $y, 0, 0, [System.Drawing.Size]::new($width, $height))
    $graphics.Dispose()
    $blurred = [DshBlur]::Blur($bitmap, [int](12 * $script:scale))
    $bitmap.Dispose()
    return $blurred
  } catch {
    Write-Log ('backdrop error: ' + $_.Exception.Message)
    return $null
  }
}

# ---------- popup form ----------

$popupForm = New-Object System.Windows.Forms.Form
$popupForm.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$popupForm.ShowInTaskbar = $false
$popupForm.TopMost = $true
$popupForm.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$popupForm.BackColor = [System.Drawing.Color]::FromArgb(32, 33, 36)
$script:popupWidth = [int](420 * $script:scale)
$script:popupHeight = [int](104 * $script:scale)
$popupForm.Size = New-Object System.Drawing.Size($script:popupWidth, $script:popupHeight)
$popupForm.Location = New-Object System.Drawing.Point(-3000, -3000)
try {
  $doubleBuffered = [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic')
  $doubleBuffered.SetValue($popupForm, $true)
} catch { }
$script:noiseBitmap = [DshBlur]::CreateNoise(96, 9)
$script:noiseBrush = New-Object System.Drawing.TextureBrush($script:noiseBitmap)
$script:noiseBrush.WrapMode = [System.Drawing.Drawing2D.WrapMode]::TileFlipXY
$popupForm.Add_Paint({
  param($sender, $eventArgs)
  try {
  $graphics = $eventArgs.Graphics
  $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $rect = [System.Drawing.Rectangle]::new(0, 0, ($script:popupWidth - 1), ($script:popupHeight - 1))
  $radius = [int](14 * $script:scale)
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $diameter = $radius * 2
  $path.AddArc($rect.X, $rect.Y, $diameter, $diameter, 180, 90)
  $path.AddArc($rect.Right - $diameter, $rect.Y, $diameter, $diameter, 270, 90)
  $path.AddArc($rect.Right - $diameter, $rect.Bottom - $diameter, $diameter, $diameter, 0, 90)
  $path.AddArc($rect.X, $rect.Bottom - $diameter, $diameter, $diameter, 90, 90)
  $path.CloseFigure()
  if ($script:popupBackdrop -ne $null) {
    $graphics.DrawImage($script:popupBackdrop, 0, 0, $script:popupWidth, $script:popupHeight)
    $tintRect = [System.Drawing.Rectangle]::new(0, 0, $script:popupWidth, $script:popupHeight)
    $tint = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
      $tintRect,
      [System.Drawing.Color]::FromArgb(150, 22, 23, 27),
      [System.Drawing.Color]::FromArgb(120, 10, 11, 14),
      [float]90
    )
    $graphics.FillPath($tint, $path)
    $graphics.FillPath($script:noiseBrush, $path)
  } else {
    $background = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(244, 32, 33, 36))
    $graphics.FillPath($background, $path)
  }
  $border = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(145, 255, 255, 255)), ([float](1.2 * $script:scale))
  $graphics.DrawPath($border, $path)
  $highlight = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(65, 255, 255, 255)), ([float](1.0 * $script:scale))
  $graphics.DrawLine($highlight, [float]$radius, [float](1.2 * $script:scale), [float]($script:popupWidth - $radius), [float](1.2 * $script:scale))
  $smallFont = New-Object System.Drawing.Font('Microsoft YaHei UI', [float](9 * $script:scale), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $titleFont = New-Object System.Drawing.Font('Microsoft YaHei UI', [float](13 * $script:scale), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $hintFont = New-Object System.Drawing.Font('Microsoft YaHei UI', [float](9 * $script:scale), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $muted = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(170, 176, 182))
  $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(245, 246, 248))
  $left = [int](32 * $script:scale)
  $graphics.DrawString('DeepSeek Harness', $smallFont, $muted, [float]$left, [float](16 * $script:scale))
  $graphics.DrawString($script:popupTitle, $titleFont, $white, [float]$left, [float](36 * $script:scale))
  $graphics.DrawString($script:popupHint, $hintFont, $muted, [float]$left, [float](72 * $script:scale))
  } catch {
    Write-Log ('popup paint error: ' + $_.Exception.Message + ' | ' + $_.InvocationInfo.PositionMessage + ' | ' + $_.ScriptStackTrace)
  }
})
$popupForm.Add_Click({
  Open-MainWindow
  $popupTimer.Stop()
  $backdropTimer.Stop()
  $popupForm.Hide()
  $script:popupVisible = $false
  if ($script:popupBackdrop -ne $null) {
    $script:popupBackdrop.Dispose()
    $script:popupBackdrop = $null
  }
})
$popupForm.Show()
$popupForm.Hide()
Set-NoActivate $popupForm
if ($env:DSH_ALERT_CAPTURE_EXCLUDE -ne '0') {
  $script:captureExcluded = [DshAlertNative]::SetWindowDisplayAffinity($popupForm.Handle, 0x00000011)
}

$popupTimer = New-Object System.Windows.Forms.Timer
$popupTimer.Interval = 6000
$popupTimer.Add_Tick({
  $popupTimer.Stop()
  $backdropTimer.Stop()
  $popupForm.Hide()
  $script:popupVisible = $false
  if ($script:popupBackdrop -ne $null) {
    $script:popupBackdrop.Dispose()
    $script:popupBackdrop = $null
  }
  Show-NextPopup
})

$backdropTimer = New-Object System.Windows.Forms.Timer
$backdropTimer.Interval = 140
$backdropTimer.Add_Tick({
  if (-not $script:popupVisible -or -not $script:captureExcluded) {
    $backdropTimer.Stop()
    return
  }
  $nextBackdrop = Get-PopupBackdrop $script:popupX $script:popupY $script:popupWidth $script:popupHeight
  if ($nextBackdrop -ne $null) {
    $oldBackdrop = $script:popupBackdrop
    $script:popupBackdrop = $nextBackdrop
    $script:backdropRefreshes += 1
    $popupForm.Invalidate()
    if ($oldBackdrop -ne $null) { $oldBackdrop.Dispose() }
  }
})

function Show-NextPopup {
  if ($script:popupVisible) { return }
  if ($script:popupQueue.Count -eq 0) { return }
  $item = $script:popupQueue.Dequeue()
  $script:popupTitle = [string]$item.title
  if (-not $script:popupTitle) { $script:popupTitle = 'Session completed' }
  $script:popupBody = [string]$item.body
  $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $x = $area.Right - $popupForm.Width - [int](18 * $script:scale)
  $y = $area.Bottom - $popupForm.Height - [int](18 * $script:scale)
  $script:popupX = $x
  $script:popupY = $y
  $popupForm.Location = New-Object System.Drawing.Point($x, $y)
  Set-RoundedRegion $popupForm ([int](12 * $script:scale))
  if ($script:popupBackdrop -ne $null) {
    $script:popupBackdrop.Dispose()
    $script:popupBackdrop = $null
  }
  $script:popupBackdrop = Get-PopupBackdrop $x $y $popupForm.Width $popupForm.Height
  $popupForm.Invalidate()
  $popupForm.Show()
  $popupForm.TopMost = $true
  [void][DshAlertNative]::SetWindowPos($popupForm.Handle, [IntPtr](-1), $x, $y, $popupForm.Width, $popupForm.Height, 0x0010)
  $script:popupVisible = $true
  $popupTimer.Start()
  if ($script:captureExcluded) { $backdropTimer.Start() }
}

# ---------- state pump ----------

function Update-Overlay {
  Set-Overlay ($script:count -gt 0 -and -not $script:windowVisible)
}

function Update-State {
  $state = Read-State
  if ($null -ne $state) {
    $nextCount = 0
    try { $nextCount = [int]$state.count } catch { $nextCount = 0 }
    if ($nextCount -lt 0) { $nextCount = 0 }
    if ($nextCount -ne $script:count) {
      $script:count = $nextCount
    }
    try {
      $hint = [string]$state.hint
      if ($hint) { $script:popupHint = $hint }
    } catch { }
    $items = @()
    try { if ($state.popups) { $items = @($state.popups) } } catch { $items = @() }
    if ($script:lastPopupId -lt 0) {
      $maximum = 0
      foreach ($item in $items) { if ([int]$item.id -gt $maximum) { $maximum = [int]$item.id } }
      $script:lastPopupId = $maximum
    } else {
      foreach ($item in $items) {
        $id = [int]$item.id
        if ($id -le $script:lastPopupId) { continue }
        $script:lastPopupId = $id
        $script:popupQueue.Enqueue($item)
      }
    }
  }
  $main = Resolve-MainWindow
  if ($main -eq [IntPtr]::Zero) {
    $script:windowVisible = $true
  } else {
    $visible = [DshAlertNative]::IsWindowVisible($main)
    $minimized = [DshAlertNative]::IsIconic($main)
    $script:windowVisible = [bool]($visible -and -not $minimized)
  }
  Update-Overlay
  if (-not $script:popupVisible) { Show-NextPopup }
  Write-Status
}

$tickTimer = New-Object System.Windows.Forms.Timer
$tickTimer.Interval = 500
$tickTimer.Add_Tick({
  $script:tick += 1
  try {
    if ($script:tick % 10 -eq 0) {
      $parent = Get-Process -Id $script:parentPid -ErrorAction SilentlyContinue
      if ($null -eq $parent) {
        $tickTimer.Stop()
        [System.Windows.Forms.Application]::ExitThread()
        return
      }
    }
    Update-State
  } catch {
    Write-Log ('tick error: ' + $_.Exception.Message)
  }
})

Write-Log 'helper starting'
Update-State
$tickTimer.Start()
[System.Windows.Forms.Application]::Run()
try { Set-Overlay $false } catch { }
Write-Log 'helper stopped'
try { $script:mutex.ReleaseMutex() } catch { }
