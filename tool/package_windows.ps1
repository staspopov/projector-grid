param(
  [Parameter(Mandatory)]
  [ValidatePattern('^\d+\.\d+\.\d+$')]
  [string]$Version,

  [Parameter(Mandatory)]
  [string]$Compiler,

  [ValidateRange(1, 65535)]
  [int]$BetaNumber,

  [string]$BundleDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $BundleDir) {
  $BundleDir = Join-Path $root 'build/windows/x64/runner/Release'
}
$BundleDir = (Resolve-Path -LiteralPath $BundleDir).Path
if (Test-Path -LiteralPath (Join-Path $BundleDir 'projector_grid.exe')) {
  throw 'Legacy executable in bundle. Use a separate build directory.'
}
$runner = Join-Path $BundleDir 'projector_control.exe'
$info = (Get-Item -LiteralPath $runner).VersionInfo
$expectedName = if ($BetaNumber) { 'Projector Control Beta' } else { 'Projector Control' }
if ($info.ProductName -cne $expectedName -or $info.CompanyName -cne 'Projector Control Team') {
  throw 'Unexpected executable identity'
}
$builtVersion = $info.ProductVersion
$label = $Version
$numeric = $info.FileVersionRaw.ToString()
$defines = @("/DNumericVersion=$numeric")
if ($BetaNumber) {
  if ($numeric -ne "$Version.$BetaNumber") { throw "Expected EXE $Version.$BetaNumber, got $numeric" }
  $defines += '/DBeta'
  $label = "$Version-beta.$BetaNumber"
} elseif (($builtVersion -split '\+', 2)[0] -ne $Version) {
  throw "Build version $builtVersion does not match installer version $Version."
}

# The GUI runner has no guaranteed stdout. Ask the Dart entrypoint for its
# compiled channel using a fresh response file, before starting Inno Setup.
$nonce = [guid]::NewGuid().ToString('N')
$result = Join-Path ([IO.Path]::GetTempPath()) "projector-grid-$nonce.txt"
$expected = if ($BetaNumber) { "Beta:$label" } else { 'Stable' }
$process = Start-Process -FilePath $runner -ArgumentList '--verify-channel', $nonce -WindowStyle Hidden -PassThru
try {
  if (!$process.WaitForExit(30000)) {
    $process.Kill()
    throw 'Channel verification timed out'
  }
  if ($process.ExitCode -ne 0 -or !(Test-Path -LiteralPath $result -PathType Leaf)) {
    throw "No channel response (exit $($process.ExitCode))"
  }
  $channel = [IO.File]::ReadAllText($result)
  if ($channel -cne $expected) { throw "Channel mismatch: expected $expected, got $channel" }
  Write-Host "Verified $channel ($numeric)"
} finally {
  $process.Dispose()
  Remove-Item -LiteralPath $result -ErrorAction SilentlyContinue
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
& $Compiler @defines "/DAppVersion=$label" "/DBundleDir=$BundleDir" "/DVcRuntime=$($runtime.FullName)" $script
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$installer = Join-Path $root "installer/output/ProjectorControl_Setup_$label.exe"
if ((Get-Item -LiteralPath $installer).Length -eq 0) { throw 'Empty installer' }
Get-FileHash -LiteralPath $installer
