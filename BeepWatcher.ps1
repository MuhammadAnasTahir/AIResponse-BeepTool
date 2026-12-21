# Beep Watcher: plays two beeps of the Wi-Fi tone whenever a Claude desktop chat or
# Claude Code session finishes. See docs\design.md for how detection works.
param(
  [switch]$TestBeep,          # play the beep once and exit
  [int]$PollMs = 1000,
  [double]$BeepSeconds = 1.6   # the Wi-Fi tone beeps once per second (0s, 1s, 2s, 3s): 1.6s = 2 beeps
)

$ErrorActionPreference = 'Stop'
$Here    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Mp3     = Join-Path $Here 'Wifi Beep Beep Ringtone.mp3'
$LogFile = Join-Path $Here 'watcher.log'

Add-Type -AssemblyName PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes

Add-Type @"
using System; using System.Runtime.InteropServices;
public static class ScreenReaderFlag {
  [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint u, IntPtr p, uint f);
  [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint u, out bool p, uint f);
  public static bool Get() { bool v; SystemParametersInfo(0x46, 0, out v, 0); return v; }
  // SPIF_SENDCHANGE only: the change is not saved and is gone after a restart.
  public static void Set(bool on) { SystemParametersInfo(0x47, on ? 1u : 0u, IntPtr.Zero, 2); }
}
"@

function Write-Log([string]$msg) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $msg
  try {
    if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 512KB) { Remove-Item $LogFile -Force }
    Add-Content -Path $LogFile -Value $line -Encoding utf8
  } catch {}
}

# ---------- sound ----------
$script:Player = New-Object System.Windows.Media.MediaPlayer
$script:Player.Volume = 1.0
$script:StopTimer = New-Object System.Windows.Forms.Timer
$script:StopTimer.Interval = [int]($BeepSeconds * 1000)
$script:StopTimer.Add_Tick({ $script:StopTimer.Stop(); $script:Player.Stop() })

function Invoke-Beep {
  if (-not (Test-Path $Mp3)) { [System.Media.SystemSounds]::Exclamation.Play(); Write-Log "Sound file missing, played system sound"; return }
  $script:StopTimer.Stop()
  $script:Player.Open([uri]$Mp3)
  $script:Player.Position = [TimeSpan]::Zero
  $script:Player.Play()
  $script:StopTimer.Start()
}

if ($TestBeep) {
  Invoke-Beep
  $end = (Get-Date).AddSeconds($BeepSeconds + 0.5)
  while ((Get-Date) -lt $end) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
  $script:Player.Close()
  return
}

# ---------- single instance ----------
$created = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\BeepWatcher.Claude', [ref]$created)
if (-not $created) { exit }

# ---------- accessibility flag ----------
$script:WeSetFlag = $false
if (-not [ScreenReaderFlag]::Get()) { [ScreenReaderFlag]::Set($true); $script:WeSetFlag = $true }

# ---------- sidebar reading ----------
$AE  = [System.Windows.Automation.AutomationElement]
$CT  = [System.Windows.Automation.ControlType]
$TS  = [System.Windows.Automation.TreeScope]
$CondRows = New-Object System.Windows.Automation.OrCondition(
  (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Button)),
  (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Hyperlink)))

function Get-ClaudeWindows {
  $ids = @(Get-Process claude -ErrorAction SilentlyContinue | ForEach-Object Id)
  if (-not $ids) { return @() }
  $out = @()
  $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ClassNameProperty, 'Chrome_WidgetWin_1')
  foreach ($w in $AE::RootElement.FindAll($TS::Children, $cond)) {
    if ($ids -contains $w.Current.ProcessId) { $out += $w }
  }
  return $out
}

# Returns @{ Titles = HashSet; Running = HashSet } for all Claude windows.
function Read-Sidebar {
  $titles  = New-Object 'System.Collections.Generic.HashSet[string]'
  $running = New-Object 'System.Collections.Generic.HashSet[string]'
  $links = New-Object System.Collections.Generic.List[string]
  foreach ($w in Get-ClaudeWindows) {
    try {
      foreach ($e in $w.FindAll($TS::Descendants, $CondRows)) {
        $n = $e.Current.Name
        if (-not $n) { continue }
        if ($e.Current.ControlType -eq $CT::Button) {
          if ($n.StartsWith('More options for ')) { [void]$titles.Add($n.Substring(17)) }
        } else { $links.Add($n) }
      }
    } catch { }   # window closed mid-read
  }
  foreach ($t in $titles) {
    $prefix = "$t Running"
    foreach ($l in $links) { if ($l -eq $prefix -or $l.StartsWith("$prefix ")) { [void]$running.Add($t); break } }
  }
  return @{ Titles = $titles; Running = $running }
}

$script:Prev = $null
function Invoke-Poll {
  $now = Read-Sidebar
  $prev = $script:Prev
  $script:Prev = $now
  if ($null -eq $prev) { if ($now.Running.Count) { Write-Log ("Running at start: " + ($now.Running -join ' | ')) }; return }

  foreach ($t in $now.Running) { if (-not $prev.Running.Contains($t)) { Write-Log "Started: $t" } }

  $finished = @()
  $lost = @()
  foreach ($t in $prev.Running) {
    if ($now.Running.Contains($t)) { continue }
    if ($now.Titles.Contains($t)) { $finished += $t } else { $lost += $t }
  }

  if ($lost.Count) {
    # Either the chat was renamed as it finished, or the sidebar was switched/hidden.
    $common = 0; foreach ($t in $prev.Titles) { if ($now.Titles.Contains($t)) { $common++ } }
    $base = [Math]::Max(1, [Math]::Min($prev.Titles.Count, $now.Titles.Count))
    $newIdle = @($now.Titles | Where-Object { -not $prev.Titles.Contains($_) -and -not $now.Running.Contains($_) })
    if ($common / $base -ge 0.6 -and $newIdle.Count -gt 0) {
      $n = [Math]::Min($lost.Count, $newIdle.Count)
      for ($i = 0; $i -lt $n; $i++) { $finished += "$($lost[$i]) -> renamed $($newIdle[$i])" }
      $lost = @($lost | Select-Object -Skip $n)
    }
    foreach ($t in $lost) { Write-Log "Out of view (no beep): $t" }
  }

  if ($finished.Count) {
    Write-Log ("Finished -> BEEP: " + ($finished -join ' | '))
    Invoke-Beep
  }
}

# ---------- tray ----------
$icon = New-Object System.Windows.Forms.NotifyIcon
$icon.Icon = [System.Drawing.SystemIcons]::Information
$icon.Text = 'Beep Watcher: listening to Claude'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Play test beep', $null, { Invoke-Beep })
[void]$menu.Items.Add('Open log', $null, { if (Test-Path $LogFile) { Start-Process notepad.exe $LogFile } })
[void]$menu.Items.Add('-')
[void]$menu.Items.Add('Quit', $null, { [System.Windows.Forms.Application]::Exit() })
$icon.ContextMenuStrip = $menu
$icon.Visible = $true

$poll = New-Object System.Windows.Forms.Timer
$poll.Interval = $PollMs
$script:Busy = $false
$poll.Add_Tick({
  if ($script:Busy) { return }
  $script:Busy = $true
  try { Invoke-Poll } catch { Write-Log "Poll error: $($_.Exception.Message)" } finally { $script:Busy = $false }
})

Write-Log "Watcher started (screen reader flag set by watcher: $script:WeSetFlag)"
$poll.Start()
try {
  [System.Windows.Forms.Application]::Run()
} finally {
  $poll.Stop()
  $icon.Visible = $false; $icon.Dispose()
  $script:Player.Close()
  if ($script:WeSetFlag) { [ScreenReaderFlag]::Set($false) }
  Write-Log "Watcher stopped"
  $script:Mutex.ReleaseMutex()
}
