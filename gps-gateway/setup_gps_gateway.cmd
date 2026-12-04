<# : batch portion
@echo off
REM ==========================================================================
REM  ONE FILE: double-click it on the school's always-on Windows PC.
REM  It links Traccar (free GPS software for 200+ tracker types) on this PC to
REM  the school's FIT School database, so trackers of ANY brand work.
REM  The batch part only starts PowerShell on the rest of this same file.
REM ==========================================================================
setlocal
set "FIT_ARG=%~1"
set "FIT_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ([IO.File]::ReadAllText($env:FIT_SELF))"
set "FIT_RC=%ERRORLEVEL%"
REM keep the window open when the file was double-clicked
if defined FIT_NOPAUSE goto :fit_end
echo %cmdcmdline% | findstr /i /c:"%~nx0" >nul && pause
:fit_end
endlocal & exit /b %FIT_RC%
#>

# ============================================================================
#  FIT School -- GPS gateway on this PC (2026-12-04).
#
#  Only for trackers that send to an IP address and port (GT06/Concox,
#  Teltonika, Coban, Queclink, most AIS-140 boxes ...). Phones and trackers
#  whose own platform can forward data to a web address need none of this.
#
#  WHAT IT DOES (safe to run again):
#    1. finds Traccar on this PC (if missing: opens the download page)
#    2. asks for the school's Supabase project and its GPS key
#       (GPS_INGEST_KEY), and checks with the school's GPS address that the
#       key is right -- nothing is changed if it is not
#    3. sets Traccar to send every position there (traccar.xml; the old file
#       is kept next to it), to accept trackers it does not know yet, and to
#       drop positions without a GPS fix
#    4. opens the tracker ports in the Windows firewall
#    5. restarts Traccar and shows what to set on the trackers
#
#  Test without changing anything: set FIT_DRYRUN=1 before running it.
#  (Tests also use FIT_TRACCAR_CONF = a traccar.xml to read, FIT_GPS_KEY.)
# ============================================================================

$ErrorActionPreference = 'Stop'
$dry = [bool]$env:FIT_DRYRUN
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Say([string]$t, [string]$c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Fail([string]$t) {
    Say ''
    Say $t 'Red'
    Say 'Fix that, then run this file again (it is safe to repeat).' 'Red'
    exit 1
}

Say ''
Say '  FIT School -- GPS gateway (Traccar) on this PC' 'Cyan'
if ($dry) { Say '  (DRY RUN: nothing is changed)' 'Yellow' }
Say ''

# ---- 0. administrator (traccar.xml is in Program Files; firewall; service) ----
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin -and -not $dry) {
    Say 'Windows asks for administrator rights now: click Yes. The setup continues in a new window.' 'Yellow'
    Start-Process -FilePath $env:FIT_SELF -Verb RunAs
    exit 0
}

# ---- 1. Traccar on this PC ----------------------------------------------------
$conf = $env:FIT_TRACCAR_CONF
if (-not $conf) {
    $dirs = @()
    $svc = Get-CimInstance Win32_Service -Filter "Name LIKE '%traccar%'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($svc -and $svc.PathName) {
        $exe = $svc.PathName.Trim()
        $exe = if ($exe.StartsWith('"')) { $exe.Split('"')[1] } else { $exe.Split(' ')[0] }
        $d = Split-Path $exe -Parent
        $dirs += $d; $dirs += (Split-Path $d -Parent)
    }
    $dirs += (Join-Path $env:ProgramFiles 'Traccar')
    if (${env:ProgramFiles(x86)}) { $dirs += (Join-Path ${env:ProgramFiles(x86)} 'Traccar') }
    foreach ($d in $dirs) {
        if (-not $d) { continue }
        $c = Join-Path $d 'conf\traccar.xml'
        if (Test-Path $c) { $conf = $c; break }
    }
}
if (-not $conf -or -not (Test-Path $conf)) {
    Say 'Traccar is not installed on this PC yet.' 'Yellow'
    Say '  1. The Traccar download page opens now: download the Windows version and install it'
    Say '     (Next, Next, Finish).'
    Say '  2. Then run this file again.'
    if (-not $dry) { Start-Process 'https://www.traccar.org/download/' }
    exit 1
}
$xml = [IO.File]::ReadAllText($conf)
if ($xml -notmatch '</properties>') { Fail "$conf does not look like a Traccar settings file." }
Say "Traccar settings: $conf" 'White'

# ---- 2. the school, its GPS key, and a check with its GPS address ------------
$in = $env:FIT_ARG
if (-not $in) {
    Say ''
    Say 'Paste the school''s Supabase project ref or address, e.g. https://abcdefghijklmnopqrst.supabase.co'
    $in = Read-Host 'Project'
}
$m = [regex]::Match("$in".Trim().ToLower(), '(?<![a-z0-9])([a-z]{20})(?![a-z0-9])')
if (-not $m.Success) { Fail "'$in' is not a Supabase project ref or address (a ref is 20 small letters)." }
$ref = $m.Groups[1].Value
Say "Project: $ref" 'White'

$key = $env:FIT_GPS_KEY
if (-not $key) {
    Say ''
    Say 'The school''s GPS key: the GPS_INGEST_KEY set on that Supabase project.'
    $sk = Read-Host 'GPS key (not shown while typing)' -AsSecureString
    $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sk))
}
$key = "$key".Trim()
if ($key.Length -lt 16) { Fail 'That key is shorter than 16 characters. Use the GPS_INGEST_KEY set on the school''s project.' }

$address = "https://$ref.supabase.co/functions/v1/gps-ingest"
Say 'Checking the key with the school''s GPS address...'
$code = 0
try {
    $r = Invoke-WebRequest -Uri $address -Method Post -UseBasicParsing -TimeoutSec 30 `
        -Headers @{ 'x-gps-key' = $key } -ContentType 'application/json' -Body '{"check":"fit-gps-gateway"}'
    $code = [int]$r.StatusCode
} catch {
    if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
}
$problem = switch ($code) {
    400 { $null } # the key is right; the check carries no position
    401 { 'The school''s GPS address says the key is WRONG. Use the GPS_INGEST_KEY set on that project.' }
    503 { 'GPS_INGEST_KEY is not set on that project yet. Set it first (see scripts\secret_keys_for_new_db.txt).' }
    404 { 'That project has no GPS address (gps-ingest). Install it first with supabase\deploy_school_functions.cmd.' }
    0   { 'No answer from the school''s GPS address. Check this PC''s internet.' }
    default { "Unexpected answer $code from the school's GPS address." }
}
if ($problem -and -not $dry) { Fail $problem }
if ($problem) { Say "  (dry run) $problem" 'Yellow' } else { Say 'The key is right.' 'Green' }

# ---- 3. traccar.xml -------------------------------------------------------------
$settings = [ordered]@{
    'forward.url'              = $address + '?key=' + [uri]::EscapeDataString($key)
    'forward.type'             = 'json'
    'forward.retry.enable'     = 'true'
    'database.registerUnknown' = 'true'
    'filter.enable'            = 'true'
    'filter.invalid'           = 'true'
    'filter.zero'              = 'true'
    'filter.duplicate'         = 'true'
}
# our earlier lines, and forward keys of older Traccar guides
$drop = @('forward.json', 'forward.enable', 'forward.header') + @($settings.Keys)
$new = [regex]::Replace($xml, '(?m)^[ \t]*<!-- FIT School GPS gateway.*?-->[ \t]*\r?\n', '')
foreach ($k in $drop) {
    $new = [regex]::Replace($new, '(?m)^[ \t]*<entry key=[''"]' + [regex]::Escape($k) + '[''"]>[^<]*</entry>[ \t]*\r?\n?', '')
}
$block = "    <!-- FIT School GPS gateway: positions go to the school's database (setup_gps_gateway.cmd $(Get-Date -Format yyyy-MM-dd)) -->`r`n"
foreach ($k in $settings.Keys) {
    $block += "    <entry key='$k'>" + [Security.SecurityElement]::Escape([string]$settings[$k]) + "</entry>`r`n"
}
$at = $new.LastIndexOf('</properties>')
$new = $new.Substring(0, $at) + $block + $new.Substring($at)
$utf8 = New-Object Text.UTF8Encoding $false
if ($dry) {
    $out = "$conf.dryrun.xml"
    [IO.File]::WriteAllText($out, $new, $utf8)
    Say "  (dry run) the new settings are in $out" 'Yellow'
} else {
    $backup = "$conf.before-fit-$(Get-Date -Format yyyyMMdd-HHmmss)"
    Copy-Item $conf $backup
    [IO.File]::WriteAllText($conf, $new, $utf8)
    Say "Traccar settings saved (the old file: $backup)." 'Green'
}

# ---- 4. tracker ports in the Windows firewall -----------------------------------
$lo = 5000; $hi = 5300
$def = Join-Path (Split-Path $conf -Parent) 'default.xml'
if (Test-Path $def) {
    # tracker protocols only (5000-5999): never the web page (web.port 8082)
    $ports = [regex]::Matches([IO.File]::ReadAllText($def), 'key=[''"][a-z0-9]+\.port[''"]>(\d+)<') |
        ForEach-Object { [int]$_.Groups[1].Value } | Where-Object { $_ -ge 5000 -and $_ -le 5999 }
    if ($ports) { $lo = ($ports | Measure-Object -Minimum).Minimum; $hi = ($ports | Measure-Object -Maximum).Maximum }
}
$range = "$lo-$hi"
if ($dry) {
    Say "  (dry run) would open TCP and UDP ports $range in the Windows firewall" 'Yellow'
} else {
    foreach ($p in 'TCP', 'UDP') {
        $name = "FIT School GPS gateway ($p)"
        Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        New-NetFirewallRule -DisplayName $name -Direction Inbound -Protocol $p -LocalPort $range -Action Allow | Out-Null
    }
    Say "Tracker ports $range are open in the Windows firewall." 'Green'
}

# ---- 5. restart Traccar, and what to do next ------------------------------------
$s = Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*traccar*' -or $_.DisplayName -like '*traccar*' } | Select-Object -First 1
if ($dry) {
    Say '  (dry run) would restart Traccar' 'Yellow'
} elseif ($s) {
    Restart-Service -Name $s.Name -Force
    Say 'Traccar restarted with the new settings.' 'Green'
} else {
    Say 'Restart this PC once, so Traccar starts with the new settings.' 'Yellow'
}

$ip = ''
try { $ip = (Invoke-WebRequest 'https://api.ipify.org' -UseBasicParsing -TimeoutSec 10).Content.Trim() } catch { }
Say ''
Say 'NEXT, FOR EACH TRACKER' 'Cyan'
Say '  1. Find its model at https://www.traccar.org/devices/ -- the PORT is shown there'
Say '     (e.g. Concox GT06N = 5023, Teltonika FMB920 = 5027, Coban TK103-2B = 5001).'
Say '  2. In the internet router, forward that port (TCP and UDP) to this PC.'
Say '     The connection needs a FIXED public IP: ask the internet provider.'
if ($ip) { Say "     This connection's public IP right now: $ip" 'White' }
Say '  3. Set the tracker (usually an SMS command from its manual) to that IP and port.'
Say '  4. In FIT School: Transport > Vehicles > GPS Devices -- add it with its IMEI;'
Say '     GPS Mapping -- put it on its bus.'
Say '  5. Check: open http://localhost:8082 on this PC (the first time, create the Traccar login).'
Say '     The tracker appears there when it connects; FIT School gets its positions at once.'
Say ''
Say 'This PC must stay on, with its internet. The GPS key is now in Traccar''s settings file: keep this PC private.' 'Yellow'
if ($dry) { Say 'Dry run finished: nothing was changed.' 'Yellow' }
exit 0
