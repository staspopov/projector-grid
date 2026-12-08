param([string]$FlutterRoot = 'C:\dev\flutter')
$ErrorActionPreference = 'Stop'
$previousRevision = $env:revision
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
  # Work around the installed SDK batch launcher's unresolved $git command.
  $sdkRevision = & git -C $FlutterRoot rev-parse HEAD
  if ($LASTEXITCODE -ne 0) { throw 'Cannot read Flutter SDK revision' }
  $env:revision = $sdkRevision.Trim()
  & "$FlutterRoot/bin/flutter.bat" pub get --offline
  if ($LASTEXITCODE -ne 0) { throw 'Dependency preparation failed' }
  & "$FlutterRoot/bin/flutter.bat" build windows --release --no-pub
  if ($LASTEXITCODE -ne 0) { throw 'Windows build failed' }
} finally {
  $env:revision = $previousRevision
  Pop-Location
}
