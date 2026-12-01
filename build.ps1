# ビルド: build\KEYCHK.BIN と build\keychk.dsk (720KB, AUTOEXEC.BAS で自動起動)
#  -Test を付けると Z80 エミュレータでの確認 (tests\Emu.cs) も行う
param([switch]$Test)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
New-Item -ItemType Directory -Force build | Out-Null

& .\tools\sjasmplus\sjasmplus.exe --nologo --msg=war --lst=build/keychk.lst --sym=build/keychk.sym src/keychk.asm
if ($LASTEXITCODE -ne 0) { throw 'assemble failed' }

& .\tools\make-dsk.ps1 -Out build\keychk.dsk -Files disk\AUTOEXEC.BAS, disk\KEYCHK.BAS, build\KEYCHK.BIN
Get-Item build\KEYCHK.BIN, build\keychk.dsk | Select-Object Name, Length | Format-Table -AutoSize

if ($Test) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    & $csc /nologo /codepage:65001 /optimize+ /out:build\Emu.exe /r:System.Drawing.dll tests\Z80.cs tests\Emu.cs
    if ($LASTEXITCODE -ne 0) { throw 'Emu.exe build failed' }
    & .\build\Emu.exe build\KEYCHK.BIN build
    if ($LASTEXITCODE -ne 0) { Write-Host 'emulator test FAILED' -ForegroundColor Red; exit 1 }
    Write-Host '--- FM 音源なし (PSG でファンファーレ) ---'
    & .\build\Emu.exe build\KEYCHK.BIN build nofm
    if ($LASTEXITCODE -ne 0) { Write-Host 'emulator test (no FM) FAILED' -ForegroundColor Red; exit 1 }
    Write-Host 'emulator test passed (画面: build\preview-*.png)' -ForegroundColor Green
}
