# A long-lived reader avoids starting PowerShell or compiling UIA on every poll.
# The parent requests each sample over stdin. Closing that pipe ends the reader.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$ae = [System.Windows.Automation.AutomationElement]
$scope = [System.Windows.Automation.TreeScope]::Descendants
$button = New-Object System.Windows.Automation.PropertyCondition(
    $ae::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
$cache = New-Object System.Windows.Automation.CacheRequest
$cache.Add($ae::NameProperty)
while ($null -ne [Console]::ReadLine()) {
    $rows = @()
    foreach ($p in @(Get-Process -Name 'ChatGPT','ChatGPT Classic' -ErrorAction SilentlyContinue)) {
        try {
            if ($p.MainWindowHandle -eq [IntPtr]::Zero) { continue }
            $window = $ae::FromHandle($p.MainWindowHandle)
            $cache.Push()
            try { $buttons = $window.FindAll($scope, $button) } finally { $cache.Pop() }
            $busy = $false
            $ready = $false
            $replies = 0
            foreach ($item in $buttons) {
                switch -Regex ($item.Cached.Name) {
                    '^Read aloud$' { $replies++ }
                    '^Stop( generating| streaming| response| responding)?$' { $busy = $true }
                    '^(Send( prompt| message)?|Copy( response| message)?|Good response|Read aloud|Start voice mode|Use voice mode)$' { $ready = $true }
                }
            }
            if ($busy -or $ready) {
                $rows += [pscustomobject]@{window=$p.MainWindowHandle.ToInt64(); classic=($p.Name -like '*Classic*' -or $p.Path -like '*OpenAI.ChatGPT-Desktop_*'); busy=$busy; replies=$replies}
            }
        } catch { } # Windows can disappear during enumeration.
    }
    [Console]::WriteLine((ConvertTo-Json -InputObject @($rows) -Compress))
}
