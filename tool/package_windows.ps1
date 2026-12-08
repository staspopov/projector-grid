param(
  [Parameter(Mandatory)]
  [ValidatePattern('^\d+\.\d+\.\d+$')]
  [string]$Version,

  [Parameter(Mandatory)]
  [string]$Compiler,

  [string]$BundleDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $BundleDir) {
  $BundleDir = Join-Path $root 'build/windows/x64/runner/Release'
}
$BundleDir = (Resolve-Path -LiteralPath $BundleDir).Path
$runner = Join-Path $BundleDir 'projector_grid.exe'
$builtVersion = (Get-Item -LiteralPath $runner).VersionInfo.ProductVersion
if (($builtVersion -split '\+', 2)[0] -ne $Version) {
  throw "Build version $builtVersion does not match installer version $Version."
}

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vsPath = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or -not $vsPath) {
  throw 'Visual Studio C++ tools were not found.'
}
$runtime = Get-ChildItem (Join-Path $vsPath 'VC/Redist/MSVC') -Directory |
  Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
  Sort-Object { [version]$_.Name } -Descending |
  ForEach-Object {
    Get-ChildItem (Join-Path $_.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue
  } |
  Where-Object { Test-Path (Join-Path $_.FullName 'vcruntime140_1.dll') } |
  Select-Object -First 1
if (-not $runtime) {
  throw 'The redistributable x64 MSVC runtime was not found.'
}

$script = Join-Path $root 'installer/projector_grid.iss'
& $Compiler "/DAppVersion=$Version" "/DBundleDir=$BundleDir" "/DVcRuntime=$($runtime.FullName)" $script
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$installer = Join-Path $root "installer/output/ProjectorGrid_Setup_$Version.exe"
Get-FileHash -LiteralPath $installer
