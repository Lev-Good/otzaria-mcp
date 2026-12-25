#Requires -Version 5.1
param(
  [ValidateSet("auto","netfree","etrog","custom","none")]
  [string]$Mode = "auto",
  [string]$CustomCertPath = ""
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$CertsDir = Join-Path $ProjectRoot "certs"
New-Item -ItemType Directory -Force -Path $CertsDir | Out-Null
$BundlePath = Join-Path $CertsDir "ca-bundle.pem"
$NetFreeOnly = Join-Path $CertsDir "netfree-etrog-ca.pem"

function Convert-CertToPem {
  param([System.Security.Cryptography.X509Certificates.X509Certificate2]$Cert)
  $base64 = [Convert]::ToBase64String($Cert.RawData, [Base64FormattingOptions]::InsertLineBreaks)
  return "-----BEGIN CERTIFICATE-----`n" + $base64 + "`n-----END CERTIFICATE-----`n"
}

$builder = New-Object System.Text.StringBuilder
$filterBuilder = New-Object System.Text.StringBuilder
$seen = New-Object "System.Collections.Generic.HashSet[string]"
$filterCount = 0

foreach ($store in @("Cert:\LocalMachine\Root","Cert:\CurrentUser\Root","Cert:\LocalMachine\CA","Cert:\CurrentUser\CA")) {
  if (-not (Test-Path $store)) { continue }
  Get-ChildItem -Path $store -ErrorAction SilentlyContinue | ForEach-Object {
    if (-not $_.Thumbprint -or $seen.Contains($_.Thumbprint)) { return }
    $label = "$($_.Subject) | $($_.Issuer)"
    $isNetFree = $label -match "NetFree"
    $isEtrog = $label -match "Etrog|Rimon|Internet Rimon"
    $isRoot = $store -like "*\Root"
    if ($isNetFree -and ($Mode -in @("auto","netfree"))) {
      $null = $seen.Add($_.Thumbprint)
      $pem = Convert-CertToPem $_
      $null = $builder.AppendLine("# NetFree: $($_.Subject)")
      $null = $builder.AppendLine($pem)
      $null = $filterBuilder.AppendLine($pem)
      $filterCount++
      Write-Host "+ NetFree CA: $($_.Subject)"
    } elseif ($isEtrog -and ($Mode -in @("auto","etrog"))) {
      $null = $seen.Add($_.Thumbprint)
      $pem = Convert-CertToPem $_
      $null = $builder.AppendLine("# Etrog/Rimon: $($_.Subject)")
      $null = $builder.AppendLine($pem)
      $null = $filterBuilder.AppendLine($pem)
      $filterCount++
      Write-Host "+ Etrog/Rimon CA: $($_.Subject)"
    } elseif ($isRoot) {
      $null = $seen.Add($_.Thumbprint)
      $null = $builder.AppendLine((Convert-CertToPem $_))
    }
  }
}

if ($CustomCertPath -and (Test-Path $CustomCertPath)) {
  $raw = [System.IO.File]::ReadAllBytes($CustomCertPath)
  $txt = [System.Text.Encoding]::ASCII.GetString($raw)
  if ($txt -match "BEGIN CERTIFICATE") {
    $null = $builder.AppendLine($txt.Trim())
    $null = $filterBuilder.AppendLine($txt.Trim())
  } else {
    $x = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($CustomCertPath)
    $pem = Convert-CertToPem $x
    $null = $builder.AppendLine($pem)
    $null = $filterBuilder.AppendLine($pem)
  }
  $filterCount++
}

[System.IO.File]::WriteAllText($BundlePath, $builder.ToString(), [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllText($NetFreeOnly, $filterBuilder.ToString(), [System.Text.Encoding]::ASCII)
Write-Host "DONE: $($seen.Count) certs exported ($filterCount filter CAs) -> $BundlePath"