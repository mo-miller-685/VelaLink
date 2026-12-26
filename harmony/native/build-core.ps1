param(
  [string]$Go = $env:OPENHARMONY_GO,
  [string]$Ndk = (Join-Path $env:DEVECO_SDK_HOME 'default/openharmony/native')
)
$ErrorActionPreference = 'Stop'
if (!$env:GOPROXY) {
  $env:GOPROXY = 'https://goproxy.cn,direct'
}
if (!$Go) {
  throw 'Set OPENHARMONY_GO to a Go compiler that supports openharmony/arm64.'
}
$Go = (Get-Command $Go -ErrorAction Stop).Source
if (!(& $Go tool dist list | Select-String '^openharmony/arm64$')) {
  throw 'This Go compiler does not support openharmony/arm64.'
}
$Ndk = (Resolve-Path -LiteralPath $Ndk).Path
$source = Resolve-Path (Join-Path $PSScriptRoot '../../third_party/mihomo/source-v1.19.34/MetaCubeX-mihomo-0455d0d')
$generated = Join-Path $PSScriptRoot 'generated'
$libDir = Join-Path $PSScriptRoot '../entry/libs/arm64-v8a'
New-Item -ItemType Directory -Path $generated,$libDir -Force | Out-Null
$env:CC = '"{0}" --target=aarch64-linux-ohos "--sysroot={1}"' -f (Join-Path $Ndk 'llvm/bin/clang.exe'),(Join-Path $Ndk 'sysroot')
$env:GOOS = 'openharmony'
$env:GOARCH = 'arm64'
$env:CGO_ENABLED = '1'
$artifact = Join-Path $generated 'libvelacore.so'
Push-Location $source
try {
  $sources = @('core.go', 'operations.go') | ForEach-Object { Join-Path $PSScriptRoot $_ }
  & $Go build -mod=readonly -buildmode=c-shared -tags with_gvisor -trimpath -ldflags '-s -w -X github.com/metacubex/mihomo/constant.Version=1.19.34' -o $artifact @sources
  if ($LASTEXITCODE) { throw "mihomo Go build failed with exit code $LASTEXITCODE" }
  Copy-Item -LiteralPath $artifact -Destination $libDir -Force
} finally {
  Pop-Location
}
