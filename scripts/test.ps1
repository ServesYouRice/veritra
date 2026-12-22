$ErrorActionPreference = "Stop"

$Root = Resolve-Path (Join-Path $PSScriptRoot "..")
$GoVersion = (Get-Content -Raw (Join-Path $Root ".go-version")).Trim()
$GoImage = "golang:${GoVersion}@sha256:69a66737734b5ce5a8fd0d5f4a6f2cfa052d4c5771d9617947b0603680551deb"

$PythonCmd = if (Get-Command py -ErrorAction SilentlyContinue) { "py" } elseif (Get-Command python3 -ErrorAction SilentlyContinue) { "python3" } elseif (Get-Command python -ErrorAction SilentlyContinue) { "python" } else { $null }
if ($PythonCmd) {
  & $PythonCmd (Join-Path $Root "scripts/check-release-evidence_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/check-rust-audit-policy_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/check-dart-retractions_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/check-ci-evidence_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/write-release-evidence_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/check-coverage_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/l10n-sr-latn_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/passkey-entitlements_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/check-gradle-inputs_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/check-gradle-locks_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/repro_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/release-rc_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/update-feed_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/g24-matrix_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/build-windows-installer_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & $PythonCmd (Join-Path $Root "scripts/release-build-workflow_test.py")
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} else {
  [Console]::Error.WriteLine("release-policy fixtures need py, python3 or python; none found")
  exit 1
}

if (Get-Command go -ErrorAction SilentlyContinue) {
  Push-Location (Join-Path $Root "server")
  try {
    go test ./...
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } finally { Pop-Location }
} else {
  docker run --rm -v "${Root}:/workspace" -w /workspace/server $GoImage go test ./...
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

if (Get-Command cargo -ErrorAction SilentlyContinue) {
  Push-Location (Join-Path $Root "crypto/rust")
  try {
    cargo test
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } finally { Pop-Location }
} else {
  docker run --rm -v "${Root}:/workspace" -w /workspace/crypto/rust rust:1.94.0@sha256:f17e723020f87c1b4ac4ff6d73c9dfbb7d5cb978754c76641e47337d65f61e12 cargo test
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

# The phase-3 SDK workspace (D139): lock drift check and tests.
if (Get-Command cargo -ErrorAction SilentlyContinue) {
  Push-Location $Root
  try {
    python scripts/check-sdk-lock_test.py
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    python scripts/check-sdk-lock.py
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    cargo test --workspace --locked
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    cargo test --workspace --locked --features veritra_sdk/unreviewed-demo
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } finally { Pop-Location }
}

if (Get-Command flutter -ErrorAction SilentlyContinue) {
  Push-Location (Join-Path $Root "mobile")
  try {
    flutter pub get --enforce-lockfile
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    flutter test
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } finally { Pop-Location }
} else {
  $FlutterTestCommand = 'flutter pub get --enforce-lockfile && flutter test'
  docker run --rm -v "${Root}:/workspace" -w /workspace/mobile ghcr.io/cirruslabs/flutter:3.44.0@sha256:46691e311715845de03a3ba4753a475476936805b29431b1f00f1816981033f8 sh -c $FlutterTestCommand
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
