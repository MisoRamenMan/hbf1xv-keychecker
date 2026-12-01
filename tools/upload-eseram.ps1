# ESERAMair に KEYCHK.BIN と KEYCHK.BAS を書き込む (AUTOEXEC.BAS は触らない)
#  MSX がディスクを読んでいる最中に書き込むと ESERAMair の Pico が止まることがあるので、
#  MSX は BASIC のプロンプト (Ok) で止めておくこと。
#  usage: .\tools\upload-eseram.ps1 [-HostName 192.168.1.21] [-Port 8080]
#  -Autoexec を付けると AUTOEXEC.BAS も KEYチェッカー用に差し替える (元は AUTOEXEC.BAK に残す)
param([string]$HostName = '192.168.1.21', [int]$Port = 8080, [switch]$Autoexec)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
[Net.ServicePointManager]::Expect100Continue = $false
$base = "http://${HostName}:$Port"

function Invoke-Eseram([string]$Method, [string]$UrlPath, [byte[]]$Body) {
    $req = [Net.HttpWebRequest]::Create($base + $UrlPath)
    $req.Method = $Method
    $req.Timeout = 20000
    $req.KeepAlive = $false          # 同時に 1 リクエストしか受け付けないため
    if ($null -ne $Body) {
        $req.ContentType = 'application/octet-stream'
        $req.ContentLength = $Body.Length
        $s = $req.GetRequestStream(); $s.Write($Body, 0, $Body.Length); $s.Close()
    }
    try { $res = $req.GetResponse() }
    catch {
        $ex = $_.Exception
        while ($ex -and -not ($ex -is [Net.WebException])) { $ex = $ex.InnerException }
        if ($ex -and $ex.Response) { $res = $ex.Response } else { throw "ESERAMair ($base) が応答しません: $($_.Exception.Message)" }
    }
    $code = [int]$res.StatusCode
    $sr = New-Object IO.StreamReader($res.GetResponseStream()); $text = $sr.ReadToEnd(); $res.Close()
    [pscustomobject]@{ Status = $code; Text = $text }
}

foreach ($f in (Join-Path $root 'build\KEYCHK.BIN'), (Join-Path $root 'disk\KEYCHK.BAS')) {
    if (-not (Test-Path $f)) { throw "$f がありません。先に .\build.ps1 を実行してください" }
    $name = [IO.Path]::GetFileName($f)
    $r = Invoke-Eseram 'POST' "/fat/files/$name" ([IO.File]::ReadAllBytes($f))
    if ($r.Status -lt 200 -or $r.Status -ge 300) { throw "$name の書き込みに失敗しました (HTTP $($r.Status)): $($r.Text)" }
    Write-Host "書き込みました: $name"
}
if ($Autoexec) {
    # 今の AUTOEXEC.BAS を AUTOEXEC.BAK として残してから (BAK がまだなければ) 差し替える
    if ((Invoke-Eseram 'GET' '/fat/files/AUTOEXEC.BAK?stat=true' $null).Status -ne 200) {
        $cur = Invoke-Eseram 'GET' '/fat/files/AUTOEXEC.BAS' $null
        if ($cur.Status -eq 200 -and $cur.Text -notmatch 'KEYCHK') {
            $r = Invoke-Eseram 'POST' '/fat/files/AUTOEXEC.BAK' ([Text.Encoding]::ASCII.GetBytes($cur.Text))
            if ($r.Status -lt 200 -or $r.Status -ge 300) { throw "AUTOEXEC.BAK の書き込みに失敗しました (HTTP $($r.Status))" }
            Write-Host '元の AUTOEXEC.BAS を AUTOEXEC.BAK として残しました。'
        }
    }
    $r = Invoke-Eseram 'POST' '/fat/files/AUTOEXEC.BAS' ([IO.File]::ReadAllBytes((Join-Path $root 'disk\AUTOEXEC.BAS')))
    if ($r.Status -lt 200 -or $r.Status -ge 300) { throw "AUTOEXEC.BAS の書き込みに失敗しました (HTTP $($r.Status))" }
    Write-Host '書き込みました: AUTOEXEC.BAS (起動すると KEYチェッカーが始まります)'
} else {
    Write-Host 'MSX の BASIC で RUN"KEYCHK.BAS" を実行してください。'
}
