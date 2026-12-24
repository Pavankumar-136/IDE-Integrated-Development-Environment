param(
  [Parameter(Mandatory=$true)][string]$NodeDistribution,
  [string]$InnoCompiler = "ISCC.exe"
)
$ErrorActionPreference = "Stop"
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
$node = Join-Path $NodeDistribution "node.exe"
$license = Join-Path $NodeDistribution "LICENSE"
if (!(Test-Path -LiteralPath $node) -or !(Test-Path -LiteralPath $license)) {
  throw "NodeDistribution must contain node.exe and the distribution LICENSE."
}
Push-Location $project
try {
  $languageServers = Join-Path $project "tools/language-servers"
  if (!(Test-Path -LiteralPath (Join-Path $languageServers "node_modules"))) {
    npm ci --prefix $languageServers --ignore-scripts --no-audit --no-fund
    if ($LASTEXITCODE -ne 0) { throw "Language server setup failed." }
  }
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw "Flutter dependency setup failed." }
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw "Windows build failed." }
  $runtime = Join-Path $project "build/windows/x64/runner/Release/node"
  [System.IO.Directory]::CreateDirectory($runtime) | Out-Null
  Copy-Item -LiteralPath $node -Destination (Join-Path $runtime "node.exe") -Force
  Copy-Item -LiteralPath $license -Destination (Join-Path $runtime "LICENSE") -Force
  & $InnoCompiler (Join-Path $project "installer/desktop_ide.iss")
  if ($LASTEXITCODE -ne 0) { throw "Installer compilation failed." }
} finally { Pop-Location }

