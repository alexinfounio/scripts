#Requires -RunAsAdministrator
<#
  Instalación básica de Windows 11
  Orden: 1) Ninite  2) Office 2019  3) Navegadores  4) Bloatware  5) Predeterminados

  Uso (PowerShell como administrador):
    irm https://raw.githubusercontent.com/alexinfounio/scripts/main/Instalacion-Basica.ps1 | iex

  Los .exe se descargan solos desde un Release de un repo privado (pide un token).
#>

# ===================== CONFIGURACIÓN =====================
$GH_Owner    = "alexinfounio"          # tu usuario de GitHub
$GH_Repo     = "instaladores"          # repo PRIVADO donde está el Release con los .exe
$GH_Tag      = "v1"                    # etiqueta del Release
$NiniteFile  = "ninite.exe"            # nombre del archivo dentro del Release
$OfficeFile  = "Office2019.exe"         # nombre del archivo dentro del Release
$OfficeArgs  = ""                      # Argumentos de instalación silenciosa si tu exe los admite
$Home_URL    = "https://www.google.cat"
$Search_URL  = "https://www.google.cat/search?q={searchTerms}"
$BloquearBuscadorChrome = $false   # $true = Google fijo (el usuario no puede cambiarlo)
$BloquearBuscadorEdge   = $true    # Edge usa Bing por defecto: sin bloqueo no se puede poner Google por política
# =========================================================

$ErrorActionPreference = "Stop"
$ProgressPreference    = "SilentlyContinue"

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "Ejecuta PowerShell como administrador."
}

# Carpeta de trabajo y token (se pide al ejecutar; NO se guarda en el script)
$WorkDir    = Join-Path $env:TEMP "InstalacionBasica"
New-Item -Path $WorkDir -ItemType Directory -Force | Out-Null
$NiniteExe  = Join-Path $WorkDir $NiniteFile
$OfficeExe  = Join-Path $WorkDir $OfficeFile

# El token se toma de la variable GH_TOKEN; si no existe, se pide en pantalla (visible)
$Token = $env:GH_TOKEN
if (-not $Token) { $Token = Read-Host "Token de GitHub (pega con clic derecho; Intro si el repo es publico)" }
$Token  = ($Token -replace '[^\x21-\x7E]', '')   # quita espacios, saltos de línea y caracteres de control
if ($Token -and ($Token.Length -lt 30 -or $Token -notmatch '^[A-Za-z0-9_]+$')) {
    throw "El token no parece válido (longitud $($Token.Length)). Cópialo de nuevo desde GitHub y pégalo con clic derecho."
}

function Get-ReleaseAsset($nombre, $destino) {
    Write-Host "Descargando $nombre ..."
    if (-not $Token) {
        # Sin token: el Release debe ser publico
        $url = "https://github.com/$GH_Owner/$GH_Repo/releases/download/$GH_Tag/$nombre"
        & curl.exe -L -s -S --fail -o $destino $url
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $destino)) { throw "Falló la descarga de $nombre (¿el repo es público?)" }
        return
    }
    $h   = @{ Authorization = "Bearer $Token"; Accept = "application/vnd.github+json" }
    $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$GH_Owner/$GH_Repo/releases/tags/$GH_Tag" -Headers $h
    $a   = $rel.assets | Where-Object { $_.name -eq $nombre }
    if (-not $a) { throw "No hay ningún archivo '$nombre' en el Release $GH_Tag" }
    # curl.exe (incluido en Windows 11) gestiona bien la redirección sin reenviar el token
    & curl.exe -L -s -S --fail -H "Authorization: Bearer $Token" -H "Accept: application/octet-stream" -o $destino $a.url
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $destino)) { throw "Falló la descarga de $nombre" }
}

function Step($n, $texto) {
    Write-Host ""
    Write-Host ("=== PASO " + $n + ": " + $texto + " ===") -ForegroundColor Cyan
}

function Set-Reg($path, $name, $value, $type = "String") {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $type -Force | Out-Null
}

# ---------------------------------------------------------
# PASO 1: Ninite
# ---------------------------------------------------------
Step 1 "Instalando aplicaciones de Ninite"
Get-ReleaseAsset $NiniteFile $NiniteExe
Start-Process -FilePath $NiniteExe -Wait
# Ninite puede lanzar procesos hijos: esperamos a que terminen
while (Get-Process | Where-Object { $_.Name -like "Ninite*" }) { Start-Sleep -Seconds 5 }

# ---------------------------------------------------------
# PASO 2: Office 2019
# ---------------------------------------------------------
Step 2 "Instalando Office 2019"
Get-ReleaseAsset $OfficeFile $OfficeExe
if ($OfficeArgs) { Start-Process -FilePath $OfficeExe -ArgumentList $OfficeArgs -Wait }
else             { Start-Process -FilePath $OfficeExe -Wait }

# Los instaladores Click-to-Run suelen devolver el control antes de acabar:
Write-Host "Esperando a que Office termine de instalarse..."
$timeout = (Get-Date).AddMinutes(60)
do {
    Start-Sleep -Seconds 10
    $enCurso  = Get-Process -Name "setup", "OfficeC2RClient" -ErrorAction SilentlyContinue
    $instalado = (Test-Path "C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE") -or
                 (Test-Path "C:\Program Files (x86)\Microsoft Office\root\Office16\WINWORD.EXE")
} while ((-not $instalado -or $enCurso) -and (Get-Date) -lt $timeout)

if (-not $instalado) { Write-Warning "No se detecta Word tras la instalación. Revisa Office manualmente." }

# ---------------------------------------------------------
# PASO 3: Navegadores (Chrome, Edge, Firefox)
# ---------------------------------------------------------
Step 3 "Configurando Chrome, Edge y Firefox"

# Chrome y Edge (políticas por registro)
foreach ($b in @(
    @{ Root = "HKLM:\SOFTWARE\Policies\Google\Chrome";  Bloquear = $BloquearBuscadorChrome },
    @{ Root = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"; Bloquear = $BloquearBuscadorEdge })) {
    $root = $b.Root
    Set-Reg $root "HomepageLocation"              $Home_URL
    Set-Reg $root "HomepageIsNewTabPage"          0 "DWord"
    Set-Reg $root "ShowHomeButton"                1 "DWord"
    Set-Reg $root "RestoreOnStartup"              4 "DWord"
    Set-Reg "$root\RestoreOnStartupURLs" "1"      $Home_URL
    Set-Reg $root "NewTabPageLocation"            $Home_URL

    $claves = @("DefaultSearchProviderEnabled", "DefaultSearchProviderName",
                "DefaultSearchProviderKeyword", "DefaultSearchProviderSearchURL")
    if ($b.Bloquear) {
        Set-Reg $root "DefaultSearchProviderEnabled"   1 "DWord"
        Set-Reg $root "DefaultSearchProviderName"      "Google"
        Set-Reg $root "DefaultSearchProviderKeyword"   "google.cat"
        Set-Reg $root "DefaultSearchProviderSearchURL" $Search_URL
    } else {
        # Sin bloqueo: se quitan las claves por si una ejecución anterior las puso
        foreach ($c in $claves) { Remove-ItemProperty -Path $root -Name $c -ErrorAction SilentlyContinue }
    }
}
# Edge: sin asistente de primer inicio
Set-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Edge" "HideFirstRunExperience" 1 "DWord"
Write-Host "Chrome y Edge configurados."

# Firefox (policies.json)
$ffDir = @("C:\Program Files\Mozilla Firefox", "C:\Program Files (x86)\Mozilla Firefox") |
         Where-Object { Test-Path "$_\firefox.exe" } | Select-Object -First 1
if ($ffDir) {
    $dist = Join-Path $ffDir "distribution"
    New-Item -Path $dist -ItemType Directory -Force | Out-Null
    $json = @"
{
  "policies": {
    "Homepage": { "URL": "$Home_URL", "Locked": false, "StartPage": "homepage" },
    "SearchEngines": {
      "Default": "Google",
      "Remove": ["Bing", "DuckDuckGo", "Amazon.es", "Amazon.com", "eBay", "Wikipedia (es)", "Wikipedia (ca)", "Wikipedia (en)", "Qwant", "Ecosia", "Yahoo"]
    }
  }
}
"@
    Set-Content -Path (Join-Path $dist "policies.json") -Value $json -Encoding UTF8
    Write-Host "Firefox configurado."
} else {
    Write-Warning "Firefox no está instalado; se omite."
}

# ---------------------------------------------------------
# PASO 4: Eliminar bloatware de Windows 11
# ---------------------------------------------------------
Step 4 "Eliminando bloatware"
$bloat = @(
    "Microsoft.BingNews", "Microsoft.BingWeather", "Microsoft.BingSearch",
    "Microsoft.GetHelp", "Microsoft.Getstarted", "Microsoft.MicrosoftOfficeHub",
    "Microsoft.MicrosoftSolitaireCollection", "Microsoft.People",
    "Microsoft.WindowsFeedbackHub", "Microsoft.ZuneMusic", "Microsoft.ZuneVideo",
    "Clipchamp.Clipchamp", "Microsoft.Todos", "Microsoft.PowerAutomateDesktop",
    "Microsoft.GamingApp", "Microsoft.XboxApp", "Microsoft.Xbox.TCUI",
    "Microsoft.XboxGameOverlay", "Microsoft.XboxGamingOverlay",
    "Microsoft.XboxIdentityProvider", "Microsoft.XboxSpeechToTextOverlay",
    "Microsoft.YourPhone", "MicrosoftTeams", "MSTeams",
    "Microsoft.OutlookForWindows", "Microsoft.Copilot", "Microsoft.549981C3F5F10",
    "Microsoft.MicrosoftStickyNotes", "Microsoft.WindowsMaps",
    "MicrosoftCorporationII.QuickAssist", "Microsoft.Office.OneNote",
    "*CandyCrush*", "*Disney*", "*Spotify*", "*TikTok*", "*Instagram*",
    "*Facebook*", "*LinkedIn*", "*Netflix*", "*Amazon*", "*Twitter*", "*PrimeVideo*"
)
foreach ($app in $bloat) {
    Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue |
        Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
    Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like $app } |
        Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
    Write-Host "  procesado: $app"
}

# ---------------------------------------------------------
# PASO 5: Aplicaciones predeterminadas (Chrome + Acrobat)
# ---------------------------------------------------------
Step 5 "Estableciendo Chrome y Adobe Acrobat como predeterminados"
# Windows 11 bloquea (UCPD.sys) los cambios por script en el registro del usuario, pero
# permite la política oficial "DefaultAssociationsConfiguration" (se aplica al iniciar sesión).
$assocDir = Join-Path $env:ProgramData "InstalacionBasica"
New-Item -Path $assocDir -ItemType Directory -Force | Out-Null
$assocXml = Join-Path $assocDir "DefaultAssociations.xml"

@"
<?xml version="1.0" encoding="UTF-8"?>
<DefaultAssociations>
  <Association Identifier="http"  ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier="https" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier=".htm"  ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier=".html" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier=".pdf"  ProgId="AcroExch.Document.DC" ApplicationName="Adobe Acrobat" />
</DefaultAssociations>
"@ | Set-Content -Path $assocXml -Encoding UTF8

# Política para los usuarios existentes (se aplica en el próximo inicio de sesión)
Set-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" "DefaultAssociationsConfiguration" $assocXml
# Y para los usuarios nuevos que se creen en este equipo
& dism.exe /Online /Import-DefaultAppAssociations:"$assocXml" | Out-Null

Write-Host "Asociaciones configuradas. Se aplicarán al reiniciar o cerrar sesión." -ForegroundColor Yellow

Write-Host ""
Write-Host "Instalación básica completada. REINICIA el equipo para aplicar los predeterminados." -ForegroundColor Green
