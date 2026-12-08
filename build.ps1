<#
.SYNOPSIS
  Builds dist\devmenu.exe: the launcher with every file under src\ embedded.
  Uses csc.exe from .NET Framework 4 (part of Windows), so no SDK or package is needed.
.EXAMPLE
  ./build.ps1                    # dev build, version 0.00.00
  ./build.ps1 -Version 1.00.00   # release build
#>
param([ValidatePattern('^\d+\.\d{2}\.\d{2}$')][string]$Version = '0.00.00')

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$src  = Join-Path $root 'src'
$dist = Join-Path $root 'dist'
$csc  = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "csc.exe not found at $csc" }

# 1. Parse every script; a syntax error fails the build.
$bad = 0
foreach ($f in Get-ChildItem $src -Recurse -Include *.ps1, *.psd1) {
    $errs = $null
    [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    foreach ($e in $errs) { Write-Host "$($f.Name):$($e.Extent.StartLineNumber) $($e.Message)" -ForegroundColor Red; $bad++ }
}
if ($bad) { throw "$bad syntax error(s)" }

# 2. Compile with the scripts as resources named app/<relative path>.
New-Item -ItemType Directory $dist -Force | Out-Null
$obj = Join-Path $dist 'obj'; New-Item -ItemType Directory $obj -Force | Out-Null
$verFile = Join-Path $obj 'BuildInfo.cs'
$asmVer = ($Version -split '\.' | ForEach-Object { [int]$_ }) -join '.'
Set-Content $verFile -Encoding utf8 -Value @"
[assembly: System.Reflection.AssemblyVersion("$asmVer.0")]
[assembly: System.Reflection.AssemblyFileVersion("$asmVer.0")]
[assembly: System.Reflection.AssemblyInformationalVersion("$Version")]
[assembly: System.Reflection.AssemblyProduct("Devmenu")]
static class BuildInfo { public const string Version = "$Version"; }
"@
$resources = foreach ($f in Get-ChildItem $src -Recurse -File) {
    $rel = $f.FullName.Substring($src.Length + 1).Replace('\', '/')
    "/resource:$($f.FullName),app/$rel"
}
$out = Join-Path $dist 'devmenu.exe'
& $csc /nologo /optimize+ /target:winexe "/out:$out" /reference:System.Windows.Forms.dll @resources (Join-Path $root 'launcher\DevmenuLauncher.cs') $verFile
if ($LASTEXITCODE) { throw "csc failed ($LASTEXITCODE)" }
Remove-Item $obj -Recurse -Force
"Built $out ($Version, $(@($resources).Count) files embedded)"
