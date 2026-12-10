param([string]$PackageDirectory=$PSScriptRoot, [string[]]$LegacyDirectories=@())
$ErrorActionPreference='Stop'
$package=(Resolve-Path -LiteralPath $PackageDirectory).Path
$folder=Join-Path $env:LOCALAPPDATA 'StateOfMe'
$target=Join-Path $folder 'app'
$backup=Join-Path $folder ('updates/'+(Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
foreach($name in @('StateOfMe.exe','StateOfMeLauncher.exe')) {
    if(-not(Test-Path -LiteralPath (Join-Path $package $name))){throw "Missing package file: $name"}
}
if($package -eq $target){throw 'Install from a separate package directory.'}
$legacy=@($LegacyDirectories | ForEach-Object {(Resolve-Path -LiteralPath $_).Path})
$allowed=@((Join-Path $target 'StateOfMe.exe'),(Join-Path $package 'StateOfMe.exe'))+@($legacy | ForEach-Object {Join-Path $_ 'StateOfMe.exe'})
$running=@(Get-Process StateOfMe -ErrorAction SilentlyContinue)
foreach($process in $running){if($process.Path -notin $allowed){throw "Close the other State of Me instance before installation: $($process.Path)"}}
New-Item -ItemType Directory -Path $backup -Force | Out-Null
$settings=Join-Path $folder 'settings.json'
if(Test-Path -LiteralPath $settings){Copy-Item -LiteralPath $settings -Destination (Join-Path $backup 'settings.json')}
$run='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
@{StateOfMe=(Get-ItemProperty -LiteralPath $run -Name StateOfMe -ErrorAction SilentlyContinue).StateOfMe} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $backup 'startup.json')
foreach($process in $running){Stop-Process -Id $process.Id; Wait-Process -Id $process.Id -ErrorAction SilentlyContinue}
if(Test-Path -LiteralPath $target){Copy-Item -LiteralPath $target -Destination (Join-Path $backup 'app') -Recurse}
New-Item -ItemType Directory -Path $target -Force | Out-Null
Get-ChildItem -LiteralPath $package | Copy-Item -Destination $target -Recurse -Force
foreach($directory in $legacy){
    $exe=Join-Path $directory 'StateOfMe.exe'
    if(Test-Path -LiteralPath $exe){
        $saved=Join-Path $backup ('legacy/'+(Split-Path -Leaf $directory))
        New-Item -ItemType Directory -Path $saved -Force | Out-Null
        Copy-Item -LiteralPath $exe -Destination $saved
        Copy-Item -LiteralPath (Join-Path $package 'StateOfMeLauncher.exe') -Destination $exe -Force
    }
}
if((Test-Path -LiteralPath $settings) -and (Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json).AutoStart){
    if(-not(Test-Path -LiteralPath $run)){New-Item -Path $run -Force | Out-Null}
    Set-ItemProperty -LiteralPath $run -Name StateOfMe -Value ('"'+(Join-Path $target 'StateOfMe.exe')+'"')
}
$shell=New-Object -ComObject WScript.Shell
$shortcut=$shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'State of Me.lnk'))
$shortcut.TargetPath=Join-Path $target 'StateOfMe.exe'; $shortcut.WorkingDirectory=$target; $shortcut.Save()
Start-Process -FilePath (Join-Path $target 'StateOfMe.exe') -WorkingDirectory $target
Write-Output "Installed: $target"
Write-Output "Recovery backup: $backup"
