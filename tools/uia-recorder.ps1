<#
  UI Automation recorder: logs what Windows can "see" inside chosen apps, once per interval, writing a
  snapshot to the log only when something changed. Use it to find a signal that flips when an AI app
  starts and stops replying: a button name, a sidebar label, a tab title.

  Examples
    # ChatGPT desktop + Chrome for 5 minutes, default filter
    powershell -STA -File tools\uia-recorder.ps1 -Processes ChatGPT,chrome -Seconds 300 -Out rec.log

    # everything with a name (noisy), to discover labels you don't know yet
    powershell -STA -File tools\uia-recorder.ps1 -Processes ChatGPT -Match '.' -Out all.log

  Notes
    - Chromium/Electron apps expose their web content only when accessibility is on. The Claude desktop
      app needs the Windows "screen reader present" flag (see BeepWatcher.ps1, ScreenReaderFlag). Chrome
      turns it on by itself when queried.
    - The log lists [process][ControlType] 'Name' lines. Long names (> MaxName chars) are skipped.
#>
param(
  [string[]]$Processes = @('claude', 'chrome'),
  [int]$Seconds = 300,
  [int]$IntervalMs = 1500,
  [string]$Match = '(?i)^stop|running|awaiting|responding|generating|thinking|working|unread|cancel|\u231B|\u23F3|\u2705',
  [switch]$TabsAlways,          # also log every TabItem name (Chrome tab strip), whatever -Match says
  [int]$MaxName = 160,
  [string]$Out = 'uia-recording.log'
)
$Processes = @($Processes | ForEach-Object { $_ -split ',' } | Where-Object { $_ })   # "-File" passes "a,b" as one string
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$AE = [System.Windows.Automation.AutomationElement]
$CT = [System.Windows.Automation.ControlType]
$TS = [System.Windows.Automation.TreeScope]
$Any = [System.Windows.Automation.Condition]::TrueCondition

"" | Out-File $Out -Encoding utf8
$sw = [Diagnostics.Stopwatch]::StartNew()
$last = ''
while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
  $pids = @{}
  foreach ($pn in $Processes) { foreach ($p in Get-Process $pn -ErrorAction SilentlyContinue) { $pids[$p.Id] = $pn } }
  $lines = New-Object System.Collections.Generic.List[string]
  foreach ($w in $AE::RootElement.FindAll($TS::Children, $Any)) {
    $pn = $pids[$w.Current.ProcessId]; if (-not $pn) { continue }
    $lines.Add("[$pn][WINDOW] '$($w.Current.Name)'")
    try {
      foreach ($x in $w.FindAll($TS::Descendants, $Any)) {
        $c = $x.Current; $n = $c.Name
        if (-not $n -or $n.Length -gt $MaxName) { continue }
        $isTab = $c.ControlType -eq $CT::TabItem
        if (($TabsAlways -and $isTab) -or $n -match $Match) {
          $lines.Add("[$pn][$($c.ControlType.ProgrammaticName.Replace('ControlType.',''))] '$n'")
        }
      }
    } catch { }
  }
  $now = ($lines | Sort-Object -Unique) -join "`n"
  if ($now -ne $last) {
    "--- {0:HH:mm:ss} (t={1:N0}s)`n{2}" -f (Get-Date), $sw.Elapsed.TotalSeconds, $now | Out-File $Out -Append -Encoding utf8
    $last = $now
  }
  Start-Sleep -Milliseconds $IntervalMs
}
