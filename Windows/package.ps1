# SPDX-License-Identifier: GPL-3.0-only
param([switch]$AdHoc)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$version = ([xml](Get-Content -Raw YaoVox.csproj)).Project.PropertyGroup.Version
$name = "YaoVox-$version-win-x64"
$bundle = Join-Path $PSScriptRoot "publish/$name"
$zip = "$bundle.zip"
if ((Test-Path $bundle) -or (Test-Path $zip)) { throw "Output exists. Move the previous publish directory first." }
dotnet publish YaoVox.csproj -c Release -r win-x64 --self-contained true -o $bundle -warnaserror
if ($LASTEXITCODE) { throw "Publish failed" }
$nuget = (Get-Content -Raw obj/project.assets.json | ConvertFrom-Json).packageFolders.PSObject.Properties.Name | Select-Object -First 1
foreach ($platform in @('Microsoft.NETCore.App','Microsoft.WindowsDesktop.App')) {
    $id = $platform.ToLowerInvariant() + '.runtime.win-x64'
    $package = (Get-Content -Raw obj/project.assets.json | ConvertFrom-Json).project.frameworks.PSObject.Properties.Value.downloadDependencies |
        Where-Object { $_.name -eq $id } | Select-Object -First 1
    $v = ($package.version -replace '\[|\]','').Split(',')[0].Trim()
    $runtime = Join-Path $nuget "$id/$v"
    Get-ChildItem "$runtime/*" -Include 'LICENSE','LICENSE.TXT','THIRD-PARTY-NOTICES.TXT' -File |
        ForEach-Object { Copy-Item $_.FullName "$bundle/Licenses/$platform-$($_.BaseName).txt" }
    if (!(Test-Path "$bundle/Licenses/$platform-LICENSE.txt")) { throw "Missing license for $platform" }
}
$exe = "$bundle/YaoVox.exe"
if ($AdHoc) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=YaoVox Community Preview' -KeyExportPolicy NonExportable -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddMonths(12)
    try {
        $null = Set-AuthenticodeSignature -FilePath $exe -Certificate $cert -HashAlgorithm SHA256
        $signature = Get-AuthenticodeSignature $exe
        if ($signature.SignerCertificate.Thumbprint -ne $cert.Thumbprint -or $signature.Status -eq 'HashMismatch') { throw 'Invalid signature' }
    } finally {
        Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -DeleteKey
    }
}
[IO.Compression.ZipFile]::CreateFromDirectory($bundle,$zip,[IO.Compression.CompressionLevel]::Optimal,$true)
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$zip.sha256", "$hash  $name.zip" + [char]10, [Text.Encoding]::ASCII)
$test = Join-Path $env:TEMP ("yaovox-check-" + [guid]::NewGuid())
try {
    [IO.Compression.ZipFile]::ExtractToDirectory($zip,$test)
    $p = Start-Process "$test/$name/YaoVox.exe" -ArgumentList '--self-test' -PassThru -WorkingDirectory $PSScriptRoot
    if (!$p.WaitForExit(60000)) { $p.Kill(); $p.WaitForExit(); throw 'Smoke test timeout' }
    if ($p.ExitCode -ne 0) {
        if ($env:GITHUB_ACTIONS -and (Test-Path selftest.log)) { Get-Content selftest.log }
        throw "Smoke test failed $($p.ExitCode)"
    }
    Write-Host "PASS: unpacked Windows desktop, runtime, offline libraries, DPAPI, HID, ATVV audio, transcription and composer checks."
} finally {
    if (Test-Path $test) { Remove-Item -Recurse -Force $test }
}
