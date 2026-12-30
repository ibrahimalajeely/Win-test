# Windows smoke test for the installers (fake data only). ASCII-only source on purpose.
param([string]$Ed = 'base', [string]$Pkg, [string]$Out)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
New-Item -ItemType Directory -Force $Out | Out-Null
$log = Join-Path $Out 'results.txt'
$script:fail = 0
function W($m) { Add-Content $log $m -Encoding UTF8; Write-Host $m }
function Ok($c, $m) { if ($c) { W "PASS $m" } else { W "FAIL $m"; $script:fail++ } }
function Info($m) { W "INFO $m" }
function U($b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
Set-Content $log ("== " + [Environment]::OSVersion.VersionString + " | edition: $Ed") -Encoding UTF8
$NAME_WH = U '2YXYrtiy2YYg2KfZhNin2K7Yqtio2KfYsQ=='      # fake warehouse name
$NAME_PE = U '2LLYqNmI2YYg2YjZh9mF2Yo='                  # fake customer name
$NAME_IT = U '2YXYp9iv2Kkg2KrYrNix2YrYqNmK2Kk='          # fake item name

$T = @{
  base = @{ Dir = 'Qistas-Host'; Setup = 'Qistas-SQL-Setup.exe'; Client = 'Qistas-Client-Setup.exe'; Reg = 'Qistas-SQL'; Key = 'Qistas'; Cfg = 'dbconfig.txt'; CReg = 'QistasClient'; Root = 'Qistas'; CPort = 18799 }
  inst = @{ Dir = 'Qistas-Installments-Host'; Setup = 'Qistas-SQL-Setup.exe'; Client = 'Qistas-Client-Setup.exe'; Reg = 'QistasInst-SQL'; Key = 'QistasInst'; Cfg = 'dbconfig-inst.txt'; CReg = 'QistasInstClient'; Root = 'QistasInst'; CPort = 18798 }
  reps = @{ Dir = 'Qistas-Reps-Host'; Setup = 'Qistas-Reps-SQL-Setup.exe'; Client = 'Qistas-Reps-Client-Setup.exe'; Reg = 'QistasReps-SQL'; Key = 'QistasReps'; Cfg = 'dbconfig-reps.txt'; CReg = 'QistasRepsClient'; Root = 'QistasReps'; CPort = 18797 }
}[$Ed]
$DbMain = $T.Root           # the single official database name of this edition
$DbUpg = $T.Root + 'Upg'    # database used only in the upgrade phase
$new = Join-Path $Pkg ("new\" + $T.Dir); $old = Join-Path $Pkg ("old\" + $T.Dir)
$inst = Join-Path $env:LOCALAPPDATA ("Programs\" + $T.Reg); $state = Join-Path $env:LOCALAPPDATA $T.Key
$docs = Join-Path ([Environment]::GetFolderPath('MyDocuments')) ($T.Key + '-Data')
$cdir = Join-Path $env:LOCALAPPDATA ("Programs\" + $T.CReg)
$curl = "$env:WINDIR\System32\curl.exe"
$tmp = Join-Path $env:TEMP 'qwt'; New-Item -ItemType Directory -Force $tmp | Out-Null
$script:tok = ''; $script:port = 0

function Port { foreach ($p in ([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object { $_.Port })) { if ($p -ge 18765 -and $p -le 18774) { return $p } }; return 0 }
function Listening($p) { return [bool]([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object { $_.Port -eq $p }) }
function Tok($p) { $pg = (& $curl -s --max-time 5 "http://127.0.0.1:$p/") -join "`n"; if ($pg -match 'var T="([0-9a-f]{20,})"') { return $Matches[1] }; return '' }
function WaitPort($sec) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.Elapsed.TotalSeconds -lt $sec) { $p = Port; if ($p) { $script:port = $p; $script:tok = Tok $p; return $p }; Start-Sleep -Milliseconds 250 }; return 0 }
function WaitTcp($p, $sec) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.Elapsed.TotalSeconds -lt $sec) { if (Listening $p) { return $true }; Start-Sleep -Milliseconds 250 }; return $false }
function C { & $curl -s --max-time 120 -H "X-QS: $($script:tok)" @args }
function Code($url, $extra) { $a = @('-s', '-o', "$tmp\x", '-w', '%{http_code}', '--max-time', '60') + $extra + @($url); return (& $curl @a) }
function Sql($q) {
  $cn = New-Object System.Data.SqlClient.SqlConnection('Server=(localdb)\MSSQLLocalDB;Integrated Security=true;Initial Catalog=master;Connection Timeout=60'); $cn.Open()
  $cm = $cn.CreateCommand(); $cm.CommandText = $q; $cm.CommandTimeout = 120; $r = @(); $rd = $cm.ExecuteReader()
  while ($rd.Read()) { $r += , @(0..($rd.FieldCount - 1) | ForEach-Object { $rd.GetValue($_) }) }; $rd.Close(); $cn.Close(); return $r
}
function DropDb($n) { try { $null = Sql "IF DB_ID('$n') IS NOT NULL BEGIN ALTER DATABASE [$n] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$n]; END" } catch { Info "drop $n : $($_.Exception.Message)" } }
function InstExe { $f = Get-ChildItem $inst -Filter *.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($f) { return $f.FullName }; return '' }
function KillHost {
  Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and ($_.Path -like "$inst\*" -or $_.Path -like "$cdir\*") } | Stop-Process -Force -ErrorAction SilentlyContinue
  $sw = [Diagnostics.Stopwatch]::StartNew(); while ((Port) -and $sw.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 250 }; Start-Sleep 1
}
function RunSetup($exe, $a, $logname) {
  $lf = Join-Path $env:TEMP $logname; Remove-Item $lf -ErrorAction SilentlyContinue
  $p = Start-Process $exe -ArgumentList $a -PassThru
  if (-not $p.WaitForExit(150000)) { W "setup did not finish in 150s (a dialog is probably waiting): killed"; Stop-Process -Id $p.Id -Force; $script:fail++ }
  if (Test-Path $lf) { Get-Content $lf -Encoding UTF8 | ForEach-Object { W "  setup-log: $_" } }
  return $p.ExitCode
}
function StartHost($tag) {
  $exe = InstExe; if (-not $exe) { return 0 }
  Remove-Item (Join-Path $state 'last-error.txt') -ErrorAction SilentlyContinue
  $script:hp = Start-Process $exe -ArgumentList '/nowindow' -PassThru -WorkingDirectory $inst
  $p = WaitPort 60
  if (-not $p) {
    Info "host did not open a port in 60s (a dialog may be waiting). exited=$($script:hp.HasExited)"
    if (Test-Path "$state\last-error.txt") { Info ("last-error: " + (Get-Content "$state\last-error.txt" -Raw -Encoding UTF8)) }
  }
  if (Test-Path "$state\start-log.txt") { Copy-Item "$state\start-log.txt" (Join-Path $Out "$Ed-$tag-start-log.txt") -Force }
  return $p
}
function Ver($f) { try { return [Reflection.AssemblyName]::GetAssemblyName($f).Version.ToString(2) } catch { return '?' } }
function FixedDrives { Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -match '^[A-Z]:\\$' -and (New-Object IO.DriveInfo $_.Root).DriveType -eq 'Fixed' } | ForEach-Object { $_.Root } }
function SaveSql($sql, $base, $extra) {
  [IO.File]::WriteAllText("$tmp\w.sql", $sql, (New-Object Text.UTF8Encoding($false)))
  return (C -H 'X-QS-Tool: 1' -w '|http=%{http_code}' @extra --data-binary "@$tmp\w.sql" "http://127.0.0.1:$($script:port)/api/save?base=$base")
}
function Rev { try { return [int]((C "http://127.0.0.1:$($script:port)/api/rev") | ConvertFrom-Json).rev } catch { return -1 } }
$seed = "BEGIN;DELETE FROM warehouses;DELETE FROM persons;DELETE FROM items;INSERT INTO warehouses (id,name) VALUES (1,'$NAME_WH');INSERT INTO persons (id,name,type) VALUES (1,'$NAME_PE','customer');INSERT INTO items (code,name,grp,w_iqd) VALUES ('T1','$NAME_IT','G',1500);COMMIT;"

# ---------- environment ----------
$ld = Get-Command sqllocaldb -ErrorAction SilentlyContinue
if ($ld) { $ld = $ld.Source } else { $ld = Get-ChildItem 'C:\Program Files\Microsoft SQL Server\*\Tools\Binn\SqlLocalDB.exe' -ErrorAction SilentlyContinue | Select-Object -Last 1 -ExpandProperty FullName }
W "localdb tool: $ld"
if ($ld) { & $ld create MSSQLLocalDB 2>&1 | Out-Null; & $ld start MSSQLLocalDB 2>&1 | ForEach-Object { W "  $_" } }
try { $v = Sql "SELECT @@VERSION"; Ok ($v.Count -eq 1) ('SQL Server answers: ' + (($v[0][0] -split "`n")[0])) } catch { Ok $false "SQL Server answers: $($_.Exception.Message)" }
W ("fixed drives: " + ((FixedDrives) -join ' '))
foreach ($f in @($new, $old)) { foreach ($n in @($T.Setup, $T.Client)) { Ok (Test-Path "$f\$n") "package has $f\$n" } }
$vOld = Ver "$old\$($T.Setup)"; $vNew = Ver "$new\$($T.Setup)"; W "old installer version: $vOld | new installer version: $vNew"

function CleanAll {
  KillHost
  $e = InstExe; if ($e) { Start-Process $e -ArgumentList '/uninstall', '/S' -Wait -ErrorAction SilentlyContinue }
  $ce = Get-ChildItem $cdir -Filter *.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($ce) { Start-Process $ce.FullName -ArgumentList '/uninstall', '/S' -Wait -ErrorAction SilentlyContinue }
  Start-Sleep 3
  Remove-Item $docs, $state, $inst, $cdir -Recurse -Force -ErrorAction SilentlyContinue
  foreach ($r in (FixedDrives)) { Remove-Item (Join-Path $r $T.Root) -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item (Join-Path $r ($T.Key + '-Data')) -Recurse -Force -ErrorAction SilentlyContinue }
}

# ================= PHASE 1: upgrade over the old version =================
W '=== PHASE 1: upgrade over the old version ==='
try {
  $c = RunSetup "$old\$($T.Setup)" @('/S', '/lan') 'qistas-setup.log'
  $oe = InstExe; Ok ($oe -ne '' -and (Ver $oe) -eq $vOld) "old edition installed and runs as version $vOld (exe: $oe, exit=$c)"
  $p = StartHost 'p1-old'; Ok ($p -gt 0) "old edition opens a port ($p)"
  if ($p) {
    $dd = C -X POST --data-urlencode 'server=(localdb)\MSSQLLocalDB' --data-urlencode 'auth=win' --data-urlencode 'user=' --data-urlencode 'pass=' "http://127.0.0.1:$p/api/dbdirs"
    $dj = try { $dd | ConvertFrom-Json } catch { $null }; $dir = ''; if ($dj -and $dj.sugg) { $dir = $dj.sugg }
    $f = @('-X', 'POST', '--data-urlencode', 'server=(localdb)\MSSQLLocalDB', '--data-urlencode', "db=$DbUpg", '--data-urlencode', 'auth=win', '--data-urlencode', 'user=', '--data-urlencode', 'pass=', '--data-urlencode', 'dpass=Test-Pass-1')
    if ($dir) { New-Item -ItemType Directory -Force $dir | Out-Null; $f += @('--data-urlencode', "dir=$dir") }
    $rr = C @f "http://127.0.0.1:$p/api/dbsetup"; W "old dbsetup: $rr"
    Ok ($rr -match 'OK:') 'old edition created its database'
    $s = SaveSql $seed 0 @(); W "old save: $s"; Ok ($s -match '"rev":1') 'old edition saved fake data'
    $lo = C "http://127.0.0.1:$p/api/load"; [IO.File]::WriteAllText("$tmp\load-old.json", $lo, (New-Object Text.UTF8Encoding($false)))
    Ok ($lo.Contains($NAME_PE)) 'old edition returns the saved data'
    $script:dataDir = if (Test-Path "$inst\config.txt") { (Get-Content "$inst\config.txt" -Raw -Encoding UTF8).Trim() } else { $docs }; $script:cfgBefore = $script:dataDir
    Info "old data folder: $($script:dataDir) ; settings file present: $(Test-Path "$($script:dataDir)\$($T.Cfg)")"
  }
  KillHost
  $c = RunSetup "$new\$($T.Setup)" @('/S', '/lan') 'qistas-setup.log'
  $ne = InstExe; Ok ($ne -ne '' -and (Ver $ne) -eq $vNew) "new version installed over the old one: $(Ver $ne)"
  $moved = @(FixedDrives | Where-Object { Test-Path (Join-Path $_ ($T.Root + '\qistas-id.txt')) })
  Ok ($moved.Count -eq 0) 'upgrade did NOT create a new data folder or move anything'
  $cfgAfter = if (Test-Path "$inst\config.txt") { (Get-Content "$inst\config.txt" -Raw -Encoding UTF8).Trim() } else { $docs }; Ok ($cfgAfter -eq $script:cfgBefore) "data location setting unchanged by the upgrade ($cfgAfter)"
  $p = StartHost 'p1-new'; Ok ($p -gt 0) 'new edition opens the old database with no warning dialog'
  if ($p) {
    $ln = C "http://127.0.0.1:$p/api/load"; [IO.File]::WriteAllText("$tmp\load-new.json", $ln, (New-Object Text.UTF8Encoding($false)))
    Ok ($ln.Contains($NAME_PE) -and $ln.Contains($NAME_IT) -and $ln.Contains($NAME_WH)) 'all old data is there after the upgrade (customer, item, warehouse)'
    Info ("load JSON byte-identical old vs new: " + ((Get-FileHash "$tmp\load-old.json").Hash -eq (Get-FileHash "$tmp\load-new.json").Hash))
    Ok ((Rev) -eq 1) 'revision number kept (1)'
    $s = SaveSql "BEGIN;DELETE FROM warehouses;INSERT INTO warehouses (id,name) VALUES (1,'$NAME_WH');INSERT INTO warehouses (id,name) VALUES (2,'after-upgrade');COMMIT;" 1 @(); Ok ($s -match '"rev":2') "save works after the upgrade: $s"
    Ok (Test-Path "$($script:dataDir)\qistas-id.txt") 'identity file qistas-id.txt was added beside the settings file'
    if (Test-Path "$($script:dataDir)\qistas-id.txt") { Get-Content "$($script:dataDir)\qistas-id.txt" -Encoding UTF8 | ForEach-Object { W "  id: $_" } }
  }
} catch { Ok $false "phase 1 exception: $($_.Exception.Message)" }
KillHost; DropDb $DbUpg; CleanAll

# ================= PHASE 2: fresh install =================
W '=== PHASE 2: fresh install ==='
$root = ''; $hostOk = $false
try {
  $c = RunSetup "$new\$($T.Setup)" @('/S', '/lan') 'qistas-setup.log'
  $ne = InstExe; Ok ($ne -ne '' -and (Ver $ne) -eq $vNew) "installed fresh, version $(Ver $ne), exit=$c"
  $cand = @(FixedDrives | ForEach-Object { Join-Path $_ $T.Root } | Where-Object { Test-Path (Join-Path $_ 'qistas-id.txt') })
  Ok ($cand.Count -eq 1) "one data folder created: $($cand -join ',')"
  if ($cand.Count -ge 1) { $root = $cand[0] }
  if ($root) {
    foreach ($d in 'Data', 'Backups', 'Releases') { Ok (Test-Path "$root\$d") "$root\$d exists" }
    Ok (Test-Path "$root\Releases\$vNew\$($T.Setup)") "installer copy saved in Releases\$vNew"
    Ok ((Get-Content "$inst\config.txt" -Raw).Trim() -eq "$root\Data") 'settings point to the Data folder inside the single folder'
    Get-Content "$root\qistas-id.txt" -Encoding UTF8 | ForEach-Object { W "  id(before db): $_" }
  }
  $p = StartHost 'p2-fresh'; $hostOk = [bool]$p; Ok ($p -gt 0) "new host opens ($p)"
  if ($p) {
    $fj = (C "http://127.0.0.1:$p/api/dbfiles") | ConvertFrom-Json; Ok ($fj.setup -eq $true) 'before setup: data location says "setup pending"'
    $dd = C -X POST --data-urlencode 'server=(localdb)\MSSQLLocalDB' --data-urlencode 'auth=win' --data-urlencode 'user=' --data-urlencode 'pass=' "http://127.0.0.1:$p/api/dbdirs"; W "dbdirs: $dd"
    $dj = try { $dd | ConvertFrom-Json } catch { $null }; $dir = if ($dj -and $dj.sugg) { $dj.sugg } else { "$root\Data" }
    $f = @('-X', 'POST', '--data-urlencode', 'server=(localdb)\MSSQLLocalDB', '--data-urlencode', "db=$DbMain", '--data-urlencode', 'auth=win', '--data-urlencode', 'user=', '--data-urlencode', 'pass=', '--data-urlencode', 'dpass=Test-Pass-1', '--data-urlencode', "dir=$dir")
    $g = C @f "http://127.0.0.1:$p/api/dbsetup"; W "dbsetup without confirmation: $g"
    Ok ($g -match 'GUARD') 'database setup asks for confirmation first (server, name, new/existing, files location)'
    Ok (@(Sql "SELECT name FROM sys.databases WHERE name='$DbMain'").Count -eq 0) 'nothing was created before the confirmation'
    $g2 = C @f --data-urlencode 'force=1' "http://127.0.0.1:$p/api/dbsetup"; W "dbsetup with confirmation: $g2"
    Ok ($g2 -match 'OK:new') "database $DbMain created after confirmation"
    $mdf = @(Sql "SELECT physical_name FROM sys.master_files WHERE database_id=DB_ID('$DbMain')" | ForEach-Object { $_[0] }); W ("files: " + ($mdf -join ' | '))
    Ok (@($mdf | Where-Object { $_ -like "$dir\*" }).Count -ge 2) "mdf and ldf are inside the chosen folder ($dir)"
    $fj = (C "http://127.0.0.1:$p/api/dbfiles") | ConvertFrom-Json; Ok ($fj.state -eq 'ONLINE' -and $fj.db -eq $DbMain) 'Settings > data location reports the real database'
    $idt = Get-Content "$root\qistas-id.txt" -Raw -Encoding UTF8; Ok ($idt -match "database=$DbMain" -and $idt -match 'server=') 'identity file now has server and database name'
    $idt -split "`n" | ForEach-Object { W "  id(after db): $_" }
    $s = SaveSql $seed 0 @(); Ok ($s -match '"rev":1') "save: $s"
    Ok ((C "http://127.0.0.1:$p/api/load").Contains($NAME_PE)) 'load returns the saved Arabic data'
    $hw = Join-Path $tmp 'hw.txt'; Start-Process (InstExe) -ArgumentList '/hwid', $hw -Wait; Info ("device code file: " + ((Get-Content $hw -ErrorAction SilentlyContinue) -join ' | '))
    # backup + restore
    $bk = C -X POST "http://127.0.0.1:$p/api/bak/create"; $bn = [regex]::Match($bk, '[A-Za-z0-9_-]+\.qbk').Value; W "backup: $bk"
    Ok ($bn -ne '' -and (Test-Path "$root\Backups\$bn")) 'backup file is inside the single folder (Backups)'
    $null = SaveSql "BEGIN;DELETE FROM warehouses;INSERT INTO warehouses (id,name) VALUES (9,'after-backup');COMMIT;" 1 @()
    $rs = C -X POST "http://127.0.0.1:$p/api/bak/restore?name=$bn"; W "restore: $rs"
    $lj = C "http://127.0.0.1:$p/api/load"; Ok ($lj.Contains($NAME_PE) -and -not $lj.Contains('after-backup')) 'restore brings back the state at backup time'
    # window closed: server must stay (tray icon)
    $null = C "http://127.0.0.1:$p/api/bye"; Start-Sleep 8
    Ok ((-not $script:hp.HasExited) -and ((C "http://127.0.0.1:$p/api/ping") -like '*-OK')) 'after the window is closed the main device keeps running (tray icon)'
    # restart on the same database
    KillHost; $p = StartHost 'p2-restart'; Ok ($p -gt 0) 'second start on the same database opens without a warning'
    if ($p) { Ok ((C "http://127.0.0.1:$p/api/load").Contains($NAME_IT)) 'data still there after restart'; Info ("last_open in id file: " + ((Get-Content "$root\qistas-id.txt" -Encoding UTF8) | Where-Object { $_ -like 'last_open*' })) }
  }
} catch { Ok $false "phase 2 exception: $($_.Exception.Message)" }

# ================= PHASE 3: sub-device (client) =================
W '=== PHASE 3: sub-device ==='
try {
  if ($hostOk -and $script:port) {
    $p = $script:port
    $ni = (C "http://127.0.0.1:$p/api/netinfo") | ConvertFrom-Json; $key = $ni.key; $lan = $ni.addrs[0]; W "lan address: $lan"
    $ck = @('-H', "Cookie: qk=$key")
    Ok ((Code "http://$lan/api/load" @()) -eq '401') 'LAN without the connection key: data refused (401)'
    Ok ((Code "http://$lan/api/load" $ck) -eq '200') 'LAN with the connection key: data allowed'
    $dbt = Code "http://$lan/api/dbtest" ($ck + @('-d', 'server=x')); Ok ((Get-Content "$tmp\x" -Raw -Encoding UTF8) -match 'ERR') 'database setup is refused from another device'
    $c = RunSetup "$new\$($T.Client)" @('/S') 'qistas-client-setup.log'
    $ce = Get-ChildItem $cdir -Filter *.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    Ok ($null -ne $ce) "client installed ($($ce.Name.Length) chars file name, exit=$c)"
    Ok ((Test-Path "$cdir\host-id.txt") -or (Test-Path "$cdir\host.txt")) 'client found the main device (discovery) or has its address'
    foreach ($n in 'host-id.txt', 'host.txt') { if (Test-Path "$cdir\$n") { W ("  client $n : " + (Get-Content "$cdir\$n" -Raw -Encoding UTF8).Trim()) } }
    if ($ce) {
      $cp = Start-Process $ce.FullName -ArgumentList '/nowindow' -PassThru
      $up = WaitTcp $T.CPort 40; Ok $up "client listens on its local port $($T.CPort)"
      if ($up) {
        $cl = "http://127.0.0.1:$($T.CPort)"
        $rv = [int]((& $curl -s @ck "$cl/api/rev" | ConvertFrom-Json).rev); Info "revision seen through the client: $rv"
        Ok ((& $curl -s --compressed @ck "$cl/api/load").Contains($NAME_PE)) 'client reads the main device data'
        [IO.File]::WriteAllText("$tmp\c.sql", "BEGIN;DELETE FROM warehouses;INSERT INTO warehouses (id,name) VALUES (5,'from-client');COMMIT;", (New-Object Text.UTF8Encoding($false)))
        $s1 = & $curl -s @ck --data-binary "@$tmp\c.sql" "$cl/api/save?base=$rv"; W "save from client: $s1"
        Ok ($s1 -match ('"rev":' + ($rv + 1))) 'save from the client works'
        Ok ((Code "$cl/api/save?base=$rv" ($ck + @('--data-binary', "@$tmp\c.sql"))) -eq '409') 'stale save from the client is refused (409)'
        Ok ((C "http://127.0.0.1:$p/api/load").Contains('from-client')) 'main device sees what the client saved'
      }
      Stop-Process -Id $cp.Id -Force -ErrorAction SilentlyContinue
      Start-Process $ce.FullName -ArgumentList '/uninstall', '/S' -Wait; Start-Sleep 3
      Ok (-not (Test-Path $cdir) -or @(Get-ChildItem $cdir -Filter *.exe -ErrorAction SilentlyContinue).Count -eq 0) 'client uninstall removes its files'
    }
  } else { Info 'skipped: main device is not running' }
} catch { Ok $false "phase 3 exception: $($_.Exception.Message)" }

# ================= PHASE 4: database guard =================
W '=== PHASE 4: database guard ==='
try {
  if ($root) {
    KillHost; Start-Sleep 2
    $before = (Get-Content "$root\qistas-id.txt" -Raw -Encoding UTF8)
    DropDb $DbMain
    $null = Sql "CREATE DATABASE [$DbMain]"
    W 'replaced the database by an empty one with the same name'
    $exe = InstExe; Remove-Item "$state\last-error.txt" -ErrorAction SilentlyContinue
    $gp = Start-Process $exe -ArgumentList '/nowindow' -PassThru -WorkingDirectory $inst
    $sw = [Diagnostics.Stopwatch]::StartNew(); while (-not (Port) -and $sw.Elapsed.TotalSeconds -lt 45) { Start-Sleep -Milliseconds 500 }
    $opened = [bool](Port)
    $sl = if (Test-Path "$state\start-log.txt") { Get-Content "$state\start-log.txt" -Encoding UTF8 -Tail 15 } else { @() }; $sl | ForEach-Object { W "  start-log: $_" }
    Copy-Item "$state\start-log.txt" (Join-Path $Out "$Ed-p4-guard-start-log.txt") -Force -ErrorAction SilentlyContinue
    Ok (-not $opened) 'empty replacement database: the program does NOT open without the user answering a warning'
    Ok (($sl -join "`n") -match 'guard') 'the warning came from the database guard (see start-log)'
    Ok (-not $gp.HasExited) 'warning dialog is waiting for an answer (default No)'
  }
} catch { Ok $false "phase 4 exception: $($_.Exception.Message)" }

# ---------- cleanup ----------
KillHost; DropDb $DbMain; DropDb $DbUpg
$e = InstExe; Start-Process $e -ArgumentList '/uninstall', '/S' -Wait -ErrorAction SilentlyContinue; Start-Sleep 3
Ok (-not (Test-Path (Join-Path $inst ((Get-Item $e -ErrorAction SilentlyContinue).Name))) -and -not (Port)) 'uninstall removes the program'
if ($root) { Ok (Test-Path "$root\Backups") 'uninstall keeps the data folder and backups' }
W ('RESULT: ' + $(if ($script:fail) { "FAIL $script:fail" } else { 'PASS' }))
if ($script:fail) { exit 1 }
