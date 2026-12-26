<#
.SYNOPSIS
    Genera un SMBIOS único (MacBookPro16,2) y lo inyecta en todos los config*.plist del EFI.
.DESCRIPTION
    Usa macserial.exe oficial de OpenCore 1.0.8 para generar SystemSerialNumber y MLB válidos,
    un SystemUUID nuevo y una dirección ROM de 6 bytes (tu MAC Ethernet o una generada).
    Aplica el mismo SMBIOS a config.plist, config-install.plist y config-max-battery.plist,
    y valida el resultado con ocvalidate.exe.
.PARAMETER MacAddress
    Opcional. Dirección MAC de 6 bytes de tu tarjeta Ethernet Intel I219 (ej: "A4:BB:6D:12:34:56").
    Si se omite, se genera una dirección aleatoria válida con OUI de Apple.
.EXAMPLE
    .\generar-smbios.ps1
    .\generar-smbios.ps1 -MacAddress "A4:BB:6D:12:34:56"
#>
param(
    [string]$MacAddress = ""
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir   = Split-Path -Parent $scriptDir
$ocDir     = Join-Path $rootDir "EFI\OC"
$macserial = Join-Path $scriptDir "macserial.exe"
$ocval     = Join-Path $scriptDir "ocvalidate.exe"

if (-not (Test-Path $macserial)) {
    Write-Error "No se encontró macserial.exe en $scriptDir"
    exit 1
}

Write-Host "=== Generador de SMBIOS para ThinkPad T14 Gen 2 (MacBookPro16,2) ===" -ForegroundColor Cyan

# 1. Ejecutar macserial (en Windows escribe un aviso inofensivo por stderr sobre arc4random)
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$raw = (& $macserial -m MacBookPro16,2 -n 1 2>$null) -join "`n"
$ErrorActionPreference = $prevEap
$line = ($raw -split "`r?`n") | Where-Object { $_ -match "\|" } | Select-Object -First 1
if (-not $line) {
    Write-Error "No se pudo interpretar la salida de macserial.exe:`n$raw"
    exit 1
}

$parts  = $line -split "\|"
$serial = $parts[0].Trim()
$mlb    = $parts[1].Trim()
$uuid   = [guid]::NewGuid().ToString().ToUpper()

# 2. Preparar ROM (6 bytes)
[byte[]]$romBytes = New-Object byte[] 6
if ($MacAddress -ne "") {
    $cleanMac = $MacAddress -replace "[:\- ]", ""
    if ($cleanMac.Length -ne 12 -or $cleanMac -notmatch "^[0-9A-Fa-f]{12}$") {
        Write-Error "MacAddress inválida. Usa formato AA:BB:CC:DD:EE:FF (12 dígitos hexadecimales)."
        exit 1
    }
    for ($i = 0; $i -lt 6; $i++) {
        $romBytes[$i] = [Convert]::ToByte($cleanMac.Substring($i * 2, 2), 16)
    }
} else {
    # Prefijo OUI válido + 3 bytes aleatorios (unicast)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rand3 = New-Object byte[] 3
    $rng.GetBytes($rand3)
    $romBytes[0] = 0x3C; $romBytes[1] = 0x22; $romBytes[2] = 0xFB
    $romBytes[3] = $rand3[0]; $romBytes[4] = $rand3[1]; $romBytes[5] = $rand3[2]
}
$romBase64 = [Convert]::ToBase64String($romBytes)
$romHex    = ($romBytes | ForEach-Object { $_.ToString("X2") }) -join ":"

Write-Host ""
Write-Host "  Model:              MacBookPro16,2" -ForegroundColor Green
Write-Host "  SystemSerialNumber: $serial" -ForegroundColor Green
Write-Host "  MLB:                $mlb" -ForegroundColor Green
Write-Host "  SystemUUID:         $uuid" -ForegroundColor Green
Write-Host "  ROM:                $romHex (Base64: $romBase64)" -ForegroundColor Green
Write-Host ""

# 3. Inyectar en todos los config*.plist dentro de EFI\OC y USB-LISTO-PARA-COPIAR\EFI\OC (si existe)
$plists = @(Get-ChildItem -Path $ocDir -Filter "config*.plist")
$usbOcDir = Join-Path $rootDir "USB-LISTO-PARA-COPIAR\EFI\OC"
if (Test-Path $usbOcDir) {
    $plists += @(Get-ChildItem -Path $usbOcDir -Filter "config*.plist")
}
if ($plists.Count -eq 0) {
    Write-Error "No se encontraron archivos config*.plist en $ocDir"
    exit 1
}

function Set-GenericPlistValue {
    param(
        [string]$XmlText,
        [string]$KeyName,
        [string]$TagName,
        [string]$NewValue
    )
    $pattern = "(<key>$([regex]::Escape($KeyName))</key>\s*<$TagName>)(.*?)(</$TagName>)"
    if ($XmlText -notmatch $pattern) {
        # También soportar tag vacío auto-cerrado <string/> o <data/>
        $emptyPattern = "(<key>$([regex]::Escape($KeyName))</key>\s*)<$TagName\s*/>"
        if ($XmlText -match $emptyPattern) {
            return [regex]::Replace($XmlText, $emptyPattern, "`${1}<$TagName>$NewValue</$TagName>", 1)
        }
        throw "No se encontró la clave $KeyName ($TagName) en el plist."
    }
    return [regex]::Replace($XmlText, $pattern, "`${1}$NewValue`${3}", [System.Text.RegularExpressions.RegexOptions]::Singleline, [TimeSpan]::FromSeconds(5))
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

foreach ($p in $plists) {
    $content = [System.IO.File]::ReadAllText($p.FullName, [System.Text.Encoding]::UTF8)

    # Localizar bloque PlatformInfo -> Generic para no tocar otras claves
    $idx = $content.IndexOf("<key>PlatformInfo</key>")
    if ($idx -lt 0) {
        Write-Warning "Saltando $($p.Name): no contiene PlatformInfo."
        continue
    }
    $prefix = $content.Substring(0, $idx)
    $tail   = $content.Substring($idx)

    # Reemplazar solo la primera ocurrencia dentro de PlatformInfo > Generic
    $re = {
        param($text, $k, $tag, $val)
        $pat = "(<key>$([regex]::Escape($k))</key>\s*)(?:<$tag>.*?</$tag>|<$tag\s*/>)"
        $rx  = New-Object System.Text.RegularExpressions.Regex($pat, [System.Text.RegularExpressions.RegexOptions]::Singleline)
        return $rx.Replace($text, "`${1}<$tag>$val</$tag>", 1)
    }

    $tail = & $re $tail "MLB" "string" $mlb
    $tail = & $re $tail "ROM" "data" $romBase64
    $tail = & $re $tail "SystemSerialNumber" "string" $serial
    $tail = & $re $tail "SystemUUID" "string" $uuid

    [System.IO.File]::WriteAllText($p.FullName, $prefix + $tail, $utf8NoBom)
    Write-Host "Actualizado: $($p.Name)" -ForegroundColor Yellow

    if (Test-Path $ocval) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $valOut = (& $ocval $p.FullName 2>&1) -join "`n"
        $valCode = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
        if ($valCode -eq 0) {
            Write-Host "  ocvalidate OK" -ForegroundColor Green
        } else {
            Write-Warning "  ocvalidate reportó avisos:`n$valOut"
        }
    }
}

Write-Host ""
Write-Host "IMPORTANTE:" -ForegroundColor Cyan
Write-Host "1. Antes de iniciar sesión en iCloud/iMessage, verifica el serial $serial en:"
Write-Host "   https://checkcoverage.apple.com"
Write-Host "   (Debe decir 'Número de serie no válido' o que no se pudo comprobar; si corresponde a un Mac real, ejecuta este script de nuevo)."
Write-Host "2. Nunca compartas tu config.plist una vez generado tu SMBIOS."
