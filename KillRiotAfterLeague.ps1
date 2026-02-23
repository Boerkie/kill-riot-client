Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Management

$script:leagueClientExe = @("LeagueClient.exe","LeagueClientUx.exe","LeagueClientUxRender.exe")
$script:riotKillExe = @("Riot Client.exe","RiotClientServices.exe","RiotClientUx.exe","RiotClientUxRender.exe")

$script:killWindowSeconds = 300
$script:logPath = Join-Path $PSScriptRoot "KillRiotAfterLeague.log"

$script:leaguePids = [hashtable]::Synchronized(@{})
$script:state = [hashtable]::Synchronized(@{ Paused=$false; LastLeagueExit=[datetime]::MinValue })

$script:msgQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()

function Log-Line([string]$level, [string]$message) {
  try { Add-Content -Path $script:logPath -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$level] $message" } catch { }
}
function Safe-Error([string]$context, $err) {
  Log-Line "ERR" ("${context}: " + $err.Exception.Message)
}
function Should-KillRiotNow {
  if ($script:leaguePids.Count -gt 0) { return $false }
  if ($script:state.LastLeagueExit -eq [datetime]::MinValue) { return $false }
  $age = (Get-Date) - $script:state.LastLeagueExit
  return ($age.TotalSeconds -ge 0 -and $age.TotalSeconds -le $script:killWindowSeconds)
}
function Kill-AllRiotClient([string]$reason) {
  try {
    foreach ($n in $script:riotKillExe) {
      Get-CimInstance Win32_Process -Filter "Name='$n'" -ErrorAction SilentlyContinue |
        ForEach-Object {
          $procId = [int]$_.ProcessId
          $_ | Invoke-CimMethod -MethodName Terminate | Out-Null
          Log-Line "ACT" "Killed $n (PID $procId) - $reason"
        }
    }
  } catch { Safe-Error "Kill-AllRiotClient failed" $_ }
}

# ---- Tray UI
$contextMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miStatus  = New-Object System.Windows.Forms.ToolStripMenuItem; $miStatus.Text  = "Show status"
$miOpenLog = New-Object System.Windows.Forms.ToolStripMenuItem; $miOpenLog.Text = "Open log"
$miKillNow = New-Object System.Windows.Forms.ToolStripMenuItem; $miKillNow.Text = "Kill Riot now"
$miPause   = New-Object System.Windows.Forms.ToolStripMenuItem; $miPause.Text   = "Pause"
$miExit    = New-Object System.Windows.Forms.ToolStripMenuItem; $miExit.Text    = "Exit"

$null = $contextMenu.Items.Add($miStatus)
$null = $contextMenu.Items.Add($miOpenLog)
$null = $contextMenu.Items.Add($miKillNow)
$null = $contextMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$null = $contextMenu.Items.Add($miPause)
$null = $contextMenu.Items.Add($miExit)

$notify = New-Object System.Windows.Forms.NotifyIcon
$iconPath = Join-Path $PSScriptRoot "killriot.ico"
if (Test-Path $iconPath) { $notify.Icon = New-Object System.Drawing.Icon($iconPath) }
else { $notify.Icon = [System.Drawing.SystemIcons]::Application }
$notify.Visible = $true

function Update-Tooltip {
  $armed = if (Should-KillRiotNow) { "Armed" } else { "NotArmed" }
  $text = "KillRiotAfterLeague L:$($script:leaguePids.Count) $armed"
  $notify.Text = $text.Substring(0, [Math]::Min(63, $text.Length))
}

$miOpenLog.Add_Click({ try { Start-Process notepad.exe $script:logPath } catch { } })
$miKillNow.Add_Click({ Kill-AllRiotClient "Manual" })
$miPause.Add_Click({
  $script:state.Paused = -not $script:state.Paused
  $miPause.Text = if ($script:state.Paused) { "Resume" } else { "Pause" }
  Log-Line "INF" (if ($script:state.Paused) { "Paused." } else { "Resumed." })
})
$miExit.Add_Click({ $uiForm.Close() })
$miStatus.Add_Click({
  $lastExit = if ($script:state.LastLeagueExit -eq [datetime]::MinValue) { "never" } else { $script:state.LastLeagueExit.ToString("yyyy-MM-dd HH:mm:ss") }
  $msg = "League tracked: $($script:leaguePids.Count)`nKill armed: $(Should-KillRiotNow)`nLast League exit: $lastExit"
  $notify.ShowBalloonTip(2500, "KillRiot status", $msg, [System.Windows.Forms.ToolTipIcon]::Info)
})

$notify.ContextMenuStrip = $contextMenu

# ---- WMI watchers (requires admin; if it fails, show why and exit)
try {
  $namesToWatch = @($script:leagueClientExe + $script:riotKillExe) | Sort-Object -Unique
  $startWhere = ($namesToWatch | ForEach-Object { "ProcessName='$_'" }) -join " OR "

  $startWatcher = New-Object System.Management.ManagementEventWatcher(
    New-Object System.Management.WqlEventQuery("SELECT * FROM Win32_ProcessStartTrace WHERE $startWhere")
  )
  $stopWatcher  = New-Object System.Management.ManagementEventWatcher(
    New-Object System.Management.WqlEventQuery("SELECT * FROM Win32_ProcessStopTrace")
  )

  Register-ObjectEvent -InputObject $startWatcher -EventName EventArrived -SourceIdentifier "ProcStart" -Action {
    if ($script:state.Paused) { return }
    try {
      $name = [string]$Event.SourceEventArgs.NewEvent.ProcessName
      $procId = [int]$Event.SourceEventArgs.NewEvent.ProcessID

      if ($script:leagueClientExe -contains $name) {
        $script:leaguePids[$procId] = $name
        $script:state.LastLeagueExit = [datetime]::MinValue
        Log-Line "INF" "League start: $name (PID $procId)"
        return
      }

      if (($script:riotKillExe -contains $name) -and (Should-KillRiotNow)) {
        Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        Log-Line "ACT" "Killed Riot start: $name (PID $procId)"
      }
    } catch { Safe-Error "ProcStart handler failed" $_ }
  } | Out-Null

  Register-ObjectEvent -InputObject $stopWatcher -EventName EventArrived -SourceIdentifier "ProcStop" -Action {
    if ($script:state.Paused) { return }
    try {
      $procId = [int]$Event.SourceEventArgs.NewEvent.ProcessID
      if ($script:leaguePids.ContainsKey($procId)) {
        $null = $script:leaguePids.Remove($procId)
        Log-Line "INF" "League stop PID $procId. Remaining=$($script:leaguePids.Count)"
        if ($script:leaguePids.Count -eq 0) {
          $script:state.LastLeagueExit = Get-Date
          Log-Line "INF" "League fully closed -> killing Riot."
          Kill-AllRiotClient "League closed"
        }
      }
    } catch { Safe-Error "ProcStop handler failed" $_ }
  } | Out-Null

  $startWatcher.Start()
  $stopWatcher.Start()
  Log-Line "INF" "WMI watchers started OK."
}
catch {
  Safe-Error "WMI watchers failed (run as admin)" $_
  [System.Windows.Forms.MessageBox]::Show(
    "KillRiotAfterLeague needs admin rights to subscribe to process start/stop events.`n`nRight-click the CMD installer and run as administrator.",
    "KillRiotAfterLeague",
    [System.Windows.Forms.MessageBoxButtons]::OK,
    [System.Windows.Forms.MessageBoxIcon]::Error
  ) | Out-Null
  exit 1
}

$uiForm = New-Object System.Windows.Forms.Form
$uiForm.ShowInTaskbar = $false
$uiForm.WindowState = 'Minimized'
$uiForm.Opacity = 0
$uiForm.Add_Shown({ $uiForm.Hide() })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({ try { Update-Tooltip } catch { } })
$timer.Start()

$uiForm.Add_FormClosing({
  try { Unregister-Event -SourceIdentifier "ProcStart" -ErrorAction SilentlyContinue } catch { }
  try { Unregister-Event -SourceIdentifier "ProcStop"  -ErrorAction SilentlyContinue } catch { }
  $notify.Visible = $false
  $notify.Dispose()
  Log-Line "INF" "Exited."
})

Update-Tooltip
[System.Windows.Forms.Application]::Run($uiForm)