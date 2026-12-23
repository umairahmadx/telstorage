# Builds a Windows setup executable from the Flutter Windows release bundle.
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
$Bundle = Join-Path $RepoRoot "build\windows\x64\runner\Release"
if (-not (Test-Path (Join-Path $Bundle "telstorage.exe"))) {
    throw "Missing Windows release bundle at $Bundle. Run 'flutter build windows --release' first."
}

$VersionLine = Select-String -Path (Join-Path $RepoRoot "pubspec.yaml") -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' | Select-Object -First 1
if (-not $VersionLine) {
    throw "Could not determine app version from pubspec.yaml"
}
$Version = $VersionLine.Matches[0].Groups[1].Value

$IsccCandidates = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles}\Inno Setup 6\ISCC.exe"
)
$Iscc = $IsccCandidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $Iscc) {
    $command = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($command) { $Iscc = $command.Source }
}
if (-not $Iscc) {
    throw "Inno Setup (ISCC.exe) is required. Install it with 'choco install innosetup -y'."
}

$RepoRootFwd = $RepoRoot.Replace('\', '/')
& $Iscc "/DMyAppVersion=$Version" "/DRepoRoot=$RepoRootFwd" (Join-Path $RepoRoot "packaging\windows\telstorage.iss")
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup failed with exit code $LASTEXITCODE"
}

Get-ChildItem (Join-Path $RepoRoot "dist") -Filter "*.exe" | ForEach-Object {
    Write-Host "Built Windows installer: $($_.FullName)"
}
