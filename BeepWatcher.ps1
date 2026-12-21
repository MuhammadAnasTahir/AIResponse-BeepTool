# Beep Watcher: plays a short "beep-beep" (beep.wav) whenever a Claude desktop chat or
# Claude Code session finishes. See docs\design.md for how detection works.
param(
  [switch]$TestBeep,          # play the beep once and exit
  [int]$PollMs = 1000,
  [double]$BeepSeconds = 1.6,  # MP3 fallback only: the Wi-Fi tone beeps once per second, 1.6s = 2 beeps
  [double]$QuietSeconds = 3,    # finishes seen within this many seconds of a beep don't beep again
  [double]$ReminderMinutes = 2, # while Claude waits for your answer/approval, beep again this often...
  [int]$MaxReminders = 5,       # ...this many times at most
  [int]$ChatFreshSeconds = 120  # a chat's "reply finished" time older than this is an old refresh, not news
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
public static class Foreground {
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  public static int ProcessId() { uint pid; GetWindowThreadProcessId(GetForegroundWindow(), out pid); return (int)pid; }
}
"@

function Write-Log([string]$msg) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $msg
  try {
    if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 512KB) { Remove-Item $LogFile -Force }
    Add-Content -Path $LogFile -Value $line -Encoding utf8
  } catch {}
}

Add-Type -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, WindowsBase @"
using System;
using System.Collections.Generic;
using System.Windows.Automation;
public static class TabStrip {
  // Each Chrome window's tab strip, found once by walking Chrome's own UI (never web page contents).
  static readonly Dictionary<int, AutomationElement> Strips = new Dictionary<int, AutomationElement>();
  static readonly Condition IsTab = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem);

  public static List<string> Names(AutomationElement window) {
    int hwnd = window.Current.NativeWindowHandle;
    AutomationElement strip;
    if (Strips.TryGetValue(hwnd, out strip)) {
      try {
        var cached = Read(strip);
        if (cached.Count > 0) return cached;
      } catch (ElementNotAvailableException) { }
      Strips.Remove(hwnd);
    }
    var first = FindFirstTab(TreeWalker.ControlViewWalker, window, 0);
    if (first == null) return new List<string>();
    strip = TreeWalker.ControlViewWalker.GetParent(first);
    for (var p = strip; p != null && p != window; p = TreeWalker.ControlViewWalker.GetParent(p)) {
      if (p.Current.ControlType == ControlType.Tab) { strip = p; break; }
    }
    Strips[hwnd] = strip;
    return Read(strip);
  }
  static List<string> Read(AutomationElement strip) {
    var list = new List<string>();
    foreach (AutomationElement e in strip.FindAll(TreeScope.Descendants, IsTab)) {
      var n = e.Current.Name; if (!string.IsNullOrEmpty(n)) list.Add(n);
    }
    return list;
  }
  static AutomationElement FindFirstTab(TreeWalker w, AutomationElement e, int depth) {
    if (depth > 30) return null;
    for (var c = w.GetFirstChild(e); c != null; c = w.GetNextSibling(c)) {
      var t = c.Current.ControlType;
      if (t == ControlType.TabItem) return c;
      if (t == ControlType.Document) continue;   // skip web page contents
      var found = FindFirstTab(w, c, depth + 1);
      if (found != null) return found;
    }
    return null;
  }
}
"@
Add-Type @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
// Reads the Claude app's cached chat list (claude.ai IndexedDB blob: Blink envelope + raw Snappy + V8 values)
// and returns chat name -> last_settled_at (UTC), the moment that chat's latest reply finished.
public static class ChatList {
  static int Varint(byte[] b, ref int i) { int r = 0, s = 0; while (true) { byte x = b[i++]; r |= (x & 0x7f) << s; s += 7; if ((x & 0x80) == 0) return r; } }
  static byte[] Snappy(byte[] b, int i) {
    int n = Varint(b, ref i); var o = new byte[n]; int op = 0;
    while (i < b.Length && op < n) {
      int t = b[i++], k = t & 3;
      if (k == 0) {
        int ln = t >> 2;
        if (ln >= 60) { int nb = ln - 59; ln = 0; for (int q = 0; q < nb; q++) ln |= b[i + q] << (8 * q); i += nb; }
        ln += 1; Buffer.BlockCopy(b, i, o, op, ln); i += ln; op += ln;
      } else {
        int ln, off;
        if (k == 1) { ln = ((t >> 2) & 7) + 4; off = ((t >> 5) << 8) | b[i++]; }
        else if (k == 2) { ln = (t >> 2) + 1; off = b[i] | (b[i + 1] << 8); i += 2; }
        else { ln = (t >> 2) + 1; off = b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24); i += 4; }
        for (int q = 0; q < ln; q++) { o[op] = o[op - off]; op++; }
      }
    }
    return o;
  }
  static byte[] Decode(byte[] raw) {
    foreach (int start in new[] { 3, 2, 4 }) {
      try { var d = Snappy(raw, start); if (d.Length > 0 && d[0] == 0xFF) return d; } catch { }
    }
    return null;
  }
  static List<string> Tokens(byte[] d) {
    var toks = new List<string>(); int i = 0;
    while (i < d.Length) {
      byte tag = d[i];
      if (tag == 0x22 || tag == 0x63) {        // V8 one-byte ('"') or two-byte ('c') string
        int j = i + 1;
        try {
          int ln = Varint(d, ref j);
          if (ln > 0 && ln < 400 && j + ln <= d.Length && (tag == 0x22 || ln % 2 == 0)) {
            string s = tag == 0x22 ? Encoding.GetEncoding(28591).GetString(d, j, ln) : Encoding.Unicode.GetString(d, j, ln);
            bool ok = true; foreach (char ch in s) if (char.IsControl(ch)) { ok = false; break; }
            if (ok) { toks.Add(s); i = j + ln; continue; }
          }
        } catch { }
      }
      i++;
    }
    return toks;
  }
  // Returns null if the file is not a chat-list snapshot.
  public static Dictionary<string, DateTime> Read(string path) {
    byte[] raw;
    using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
      raw = new byte[fs.Length]; int n = 0; while (n < raw.Length) { int r = fs.Read(raw, n, raw.Length - n); if (r <= 0) break; n += r; }
    }
    var d = Decode(raw); if (d == null) return null;
    var t = Tokens(d);
    if (!t.Contains("last_settled_at")) return null;
    var res = new Dictionary<string, DateTime>();
    bool inChat = false; DateTime settled = DateTime.MinValue;
    for (int n = 0; n + 1 < t.Count; n++) {
      string x = t[n], nx = t[n + 1];
      if (x == "current_leaf_message_uuid") { inChat = true; settled = DateTime.MinValue; }
      else if (inChat && x == "last_settled_at" && nx.StartsWith("20")) {
        DateTime v; if (DateTime.TryParse(nx, null, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal, out v)) settled = v;
      }
      else if (inChat && x == "name") { if (settled != DateTime.MinValue) res[nx] = settled; inChat = false; }
    }
    return res;
  }
}
"@
# ---------- sound ----------
# beep.wav (made by tools\make_beep.py) is a fixed "beep-beep", played whole on its own thread, so it
# always sounds the same. Without it, the watcher falls back to the start of the MP3, cut by a timer.
$script:Wav = Join-Path $Here 'beep.wav'
$script:SoundPlayer = $null
if (Test-Path $script:Wav) { $script:SoundPlayer = New-Object System.Media.SoundPlayer $script:Wav; $script:SoundPlayer.Load() }
$script:Player = New-Object System.Windows.Media.MediaPlayer
$script:Player.Volume = 1.0
$script:StopTimer = New-Object System.Windows.Forms.Timer
$script:StopTimer.Interval = [int]($BeepSeconds * 1000)
$script:StopTimer.Add_Tick({ $script:StopTimer.Stop(); $script:Player.Stop() })
$script:LastBeep = [DateTime]::MinValue

function Invoke-Beep([switch]$Force) {
  # One reply can be seen twice (e.g. a claude.ai chat also shows "Running" in the desktop app).
  # Beeps closer together than this are merged into one.
  $now = [DateTime]::UtcNow
  if (-not $Force -and ($now - $script:LastBeep).TotalSeconds -lt $QuietSeconds) { Write-Log "(merged with previous beep)"; return }
  $script:LastBeep = $now
  if ($script:SoundPlayer) { $script:SoundPlayer.Play(); return }
  if (-not (Test-Path $Mp3)) { [System.Media.SystemSounds]::Exclamation.Play(); Write-Log "Sound file missing, played system sound"; return }
  $script:StopTimer.Stop()
  $script:Player.Open([uri]$Mp3)
  $script:Player.Position = [TimeSpan]::Zero
  $script:Player.Play()
  $script:StopTimer.Start()
}

if ($TestBeep) {
  if ($script:SoundPlayer) { $script:SoundPlayer.PlaySync(); return }
  Invoke-Beep -Force
  $end = (Get-Date).AddSeconds($BeepSeconds + 0.5)
  while ((Get-Date) -lt $end) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
  $script:Player.Close()
  return
}
# ---------- single instance ----------
$created = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\BeepWatcher.Claude', [ref]$created)
if (-not $created) { exit }

# The existing Startup shortcut launches this script directly. Start the companion
# here as well so it returns after sign-in. It has its own single-instance mutex.
$companion = Join-Path $Here 'ChatGPT solution\desktop.py'
$python = Get-Command pythonw.exe -ErrorAction SilentlyContinue
if ($python -and (Test-Path -LiteralPath $companion)) {
  Start-Process -FilePath $python.Source -ArgumentList ('"{0}"' -f $companion) -WindowStyle Hidden
}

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

# Labels a sidebar row shows when Claude is stuck until you act (a question, an approval).
$WaitingLabel = '^(Awaiting input|Awaiting approval|Needs (your )?(input|approval|permission|attention)|Waiting for (you|input|approval))\b'

$script:SeenLabels = New-Object 'System.Collections.Generic.HashSet[string]'
# Returns @{ Titles; Running; Waiting } (HashSets of row titles) for all Claude windows.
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
  $waiting = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($t in $titles) {
    foreach ($l in $links) {
      if (-not $l.StartsWith("$t ")) { continue }
      $status = $l.Substring($t.Length + 1)
      if ($status -eq 'Running' -or $status.StartsWith('Running ')) { [void]$running.Add($t); break }
      if ($status -match $WaitingLabel) { [void]$waiting.Add($t); break }
      $label = ($status -split ' ', 3)[0..1] -join ' '
      if ($label -and $script:SeenLabels.Add($label)) { Write-Log "Sidebar label seen: '$status'" }
    }
  }
  return @{ Titles = $titles; Running = $running; Waiting = $waiting }
}

# ---------- Claude desktop: sidebar "Running" labels ----------
$script:Prev = $null
function Get-DesktopFinished {
  $now = Read-Sidebar
  $prev = $script:Prev
  $script:Prev = $now
  if ($null -eq $prev) { if ($now.Running.Count) { Write-Log ("Running at start: " + ($now.Running -join ' | ')) }; return @() }

  foreach ($t in $now.Running) { if (-not $prev.Running.Contains($t)) { Write-Log "Started: $t" } }

  $finished = @()
  $lost = @()
  foreach ($t in $prev.Running) {
    if ($now.Running.Contains($t)) { continue }
    if ($now.Waiting.Contains($t)) { $finished += "$t (waiting for you)"; Set-Beeped $t }
    elseif ($now.Titles.Contains($t)) { $finished += $t; Set-Beeped $t } else { $lost += $t }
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
  return $finished
}

# ---------- Chrome: tab titles ----------
# claude.ai tabs: the "Claude Reply Tab Marker" extension puts "✅ " in front of the title when a reply ends.
# Claude in Chrome side panel: its tab group is named "⌛<name>" while it works, "<name>" when done.
$script:PrevChrome = $null
function Read-ChromeTabs {
  $ids = @(Get-Process chrome -ErrorAction SilentlyContinue | ForEach-Object Id)
  $names = New-Object System.Collections.Generic.List[string]
  if (-not $ids) { return $names }
  $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ClassNameProperty, 'Chrome_WidgetWin_1')
  foreach ($w in $AE::RootElement.FindAll($TS::Children, $cond)) {
    if ($ids -notcontains $w.Current.ProcessId) { continue }
    try { foreach ($n in [TabStrip]::Names($w)) { $names.Add($n) } } catch { }
  }
  return $names
}
function Get-ChromeFinished {
  $done = 0; $busy = 0; $doneNames = @()
  $busyGroups = New-Object 'System.Collections.Generic.HashSet[string]'
  $idleGroups = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($n in Read-ChromeTabs) {
    if ($n.StartsWith([string][char]0x2705)) { $done++; $doneNames += ($n.Substring(2) -replace ' [-–] Claude.*$', '') }   # ✅
    elseif ($n.StartsWith([string][char]0x23F3)) { $busy++ }                   # ⏳
    $m = [regex]::Match($n, 'Part of group (\u231B\s*)?(.+)$')                 # ⌛
    if ($m.Success) { if ($m.Groups[1].Success) { [void]$busyGroups.Add($m.Groups[2].Value) } else { [void]$idleGroups.Add($m.Groups[2].Value) } }
  }
  $now = @{ Done = $done; Busy = $busy; BusyGroups = $busyGroups; IdleGroups = $idleGroups }
  $prev = $script:PrevChrome
  $script:PrevChrome = $now
  if ($null -eq $prev) { return @() }

  $finished = @()
  if ($now.Busy -gt $prev.Busy) { Write-Log "Chrome: claude.ai tab started replying ($($now.Busy) busy)" }
  if ($now.Done -gt $prev.Done) { $finished += "claude.ai tab ($($now.Done - $prev.Done))"; foreach ($dn in $doneNames) { Set-Beeped $dn.Trim() } }
  foreach ($g in $now.BusyGroups) { if (-not $prev.BusyGroups.Contains($g)) { Write-Log "Chrome side panel started: $g" } }
  foreach ($g in $prev.BusyGroups) {
    if ($now.BusyGroups.Contains($g)) { continue }
    if ($now.IdleGroups.Contains($g)) { $finished += "Claude in Chrome: $g" } else { Write-Log "Chrome side panel group closed (no beep): $g" }
  }
  return $finished
}

# While a session waits for you (question / approval), beep again every $ReminderMinutes, up to $MaxReminders.
$script:Waits = @{}   # title -> @{ Since; Last; Count }
function Get-Reminders {
  if ($null -eq $script:Prev) { return @() }
  $now = [DateTime]::UtcNow
  $due = @()
  foreach ($t in @($script:Waits.Keys)) { if (-not $script:Prev.Waiting.Contains($t)) { $script:Waits.Remove($t) } }
  foreach ($t in $script:Prev.Waiting) {
    if (-not $script:Waits.ContainsKey($t)) { $script:Waits[$t] = @{ Since = $now; Last = $now; Count = 0 }; continue }
    $w = $script:Waits[$t]
    if ($w.Count -lt $MaxReminders -and ($now - $w.Last).TotalMinutes -ge $ReminderMinutes) {
      $w.Count++; $w.Last = $now
      $due += "$t still waiting for you ($([Math]::Floor(($now - $w.Since).TotalMinutes)) min $(($now - $w.Since).Seconds) s, reminder $($w.Count)/$MaxReminders)"
    }
  }
  return $due
}

# ---------- Claude desktop in the background: its Windows notifications ----------
# While Claude isn't the foreground window, Chromium stops updating what UI Automation sees, so the
# sidebar is frozen (measured 2026-12-21: a question asked while Chrome was in front only showed up
# when Claude came back). Claude does post a Windows notification in exactly that case ("Claude
# finished the response", "Claude is waiting for you", "needs your input"), and Windows stamps the
# time in this registry value. Claude's notifications are set to silent (no banner, no sound).
$NotifKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\com.squirrel.AnthropicClaude.claude'
function Get-ClaudeNotifTime { try { [int64](Get-ItemProperty $NotifKey -Name LastNotificationAddedTime -ErrorAction Stop).LastNotificationAddedTime } catch { [int64]0 } }
$script:LastNotif = Get-ClaudeNotifTime
$script:WasFg = $false
$script:Unattended = $null     # @{ Since; Last; Count } after a background beep, until Claude comes to the front

function Test-ClaudeForeground {
  $fp = [Foreground]::ProcessId()
  return [bool](Get-Process claude -ErrorAction SilentlyContinue | Where-Object Id -eq $fp)
}

# ---------- Claude Code hooks: signals.log ----------
# hooks\beep-signal.sh runs inside Claude Code on Stop, StopFailure, PreToolUse/PostToolUse(AskUserQuestion),
# PermissionRequest, Notification(permission_prompt) and UserPromptSubmit, and appends one line:
#   <unix time> <event> <session_id> <tool or notification type> <cwd>
# Hooks fire whether Claude is in front, behind other apps, or showing the Chat tab.
$SignalsFile = Join-Path $Here 'signals.log'
$script:SignalsPos = if (Test-Path $SignalsFile) { (Get-Item $SignalsFile).Length } else { 0 }
$script:HookWaits = @{}   # session_id -> @{ Since; Last; Count; Name }
function Get-HookSignals {
  $out = @()
  if (-not (Test-Path $SignalsFile)) { $script:SignalsPos = 0; return $out }   # deleted: start over when it comes back
  $len = (Get-Item $SignalsFile).Length
  if ($len -lt $script:SignalsPos) { $script:SignalsPos = 0 }          # file was cleared
  if ($len -eq $script:SignalsPos) { return $out }
  try {
    $fs = [IO.File]::Open($SignalsFile, 'Open', 'Read', 'ReadWrite')
    $fs.Position = $script:SignalsPos
    $text = (New-Object IO.StreamReader($fs)).ReadToEnd()
    $script:SignalsPos = $fs.Position; $fs.Close()
  } catch { return $out }
  foreach ($line in ($text -split "`n")) {
    $p = $line.Trim() -split ' ', 5
    if ($p.Count -lt 5) { continue }
    $event = $p[1]; $sid = $p[2]; $detail = $p[3]
    $name = Split-Path ($p[4] -replace '\\\\', '\') -Leaf
    $now = [DateTime]::UtcNow
    switch ($event) {
      { $_ -in 'Stop', 'StopFailure' } { $script:HookWaits.Remove($sid); $out += "Code: $name finished" }
      { $_ -in 'PermissionRequest', 'Notification' -or ($_ -eq 'PreToolUse' -and $detail -eq 'AskUserQuestion') } {
        $script:HookWaits[$sid] = @{ Since = $now; Last = $now; Count = 0; Name = $name }
        $out += "Code: $name waiting for you ($detail)"
      }
      { $_ -in 'UserPromptSubmit', 'PostToolUse' } { $script:HookWaits.Remove($sid) }
    }
  }
  return $out
}

# ---------- Claude chats: the app's cached chat list ----------
# The Claude app saves its chat list (the sidebar data) to IndexedDB as small compressed blob files, also
# while it is in the background or showing the Code tab. Each chat has last_settled_at: the moment its
# latest reply finished (measured 2026-12-21: written 1 s after the reply ended, with Claude behind Chrome).
# Beep when a chat's last_settled_at moves forward to a time within the last $ChatFreshSeconds (older
# values come from server refreshes of chats that finished long ago).
$ChatBlobDir = "$env:APPDATA\Claude\IndexedDB\https_claude.ai_0.indexeddb.blob"
$script:ChatSeenBlobs = New-Object 'System.Collections.Generic.HashSet[string]'
if (Test-Path $ChatBlobDir) { foreach ($b in [IO.Directory]::GetFiles($ChatBlobDir, '*', 'AllDirectories')) { [void]$script:ChatSeenBlobs.Add($b) } }
$script:ChatSettled = @{}   # chat name -> last_settled_at (UTC)
$script:RecentNames = @{}   # chat name -> UTC time it last beeped from any detector (avoids a 2nd beep for one reply)
function Set-Beeped([string]$name) { if ($name) { $script:RecentNames[$name] = [DateTime]::UtcNow } }
function Test-RecentlyBeeped([string]$name) { $w = $script:RecentNames[$name]; return ($null -ne $w -and ([DateTime]::UtcNow - $w).TotalSeconds -lt $ChatFreshSeconds) }
function Get-ChatFinished {
  $out = @()
  if (-not (Test-Path $ChatBlobDir)) { return $out }
  foreach ($b in [IO.Directory]::GetFiles($ChatBlobDir, '*', 'AllDirectories')) {
    if (-not $script:ChatSeenBlobs.Add($b)) { continue }
    $list = $null
    try { $list = [ChatList]::Read($b) } catch { continue }   # deleted already, or not a chat list
    if ($null -eq $list) { continue }
    $now = [DateTime]::UtcNow
    foreach ($name in $list.Keys) {
      $v = $list[$name]; $old = $script:ChatSettled[$name]
      $script:ChatSettled[$name] = $v
      # Later than what we knew by 5 s+ (a server refresh rewrites the same finish a moment later), recent,
      # and not already announced by the sidebar or a Chrome tab.
      if (($null -eq $old -or ($v - $old).TotalSeconds -ge 5) -and ($now - $v).TotalSeconds -lt $ChatFreshSeconds) {
        if (Test-RecentlyBeeped $name) { Write-Log "(chat list: $name finished, already beeped)" }
        else { $out += "Chat: $name finished"; Set-Beeped $name }
      }
    }
  }
  return $out
}

function Invoke-Poll {
  $isFg = Test-ClaudeForeground
  $live = $isFg -and $script:WasFg          # sidebar is only trustworthy once Claude has been in front a full poll
  $script:WasFg = $isFg

  $desktop = @(Get-DesktopFinished)          # always runs, to keep the sidebar baseline current
  if (-not $live -and $desktop.Count) { Write-Log ("(sidebar caught up, no beep: " + ($desktop -join ' | ') + ")"); $desktop = @() }
  $finished = $desktop + @(Get-ChromeFinished) + @(Get-HookSignals) + @(Get-ChatFinished)

  $n = Get-ClaudeNotifTime
  if ($n -gt $script:LastNotif) {
    $script:LastNotif = $n
    if (-not $isFg) {
      $finished += "Claude notification while in background"
      $now = [DateTime]::UtcNow
      $script:Unattended = @{ Since = $now; Last = $now; Count = 0 }
    }
  }
  if ($isFg) { $script:Unattended = $null }

  $reminders = @(Get-Reminders)
  foreach ($sid in @($script:HookWaits.Keys)) {
    $w = $script:HookWaits[$sid]; $now = [DateTime]::UtcNow
    if ($w.Count -lt $MaxReminders -and ($now - $w.Last).TotalMinutes -ge $ReminderMinutes) {
      $w.Count++; $w.Last = $now
      $reminders += "Code: $($w.Name) still waiting for you (reminder $($w.Count)/$MaxReminders)"
    }
  }
  if ($script:Unattended) {
    $u = $script:Unattended; $now = [DateTime]::UtcNow
    if ($u.Count -lt $MaxReminders -and ($now - $u.Last).TotalMinutes -ge $ReminderMinutes) {
      $u.Count++; $u.Last = $now
      $reminders += "Claude still waiting since $([Math]::Floor(($now - $u.Since).TotalMinutes)) min (reminder $($u.Count)/$MaxReminders)"
    }
  }
  if ($finished.Count) {
    Write-Log ("Finished -> BEEP: " + ($finished -join ' | '))
    Invoke-Beep
  } elseif ($reminders.Count) {
    Write-Log ("Reminder -> BEEP: " + ($reminders -join ' | '))
    $keep = $script:LastBeep; Invoke-Beep -Force; $script:LastBeep = $keep   # a reminder never hides a real finish
  }
}

# ---------- tray ----------
$icon = New-Object System.Windows.Forms.NotifyIcon
$icon.Icon = [System.Drawing.SystemIcons]::Information
$icon.Text = 'Beep Watcher: Claude desktop + Chrome'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Play test beep', $null, { Invoke-Beep -Force })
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
  try {
    $signal = [Threading.EventWaitHandle]::OpenExisting('Local\BeepTool.OpenAI.Stop')
    [void]$signal.Set()
    $signal.Dispose()
  } catch [Threading.WaitHandleCannotBeOpenedException] { }
  $icon.Visible = $false; $icon.Dispose()
  $script:Player.Close()
  if ($script:WeSetFlag) { [ScreenReaderFlag]::Set($false) }
  Write-Log "Watcher stopped"
  $script:Mutex.ReleaseMutex()
}
