param(
  [ValidatePattern('^v[0-9]+\.[0-9]+\.[0-9]+(?:-(?:preview|rc)\.[0-9]+)?$')][string]$Version = 'v1.1.0',
  [string]$InstallDir = "$env:LOCALAPPDATA\Programs\OutBuild"
)
$ErrorActionPreference = 'Stop'
$repo = 'DhanushSantosh/AgentComms'
$api = "https://api.github.com/repos/$repo/releases/tags/$Version"
$release = Invoke-RestMethod $api
if (-not $release -or $release.draft -or $release.tag_name -ne $Version) { throw "No matching published release is available." }
$arch = if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { 'arm64' } else { 'amd64' }
$prefix = 'outbuild'
$name = "$prefix-windows-$arch.exe"
$asset = $release.assets | Where-Object name -eq $name
if (-not $asset) {
  $prefix = 'agent-comms'
  $name = "$prefix-windows-$arch.exe"
  $asset = $release.assets | Where-Object name -eq $name
}
$checks = $release.assets | Where-Object name -eq 'checksums.txt'
$bundle = $release.assets | Where-Object name -eq "$name.bundle"
$verifierName = "$prefix-verify-windows-$arch.exe"
$verifierAsset = $release.assets | Where-Object name -eq $verifierName
if (-not $asset -or -not $checks -or -not $bundle -or -not $verifierAsset) { throw 'Release is missing a binary, checksum, Cosign bundle, or verifier.' }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("outbuild-" + [guid]::NewGuid())
New-Item -ItemType Directory $tmp | Out-Null
try {
  Invoke-WebRequest $asset.browser_download_url -OutFile (Join-Path $tmp $name)
  Invoke-WebRequest $checks.browser_download_url -OutFile (Join-Path $tmp 'checksums.txt')
  Invoke-WebRequest $bundle.browser_download_url -OutFile (Join-Path $tmp "$name.bundle")
  Invoke-WebRequest $verifierAsset.browser_download_url -OutFile (Join-Path $tmp $verifierName)
  $pins = Invoke-RestMethod "https://raw.githubusercontent.com/$repo/$Version/release-verifier-checksums.txt"
  $pinMatches = @($pins -split "`n" | Where-Object { $_ -match "^$([regex]::Escape($Version))\s+$([regex]::Escape($verifierName))\s+([0-9a-f]{64})\s*$" })
  if ($pinMatches.Count -ne 1) { throw "Release tag has no unique verifier pin for $verifierName." }
  $pinned = (($pinMatches[0] -split '\s+')[2]).ToLowerInvariant()
  $verifierActual = (Get-FileHash (Join-Path $tmp $verifierName) -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($verifierActual -ne $pinned) { throw 'Trusted verifier SHA-256 verification failed.' }
  $checksums = Get-Content (Join-Path $tmp 'checksums.txt')
  foreach ($f in @($name)) {
    $expected = (($checksums | Where-Object { $_ -match "\s$f$" }).Split())[0]
    $actual = (Get-FileHash (Join-Path $tmp $f) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "SHA-256 verification failed for $f." }
  }
  $verifier = Join-Path $tmp $verifierName
  $identity = '^' + [regex]::Escape("https://github.com/$repo/.github/workflows/release.yml@refs/tags/$Version") + '$'
  & $verifier --bundle (Join-Path $tmp "$name.bundle") --certificate-identity-regexp $identity --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' (Join-Path $tmp $name)
  if ($LASTEXITCODE -ne 0) { throw 'Release verification failed.' }
  New-Item -ItemType Directory -Force $InstallDir | Out-Null
  $target = Join-Path $InstallDir 'outbuild.exe'
  if (Test-Path $target) { Copy-Item -LiteralPath $target -Destination "$target.previous" -Force }
  Move-Item (Join-Path $tmp $name) $target -Force
  $shim = '@"%~dp0outbuild.exe" %*'
  $short = Join-Path $InstallDir 'ob.cmd'
  if (Test-Path (Join-Path $InstallDir 'ob.exe')) {
    Write-Warning 'An existing ob.exe takes precedence. Use outbuild for this installation.'
  } elseif (Test-Path -LiteralPath $short) {
    if (-not (Test-Path -LiteralPath $short -PathType Leaf) -or (([string](Get-Content -LiteralPath $short -Raw)).TrimEnd() -cne $shim)) {
      Write-Warning "An existing command occupies $short. Use outbuild for this installation."
    }
  } else {
    Set-Content -LiteralPath $short -Value $shim -Encoding Ascii
  }
  $userPath = [string][Environment]::GetEnvironmentVariable('Path','User')
  if (($userPath -split ';') -notcontains $InstallDir) { [Environment]::SetEnvironmentVariable('Path',(($userPath.TrimEnd(';') + ';' + $InstallDir).TrimStart(';')),'User') }
  Write-Host "Installed OutBuild $($release.tag_name) to $target"
} finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
