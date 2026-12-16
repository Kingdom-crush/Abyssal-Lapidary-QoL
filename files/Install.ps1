# Windows PowerShell 5.1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$utf = [Text.UTF8Encoding]::new($false,$true)
$full = $false
$payload = @{
    'ue4ss\Mods\LapidaryQoL\Scripts\main.lua' = '28FA97E1D907F475541369D57C6A0429F0A63EBFE5105D854051FE088C830231'
}
$main = 'ue4ss\Mods\LapidaryQoL\Scripts\main.lua'
$loader = '21FAFB3E49958E2B16721D57D5C1AF3EFCAAAE6D91A430BB6124A67E80F5FB42'
$core = '3843D81A8280096B0DE3C750EEBF15507E374C250DC551CBF07E7BE7ACC1E2BA'
function FileHash([string]$file) {
    $stream=[IO.File]::OpenRead($file)
    try {
        $algo=[Security.Cryptography.SHA256]::Create()
        try {return [BitConverter]::ToString($algo.ComputeHash($stream)).Replace('-','')}
        finally {$algo.Dispose()}
    } finally {$stream.Dispose()}
}
function GameBin([string]$folder) {
    if (!$folder) {return}
    if ([IO.File]::Exists($folder)) {$folder = [IO.Path]::GetDirectoryName($folder)}
    foreach ($bin in @((Join-Path $folder 'GCMC\Binaries\Win64'),$folder)) {
        if ([IO.File]::Exists((Join-Path $bin 'GCMC-Win64-Shipping.exe'))) {
            return [IO.Path]::GetFullPath($bin)
        }
    }
}
function FindGame {
    if ($env:LQ_TARGET) {
        $found=GameBin $env:LQ_TARGET
        if (!$found) {throw '拖入的路径中找不到游戏，请将游戏根目录拖到安装.cmd 上。 Game not found there. Drag the game folder onto the CMD file.'}
        return $found
    }
    $places=@(
        (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
        (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
        (Get-ItemProperty 'HKLM:\SOFTWARE\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
        "$env:ProgramFiles\Steam"
        "${env:ProgramFiles(x86)}\Steam"
    ) | Where-Object {$_ -and [IO.Directory]::Exists($_)} | Select-Object -Unique
    $libs=@($places)
    foreach ($steam in $places) {
        $vdf=Join-Path $steam 'steamapps\libraryfolders.vdf'
        if ([IO.File]::Exists($vdf)) {
            foreach ($match in [regex]::Matches([IO.File]::ReadAllText($vdf),'(?im)^\s*"(?:path|\d+)"\s*"([^"]+)"')) {
                $libs+=$match.Groups[1].Value.Replace('\\','\')
            }
        }
    }
    $matchesFound=@()
    foreach ($lib in ($libs | Select-Object -Unique)) {
        if (![IO.Directory]::Exists($lib)) {continue}
        $manifest=Join-Path $lib 'steamapps\appmanifest_3797790.acf'
        if (![IO.File]::Exists($manifest)) {continue}
        $dir='Abyssal Lapidary'
        if ([IO.File]::ReadAllText($manifest) -match '"installdir"\s*"([^"\\/]+)"') {$dir=$Matches[1]}
        $found=GameBin (Join-Path $lib "steamapps\common\$dir")
        if ($found -and $matchesFound -notcontains $found) {$matchesFound+=$found}
    }
    if ($matchesFound.Count -eq 1) {return $matchesFound[0]}
    if ($matchesFound.Count -gt 1) {throw '找到多个游戏副本，请将要安装的游戏目录拖到安装.cmd 上。 Multiple installations found. Drag the desired game folder onto the CMD file.'}
    throw '没有找到 Steam 版地渊珠宝匠。请在 Steam 中浏览本地文件，将游戏目录拖到安装.cmd 上。 Game not found. In Steam, browse local files and drag the game folder onto the CMD file.'
}
$changed = New-Object System.Collections.ArrayList
$dirs = New-Object System.Collections.ArrayList
function WriteVerified([string]$relative,[byte[]]$data,[string]$expected) {
    $path=Join-Path $dest $relative
    $parent=[IO.Path]::GetDirectoryName($path)
    $before=$null
    if ([IO.File]::Exists($path)) {
        if ((FileHash $path) -eq $expected) {return}
        $before=[IO.File]::ReadAllBytes($path)
    }
    $newDirs=@()
    while (![IO.Directory]::Exists($parent)) {
        $newDirs += $parent
        $parent=[IO.Path]::GetDirectoryName($parent)
    }
    foreach ($item in $newDirs) {$null=$dirs.Insert(0,$item)}
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    [void]$changed.Add(@{Path=$path;Before=$before})
    [IO.File]::WriteAllBytes($path,$data)
    if ((FileHash $path) -ne $expected) {throw "文件校验失败 / Verification failed for $relative"}
}
try {
    $language = switch ($env:LQ_LANGUAGE) {
        '2' { 'zh' }
        '3' { 'en' }
        '1' { 'auto' }
        default {
            if ($env:LQ_LANGUAGE) {throw '请选择 1、2 或 3。 Please enter 1, 2 or 3.'}
            'auto'
        }
    }
    foreach ($key in $payload.Keys) {
        $src=Join-Path $PSScriptRoot $key
        if (![IO.File]::Exists($src)) {throw "缺少 $key，请完整解压后再安装。 Missing $key. Extract the entire ZIP."}
        if ((FileHash $src) -ne $payload[$key]) {throw "$key 校验失败，请重新下载并完整解压。 Checksum mismatch. Download and extract the ZIP again."}
    }
    $dest=FindGame
    Write-Host "游戏目录 / Game folder    $dest"
    if (Get-Process -Name 'GCMC-Win64-Shipping','GCMC' -ErrorAction SilentlyContinue) {throw '游戏正在运行，请保存并退出后重新安装。 Save and exit the game before installing.'}
    $dll=Join-Path $dest 'dwmapi.dll'
    $engine=Join-Path $dest 'ue4ss\UE4SS.dll'
    $existing=[IO.File]::Exists($engine)
    if ([IO.File]::Exists($dll) -and (FileHash $dll) -ne $loader) {throw '检测到其他版本的 dwmapi.dll，已保留原文件。 Different dwmapi.dll detected. Check your existing loader.'}
    if ($existing -and (FileHash $engine) -ne $core) {throw '现有 UE4SS 版本不同。 Existing UE4SS version differs. Check compatibility with UE4SS 4.0.0.'}
    if (!$full -and (!$existing -or ![IO.File]::Exists($dll))) {throw '未检测到完整的 UE4SS 4.0.0，请改用完整版。 UE4SS 4.0.0 not found. Use the Full ZIP.'}
    if ($existing -and ![IO.File]::Exists($dll)) {throw '请检查现有加载器。 Check the existing UE4SS installation and loader.'}
    $configName='ue4ss\Mods\mods.txt'
    $config=Join-Path $dest $configName
    $oldText=''
    if ([IO.File]::Exists($config)) {
        $bytes=[IO.File]::ReadAllBytes($config)
        $oldText=$utf.GetString($bytes)
    }
    $rx=[regex]'(?im)^([ \t]*LapidaryQoL[ \t]*:[ \t]*)[01](?=[ \t]*(?:[;#].*)?\r?$)'
    $bom=''
    if ($oldText.Length -gt 0 -and $oldText[0] -eq [char]0xFEFF) {$bom=[string][char]0xFEFF;$oldText=$oldText.Substring(1)}
    if ($rx.Matches($oldText).Count -gt 1) {throw 'mods.txt 中有多行 LapidaryQoL，请只保留一行后重试。 Keep only one LapidaryQoL entry in mods.txt.'}
    if ($rx.IsMatch($oldText)) {$newText=$rx.Replace($oldText,'${1}1')}
    else {
        $newline=if ($oldText.Contains("`n") -and !$oldText.Contains("`r`n")) {"`n"} else {"`r`n"}
        if ($oldText -and !$oldText.EndsWith("`n")) {$oldText+=$newline}
        $newText=$oldText+"LapidaryQoL : 1"+$newline
    }
    $configBytes=$utf.GetBytes($bom+$newText)
    $sha=[Security.Cryptography.SHA256]::Create()
    $configHash=[BitConverter]::ToString($sha.ComputeHash($configBytes)).Replace('-','')
    $languageBytes=$utf.GetBytes($language)
    $languageHash=[BitConverter]::ToString($sha.ComputeHash($languageBytes)).Replace('-','')
    $sha.Dispose()
    $plan=@($main)
    if ($full -and !$existing) {
        foreach ($key in $payload.Keys) {
            if ($key -eq $main) {continue}
            $file=Join-Path $dest $key
            if ([IO.File]::Exists($file) -and (FileHash $file) -ne $payload[$key]) {throw "已有文件 $key 与安装包不一致。 Existing $key differs. Installation stopped to preserve it."}
            $plan+=$key
        }
    }
    foreach ($key in $plan) {
        WriteVerified $key ([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $key))) $payload[$key]
    }
    WriteVerified 'ue4ss\Mods\LapidaryQoL\language.ini' $languageBytes $languageHash
    WriteVerified $configName $configBytes $configHash
    if ((FileHash $dll) -ne $loader -or (FileHash $engine) -ne $core -or (FileHash (Join-Path $dest $main)) -ne $payload[$main]) {throw '安装后检查失败，请查看游戏目录是否可写。 Verification failed. Check write access to the game folder.'}
    $displayLanguage=@{auto='跟随游戏 / Match the game';zh='简体中文';en='English'}
    Write-Host "模组语言 / Mod language    $($displayLanguage[$language])"
    exit 0
} catch {
    Write-Host "失败原因 / Error    $($_.Exception.Message)" -ForegroundColor Red
    $changed.Reverse()
    foreach ($entry in $changed) {
        try {
            if ($null -eq $entry.Before) {[IO.File]::Delete($entry.Path)}
            else {[IO.File]::WriteAllBytes($entry.Path,$entry.Before)}
        } catch {Write-Host "未能还原 $($entry.Path)  $($_.Exception.Message)"}
    }
    foreach ($dir in ($dirs | Sort-Object Length -Descending)) {
        try {if ([IO.Directory]::Exists($dir)) {[IO.Directory]::Delete($dir,$false)}} catch {}
    }
    exit 1
}
