<# : batch portion
@echo off
REM ==========================================================================
REM  ONE FILE: double-click it (or run: supabase\deploy_school_functions.cmd <project-ref>)
REM  It puts the FIT School server side on a NEW Supabase project: every Edge
REM  Function the desktop and parent apps call, and their keys.
REM  The batch part only starts PowerShell on the rest of this same file.
REM ==========================================================================
setlocal
set "FIT_ROOT=%~dp0.."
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
#  FIT School -- server side of a NEW Supabase project, in one go.
#
#  WHAT IT DOES (about 1-2 minutes; safe to run again):
#    1. asks for the project (its ref, or its https://<ref>.supabase.co address)
#    2. signs in to Supabase the first time on a PC (a browser opens; use the
#       account that owns the schools' projects)
#    3. installs every Edge Function (licence and PC code requests, password
#       reset SMS, parent app OTP, online payments, GPS, transport crew app)
#    4. sends the keys:
#         DEVICE_CODE_ENC_KEY  read from the app (lib\config\device_code_key.dart)
#         BULKSMS_*            Forgot Password by SMS -- asked once, then kept in
#                              scripts\secrets.env (git never takes that file)
#         RESEND_API_KEY, GPS_INGEST_KEY, PAYTM_*  only if in scripts\secrets.env
#       Key values are never shown.
#    5. checks that every function answers.
#
#  It does NOT touch the database: build that first with school_complete_setup.sql.
#  Needs the Supabase CLI on the PC (supabase --version).
#  Test without installing anything: set FIT_DRYRUN=1 before running it.
#
#  History: one command since 2026-12-01 ("edge functions and secret key its
#  take long time for new institution"); one file, asks for the project and
#  the SMS keys, checks the result, since 2026-12-03 ("easy way to deploy edge
#  function and secrets to new supabase give single file").
# ============================================================================

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = (Resolve-Path $env:FIT_ROOT).Path
Set-Location $root
$dry = [bool]$env:FIT_DRYRUN

function Say([string]$t, [string]$c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Fail([string]$t) {
    Say ''
    Say $t 'Red'
    Say 'Fix that, then run this file again (it is safe to repeat).' 'Red'
    exit 1
}

# Functions the apps call with the app's key, and those called with no
# Supabase token (payment gateway callbacks, browser back from paying, the
# payment sweep, GPS trackers, the crew app's OTP and photo upload -- they
# check their own crew token -- and parent-push, which sends only the parents'
# bus alerts already queued) -- the second group goes on with --no-verify-jwt.
$withKey = @('request-activation-code', 'request-device-code', 'send-password-reset-otp', 'parent-otp',
             'pay-create', 'pay-status', 'pg-test', 'create-paytm-order', 'get-paytm-payment')
$noToken = @('pay-webhook', 'pay-return', 'pay-sweep', 'paytm-webhook', 'gps-ingest', 'crew-otp', 'crew-upload', 'parent-push')

Say ''
Say '  FIT School -- server setup for a new Supabase project' 'Cyan'
if ($dry) { Say '  (DRY RUN: nothing is installed or sent)' 'Yellow' }
Say ''

# ---- 1. the project ---------------------------------------------------------
$in = $env:FIT_ARG
if (-not $in) {
    Say 'Paste the project ref or its address, e.g. https://abcdefghijklmnopqrst.supabase.co'
    $in = Read-Host 'Project'
}
$m = [regex]::Match("$in".Trim().ToLower(), '(?<![a-z0-9])([a-z]{20})(?![a-z0-9])')
if (-not $m.Success) { Fail "'$in' is not a Supabase project ref or address (a ref is 20 small letters)." }
$ref = $m.Groups[1].Value
Say "Project: $ref" 'White'

# ---- 2. Supabase CLI and sign-in -------------------------------------------
if (-not (Get-Command supabase -ErrorAction SilentlyContinue)) {
    Fail ('The Supabase CLI is not installed on this PC. Install it once ' +
          '(https://supabase.com/docs/guides/cli -- e.g. "scoop install supabase"), then run this again.')
}
foreach ($f in $withKey + $noToken) {
    if (-not (Test-Path (Join-Path $root "supabase\functions\$f\index.ts"))) { Fail "The function folder supabase\functions\$f is missing from this copy of the project." }
}

Say 'Checking the Supabase sign-in...'
$list = (& supabase projects list 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) {
    Say 'Not signed in to Supabase on this PC yet. A browser opens: sign in with the account that owns the schools'' projects.' 'Yellow'
    & supabase login
    if ($LASTEXITCODE -ne 0) { Fail 'The Supabase sign-in did not finish.' }
    $list = (& supabase projects list 2>&1 | Out-String)
}
if ($list -notmatch $ref) {
    Fail ("The Supabase account signed in on this PC cannot see project $ref. Check the ref, " +
          'or sign in with the right account: run "supabase logout", then this file again.')
}
Say 'Signed in; the project is in this account.' 'Green'

# ---- 3. the functions --------------------------------------------------------
function Deploy([string]$title, [string[]]$names, [string[]]$extra) {
    Say ''
    Say $title 'Cyan'
    $a = @('functions', 'deploy') + $names + $extra + @('--project-ref', $ref, '--use-api', '--jobs', '4')
    if ($dry) { Say ('  would run: supabase ' + ($a -join ' ')); return }
    & supabase @a
    if ($LASTEXITCODE -ne 0) { Fail 'Installing the functions stopped with an error (see above).' }
}
Deploy '1/3  Functions the apps call' $withKey @()
Deploy '2/3  Functions called by payment gateways, the payment sweep, GPS trackers and the crew app' $noToken @('--no-verify-jwt')

# ---- 4. the keys -------------------------------------------------------------
Say ''
Say '3/3  Keys' 'Cyan'
$keys = [ordered]@{}
$dart = Join-Path $root 'lib\config\device_code_key.dart'
if (Test-Path $dart) {
    $k = Select-String -Path $dart -Pattern "base64Key\s*=\s*'([^']+)'" | Select-Object -First 1
    if ($k -and $k.Matches[0].Groups[1].Value.Length -ge 20) { $keys['DEVICE_CODE_ENC_KEY'] = $k.Matches[0].Groups[1].Value }
}
if (-not $keys.Contains('DEVICE_CODE_ENC_KEY')) { Say '  The PC-code key was not found in lib\config\device_code_key.dart: Activate This PC requests will go by email only.' 'Yellow' }

$envFile = Join-Path $root 'scripts\secrets.env'
if (Test-Path $envFile) {
    foreach ($l in Get-Content $envFile) {
        if ($l -match '^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(\S.*?)\s*$' -and $Matches[1] -ne 'DEVICE_CODE_ENC_KEY') { $keys[$Matches[1]] = $Matches[2] }
    }
}

# Phone notifications for parents (parent-push): the Firebase project's key file,
# saved as scripts\fcm_service_account.json (never in git), sent as one base64 line.
$fcmFile = Join-Path $root 'scripts\fcm_service_account.json'
if (Test-Path $fcmFile) {
    $raw = Get-Content $fcmFile -Raw
    $ok = $false
    try { $j = $raw | ConvertFrom-Json; $ok = [bool]($j.project_id -and $j.client_email -and "$($j.private_key)" -match 'PRIVATE KEY') } catch { }
    if ($ok) { $keys['FCM_SERVICE_ACCOUNT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($raw)) }
    else { Say '  scripts\fcm_service_account.json is not a Firebase key file: parents get the bus alerts only in the app''s list.' 'Yellow' }
} elseif (-not $keys.Contains('FCM_SERVICE_ACCOUNT')) {
    Say '  No Firebase key (scripts\fcm_service_account.json): parents get the bus alerts only in the app''s list, not on the phone.' 'Yellow'
}

# Forgot Password by SMS: ask once, keep in scripts\secrets.env for the next school.
# The SMS text is FIT School's on the approved DLT template 1407161157481665461
# ("Thanks for Choosing {#var#}. OTP for {#var#} User Account creation is:
# {#var#}.") from sender TBSTEC -- Enter takes those two.
$sms = @('BULKSMS_USER', 'BULKSMS_PASSWORD')
if (-not $dry -and @($sms | Where-Object { -not $keys.Contains($_) }).Count -gt 0) {
    Say '  Forgot Password by SMS needs the BulkSMSGateway account (the same one the other schools use).' 'Yellow'
    $ans = Read-Host '  Type it now? Y = yes, Enter = skip (SMS password reset stays off)'
    if ($ans -match '^\s*[yY]') {
        $u = Read-Host '  SMS user'
        $sp = Read-Host '  SMS password (not shown while typing)' -AsSecureString
        $p = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sp))
        $s = Read-Host '  Sender ID (Enter = TBSTEC)'
        if (-not "$s".Trim()) { $s = 'TBSTEC' }
        $t = Read-Host '  DLT template ID (Enter = 1407161157481665461, the FIT School OTP template)'
        if (-not "$t".Trim()) { $t = '1407161157481665461' }
        if ($u -and $p -and $s -and $t) {
            $new = [ordered]@{ BULKSMS_USER = $u.Trim(); BULKSMS_PASSWORD = $p; BULKSMS_SENDER = $s.Trim(); BULKSMS_TEMPLATE_ID = $t.Trim() }
            foreach ($e in $new.GetEnumerator()) { $keys[$e.Key] = $e.Value }
            # keep them for the next school: fill the lines of secrets.env (made from the template if missing)
            $src = $envFile
            if (-not (Test-Path $src)) { $src = Join-Path $root 'scripts\secrets.env.example' }
            $lines = New-Object System.Collections.Generic.List[string]
            if (Test-Path $src) { foreach ($l in Get-Content $src) { $lines.Add($l) } }
            foreach ($e in $new.GetEnumerator()) {
                $i = -1
                for ($j = 0; $j -lt $lines.Count; $j++) { if ($lines[$j] -match ('^\s*' + $e.Key + '\s*=')) { $i = $j; break } }
                if ($i -ge 0) { $lines[$i] = "$($e.Key)=$($e.Value)" } else { $lines.Add("$($e.Key)=$($e.Value)") }
            }
            [IO.File]::WriteAllLines($envFile, $lines.ToArray(), (New-Object Text.UTF8Encoding $false))
            Say '  Kept in scripts\secrets.env for the next school.' 'Green'
        } else {
            Say '  The SMS user and password were not both typed: skipped, SMS password reset stays off.' 'Yellow'
        }
    }
}

if ($keys.Count -eq 0) {
    Say '  No keys to send.' 'Yellow'
} else {
    $names = ($keys.Keys | ForEach-Object { $_ }) -join ', '
    if ($dry) {
        Say "  would send $($keys.Count) key(s): $names"
    } else {
        $tmp = Join-Path $env:TEMP ('fit_keys_' + [guid]::NewGuid().ToString('N') + '.env')
        try {
            $out = @($keys.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" })
            [IO.File]::WriteAllLines($tmp, [string[]]$out, (New-Object Text.UTF8Encoding $false))
            & supabase secrets set --env-file $tmp --project-ref $ref
            $rc = $LASTEXITCODE
        } finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
        if ($rc -ne 0) { Fail 'Sending the keys stopped with an error (see above).' }
        Say "  Sent $($keys.Count) key(s): $names" 'Green'
    }
}

# ---- 5. check: every function answers -------------------------------------
Say ''
Say 'Checking that every function answers...' 'Cyan'
$missing = @()
$noAnswer = @()
foreach ($f in $withKey + $noToken) {
    try {
        $null = Invoke-WebRequest -Uri "https://$ref.supabase.co/functions/v1/$f" -Method Options -UseBasicParsing -TimeoutSec 20
    } catch {
        $r = $_.Exception.Response
        if ($null -eq $r) { $noAnswer += $f; continue }
        $body = ''
        try { $body = (New-Object IO.StreamReader($r.GetResponseStream())).ReadToEnd() } catch { }
        if ([int]$r.StatusCode -eq 404 -and $body -match 'Requested function was not found') { $missing += $f }
    }
}
$all = ($withKey + $noToken).Count
if ($missing.Count -gt 0) {
    if ($dry) { Say "  Not installed yet ($($missing.Count) of $all): $($missing -join ', ')" 'Yellow' }
    else { Fail "These functions are still missing: $($missing -join ', ')" }
} elseif ($noAnswer.Count -gt 0) {
    Say "  No answer (internet?) from: $($noAnswer -join ', ')" 'Yellow'
} else {
    Say "  All $all functions answer." 'Green'
}

Say ''
if ($dry) { Say 'Dry run finished: nothing was installed or sent.' 'Yellow'; exit 0 }
Say "Done: the server side of $ref is ready." 'Green'
Say 'Still in the app / database, once per school:'
Say '  - online payments: in the app, Setup > Payment Gateways'
Say '  - parent app OTP SMS: its SMS account is saved in the database (parent_sms_setup), not here'
Say '    (the crew app''s OTP uses the same one)'
exit 0
