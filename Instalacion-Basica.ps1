#Requires -RunAsAdministrator
<#
  Instalación básica de Windows 11
  Orden: 1) Zona horaria y hora  2) Desactivar BitLocker  3) Ninite  4) Office 2019  5) Navegadores  6) Bloatware
         7) Sonidos  8) Energía  9) Arranque/servicios  10) Apps de inicio  11) Predeterminados  12) Barra de tareas
         13) Actualizar apps de Microsoft Store  14) Escritorio y Supremo
         15) Comprobar drivers  16) Limpieza de temporales (siempre los dos últimos)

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
$SupremoUrl  = "https://assets.nanosystems.com/public/download/Supremo.exe"   # Supremo portable (siempre la última versión)
$SupremoFile = "Supremo.exe"          # nombre con el que se deja en el escritorio
$ZonaHoraria = "Romance Standard Time"   # Madrid (Bruselas, Copenhague, Madrid, París)
$Home_URL    = "https://www.google.com/?hl=ca"
$Search_URL  = "https://www.google.com/search?q={searchTerms}&hl=ca"
$BloquearBuscadorChrome = $true    # $true = Google fijo (el usuario no puede cambiarlo)
$BloquearBuscadorEdge   = $true    # Edge usa Bing por defecto: sin bloqueo no se puede poner Google por política
$ServiciosExcluidos     = @()      # Servicios a NO deshabilitar (nombre o parte con *), p. ej. "*Realtek*", "*NVIDIA*", "AnyDesk"
$TipoEquipo             = "auto"   # "auto" (detecta batería), "pc" o "portatil"
$PantallaCorrienteMin   = 20       # minutos hasta apagar pantalla con corriente (PC y portátil)
$PantallaBateriaMin     = 10       # minutos hasta apagar pantalla con batería (solo portátil)
$PermitirDesanclar     = $false   # $true = el usuario puede quitar los iconos anclados (solo Windows 11 24H2/23H2 con KB5060829/KB5060826)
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

# --- Ejecuta Ninite y lo cierra solo cuando ha terminado de instalar ---
function Invoke-BotonCerrar($procesos) {
    foreach ($pr in $procesos) {
        $pr.Refresh()
        if ($pr.MainWindowHandle -eq [IntPtr]::Zero) { continue }
        try {
            $raiz = [System.Windows.Automation.AutomationElement]::FromHandle($pr.MainWindowHandle)
            $cond = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
                [System.Windows.Automation.ControlType]::Button)
            foreach ($b in $raiz.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)) {
                $n = $b.Current.Name -replace '&', ''
                if ($b.Current.IsEnabled -and $n -match '^(Close|Cerrar|Tancar|Done|Finish|Finalizar|Listo|Hecho|OK|Aceptar)$') {
                    $b.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    return $true
                }
            }
        } catch { }
    }
    return $false
}

function Wait-Ninite([string]$exe) {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    $nombre = [IO.Path]::GetFileNameWithoutExtension($exe)
    Start-Process -FilePath $exe | Out-Null
    $inicio = Get-Date; $sinHijos = 0; $inactivo = 0; $vistoHijo = $false; $ultimoIO = -1

    while ($true) {
        Start-Sleep -Seconds 3
        $ninite = @(Get-Process -Name $nombre -ErrorAction SilentlyContinue)
        if ($ninite.Count -eq 0) { return }          # Ninite ya se ha cerrado
        if (((Get-Date) - $inicio).TotalMinutes -gt 60) {
            Write-Warning "Ninite lleva más de 60 minutos; se continúa sin esperarlo."
            $ninite | Stop-Process -Force -ErrorAction SilentlyContinue
            return
        }

        # ¿Hay instaladores de las apps ejecutándose (procesos hijos de Ninite)?
        $todos = @(Get-CimInstance Win32_Process)
        $nivel = @($ninite | ForEach-Object { $_.Id })
        $desc  = @()
        for ($d = 0; $d -lt 6 -and $nivel.Count -gt 0; $d++) {
            $hijos = @($todos | Where-Object { $nivel -contains [int]$_.ParentProcessId -and $_.Name -ne "conhost.exe" })
            $desc += $hijos
            $nivel = @($hijos | ForEach-Object { [int]$_.ProcessId })
        }
        $extra = @($desc | Where-Object { $_.Name -notlike "$nombre*" })
        if ($extra.Count -gt 0) { $vistoHijo = $true; $sinHijos = 0 } else { $sinHijos += 3 }

        # ¿Ninite está descargando/escribiendo? (si su actividad de E/S no cambia, está parado)
        $io = ($todos | Where-Object { $ninite.Id -contains [int]$_.ProcessId } |
               ForEach-Object { [uint64]$_.ReadTransferCount + [uint64]$_.WriteTransferCount } |
               Measure-Object -Sum).Sum
        if ($io -eq $ultimoIO) { $inactivo += 3 } else { $inactivo = 0 }
        $ultimoIO = $io

        # 1) Ya instaló algo y lleva 20 s sin instaladores: pulsar el botón de cierre
        if ($vistoHijo -and $sinHijos -ge 20) {
            if (Invoke-BotonCerrar $ninite) { Start-Sleep -Seconds 5; continue }
        }
        # 2) Respaldo: si no hay botón y está parado mucho rato, cerrar la ventana
        if ($sinHijos -ge 120 -and $inactivo -ge 120 -and ($vistoHijo -or $inactivo -ge 300)) {
            $ninite | ForEach-Object { [void]$_.CloseMainWindow() }
            Start-Sleep -Seconds 5
            Stop-Process -Name $nombre -Force -ErrorAction SilentlyContinue
            return
        }
    }
}

# ---------------------------------------------------------
# PASO 1: Zona horaria (Madrid) y hora (lo primero: con la hora mal fallan las descargas HTTPS)
# ---------------------------------------------------------
Step 1 "Configurando zona horaria y hora"
try {
    if ((Get-TimeZone).Id -ne $ZonaHoraria) { Set-TimeZone -Id $ZonaHoraria }
    # Que Windows no vuelva a cambiar la zona automáticamente según la ubicación
    Set-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate" "Start" 4 "DWord"

    # Servicio de hora en automático y en marcha
    Set-Service -Name w32time -StartupType Automatic
    if ((Get-Service -Name w32time).Status -ne "Running") { Start-Service -Name w32time }

    # En equipos de dominio no se tocan los servidores de hora (los gestiona el dominio)
    if (-not (Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
        & w32tm.exe /config /manualpeerlist:"time.windows.com,0x9 pool.ntp.org,0x9" /syncfromflags:manual /reliable:no /update | Out-Null
    }

    $sincronizada = $false
    for ($intento = 1; $intento -le 3 -and -not $sincronizada; $intento++) {
        & w32tm.exe /resync /force | Out-Null
        if ($LASTEXITCODE -eq 0) { $sincronizada = $true } else { Start-Sleep -Seconds 5 }
    }
    if ($sincronizada) { Write-Host "Hora sincronizada con el servidor de hora." -ForegroundColor Green }
    else { Write-Warning "No se pudo sincronizar la hora (¿sin internet?). Revísala a mano." }

    Write-Host ("  Zona horaria: {0}" -f (Get-TimeZone).DisplayName)
    Write-Host ("  Fecha y hora actuales: {0:dd/MM/yyyy HH:mm:ss}" -f (Get-Date))
} catch {
    Write-Warning "No se pudo configurar la zona horaria u hora: $($_.Exception.Message)"
}

# ---------------------------------------------------------
# PASO 2: Desactivar BitLocker (antes de instalar nada: el equipo está casi vacío y descifra más rápido)
# ---------------------------------------------------------
Step 2 "Desactivando BitLocker"
# Evita que el cifrado de dispositivo de Windows 11 se vuelva a activar solo al iniciar sesión
Set-Reg "HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker" "PreventDeviceEncryption" 1 "DWord"

$nsBL = "root\CIMV2\Security\MicrosoftVolumeEncryption"
function Get-EstadoBL($vol) {
    # ConversionStatus: 0 = descifrado del todo; EncryptionPercentage = % que sigue cifrado
    Invoke-CimMethod -InputObject $vol -MethodName GetConversionStatus -Arguments @{ PrecisionFactor = 0 }
}
try {
    $volumenes = @(Get-CimInstance -Namespace $nsBL -ClassName Win32_EncryptableVolume -ErrorAction Stop |
                   Where-Object { $_.DriveLetter })
    $pendientes = @()
    foreach ($v in $volumenes) {
        try {
            $est = Get-EstadoBL $v
            if ($est.ConversionStatus -ne 0) { $pendientes += $v.DriveLetter }
        } catch { Write-Warning "  no se pudo leer el estado de $($v.DriveLetter) (¿bloqueada?)" }
    }

    if ($pendientes.Count -eq 0) {
        Write-Host "BitLocker ya está desactivado: no hay unidades cifradas." -ForegroundColor Green
    } else {
        foreach ($letra in $pendientes) {
            Write-Host "  descifrando $letra ..."
            & manage-bde.exe -off $letra | Out-Null
        }
        # Esperar a que termine el descifrado antes de empezar a instalar
        $limiteBL = (Get-Date).AddMinutes(120)
        do {
            Start-Sleep -Seconds 10
            $restan = @()
            foreach ($v in $volumenes | Where-Object { $pendientes -contains $_.DriveLetter }) {
                try {
                    $est = Get-EstadoBL $v
                    if ($est.ConversionStatus -ne 0) { $restan += ("{0} {1}%" -f $v.DriveLetter, $est.EncryptionPercentage) }
                } catch { }
            }
            if ($restan.Count -gt 0) { Write-Host ("  descifrando: " + ($restan -join "  ")) }
        } while ($restan.Count -gt 0 -and (Get-Date) -lt $limiteBL)

        if ($restan.Count -gt 0) { Write-Warning "El descifrado de BitLocker sigue en curso; se continúa con la instalación." }
        else { Write-Host "BitLocker desactivado y unidades descifradas." -ForegroundColor Green }
    }
} catch {
    Write-Warning "No se pudo consultar BitLocker (¿no disponible en este equipo?): $($_.Exception.Message)"
}

# ---------------------------------------------------------
# PASO 3: Ninite
# ---------------------------------------------------------
Step 3 "Instalando aplicaciones de Ninite"
Get-ReleaseAsset $NiniteFile $NiniteExe
Wait-Ninite $NiniteExe

# ---------------------------------------------------------
# PASO 4: Office 2019
# ---------------------------------------------------------
Step 4 "Instalando Office 2019"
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
# PASO 5: Navegadores (Chrome, Edge, Firefox)
# ---------------------------------------------------------
Step 5 "Configurando Chrome, Edge y Firefox"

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
        Set-Reg $root "DefaultSearchProviderKeyword"   "google.com"
        Set-Reg $root "DefaultSearchProviderSearchURL" $Search_URL
    } else {
        # Sin bloqueo: se quitan las claves por si una ejecución anterior las puso
        foreach ($c in $claves) { Remove-ItemProperty -Path $root -Name $c -ErrorAction SilentlyContinue }
    }
}
# Edge: sin asistente de primer inicio
Set-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Edge" "HideFirstRunExperience" 1 "DWord"
Write-Host "Políticas de Chrome y Edge escritas (solo las aplican navegadores en PCs gestionados)."

# Chrome en un PC normal: archivo initial_preferences (se lee al crear el perfil, no bloquea nada)
$chromeDir = @("C:\Program Files\Google\Chrome\Application", "C:\Program Files (x86)\Google\Chrome\Application") |
             Where-Object { Test-Path "$_\chrome.exe" } | Select-Object -First 1
if ($chromeDir) {
    $prefs = @"
{
  "homepage": "$Home_URL",
  "homepage_is_newtabpage": false,
  "browser": { "show_home_button": true },
  "session": { "restore_on_startup": 4, "startup_urls": [ "$Home_URL" ] }
}
"@
    [IO.File]::WriteAllText((Join-Path $chromeDir "initial_preferences"), $prefs, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "Chrome: página de inicio y arranque configurados (initial_preferences)."
} else {
    Write-Warning "Chrome no está instalado; se omite."
}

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
      "PreventInstalls": true,
      "Remove": ["Bing", "DuckDuckGo", "DuckDuckGo Lite", "Amazon.es", "Amazon.com", "Amazon.co.uk", "eBay",
                 "Wikipedia (es)", "Wikipedia (ca)", "Wikipedia (en)", "Qwant", "Qwant Junior", "Ecosia",
                 "Yahoo", "Yahoo! Search", "Yandex", "Baidu", "Startpage", "Twitter"]
    }
  }
}
"@
    [IO.File]::WriteAllText((Join-Path $dist "policies.json"), $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "Firefox configurado."
} else {
    Write-Warning "Firefox no está instalado; se omite."
}

# ---------------------------------------------------------
# PASO 6: Eliminar bloatware de Windows 11
# ---------------------------------------------------------
Step 6 "Eliminando bloatware"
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
# PASO 7: Sonidos del sistema (esquema "Sin sonido")
# ---------------------------------------------------------
Step 7 "Desactivando los sonidos del sistema"
Set-ItemProperty -Path "HKCU:\AppEvents\Schemes" -Name "(default)" -Value ".None"
Get-ChildItem -Path "HKCU:\AppEvents\Schemes\Apps" -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -eq ".Current" } |
    ForEach-Object { Set-ItemProperty -Path $_.PSPath -Name "(default)" -Value "" -ErrorAction SilentlyContinue }
# Sonido de inicio de Windows
Set-Reg "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\BootAnimation" "DisableStartupSound" 1 "DWord"
Set-Reg "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" "DisableStartupSound" 1 "DWord"
Write-Host "Sonidos desactivados para el usuario actual."

# ---------------------------------------------------------
# PASO 8: Plan de energía
# ---------------------------------------------------------
Step 8 "Configurando el plan de energía"
$esPortatil = switch ($TipoEquipo) {
    "pc"       { $false }
    "portatil" { $true }
    default    { [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) }
}
Write-Host ("Tipo de equipo: " + $(if ($esPortatil) { "portátil" } else { "sobremesa" }))

function Set-Energia([string]$opcion, [int]$minutos) {
    & powercfg.exe /change $opcion $minutos
    if ($LASTEXITCODE -ne 0) { Write-Warning "powercfg no pudo aplicar $opcion" }
}
# Con corriente (igual en PC y portátil): pantalla a los N min; suspender, hibernar y apagar disco: nunca (0)
Set-Energia "monitor-timeout-ac"   $PantallaCorrienteMin
Set-Energia "standby-timeout-ac"   0
Set-Energia "hibernate-timeout-ac" 0
Set-Energia "disk-timeout-ac"      0
# Con batería (solo portátil): pantalla a los N min; suspender, hibernar y apagar disco: nunca (0)
if ($esPortatil) {
    Set-Energia "monitor-timeout-dc"   $PantallaBateriaMin
    Set-Energia "standby-timeout-dc"   0
    Set-Energia "hibernate-timeout-dc" 0
    Set-Energia "disk-timeout-dc"      0
}
Write-Host "Plan de energía configurado."

# ---------------------------------------------------------
# PASO 9: Arranque y servicios (equivalente a msconfig)
# ---------------------------------------------------------
Step 9 "Configurando arranque y servicios"
$DataDir = Join-Path $env:ProgramData "InstalacionBasica"
New-Item -Path $DataDir -ItemType Directory -Force | Out-Null

# --- Detectar el antivirus instalado (para no tocarlo) ---
$avKeywords = @(); $avPaths = @(); $avDefender = $false
try   { $avList = @(Get-CimInstance -Namespace "root/SecurityCenter2" -ClassName "AntiVirusProduct" -ErrorAction Stop) }
catch { $avList = @(); Write-Warning "No se pudo consultar el antivirus instalado." }
foreach ($av in $avList) {
    $nombre = [string]$av.displayName
    Write-Host "  Antivirus detectado: $nombre"
    if ($nombre -match 'Defender|Windows Security|Seguridad de Windows') { $avDefender = $true; continue }
    $primera = ($nombre -split '\s+')[0]
    if ($primera.Length -ge 4) { $avKeywords += $primera }
    $exeAv = [string]$av.pathToSignedProductExe
    if ($exeAv -match '^[A-Za-z]:\\') {
        $dir   = Split-Path -Parent $exeAv
        $padre = Split-Path -Parent $dir
        if ($padre -and $padre -notmatch '^[A-Za-z]:\\(Program Files( \(x86\))?)?$') { $avPaths += $padre } else { $avPaths += $dir }
    }
}
if ($avList.Count -eq 0) { $avDefender = $true }

function Test-IsAV([string]$texto) {
    foreach ($k in $avKeywords) { if ($texto.IndexOf($k, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }
    foreach ($p in $avPaths)    { if ($texto.IndexOf($p, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }
    return $false
}

# --- Arrancar con el máximo de procesadores ---
$cpus = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
& bcdedit.exe /set '{current}' numproc $cpus | Out-Null
if ($LASTEXITCODE -eq 0) { Write-Host "Arranque configurado con $cpus procesadores." }
else { Write-Warning "No se pudo cambiar el número de procesadores de arranque." }

# --- Deshabilitar servicios que no son de Microsoft (salvo antivirus) ---
function Get-ExePath([string]$pathName) {
    if (-not $pathName) { return $null }
    if ($pathName -match '^\s*"([^"]+)"')       { $e = $Matches[1] }
    elseif ($pathName -match '^\s*(.+?\.exe)\b') { $e = $Matches[1] }
    else { return $null }
    return [Environment]::ExpandEnvironmentVariables($e)
}

# Replica lo que hace msconfig al desmarcar un servicio: guarda en el registro su tipo de inicio
# original (0=Boot, 1=System, 2=Automático, 3=Manual) y la fecha. Así sigue apareciendo en msconfig,
# desmarcado y con fecha, y se puede volver a marcar (o usar "Habilitar todos") para restaurarlo.
function Register-MsConfigServicio([string]$nombre, [string]$modo) {
    $tipo = switch ($modo) { "Boot" { 0 } "System" { 1 } "Auto" { 2 } "Manual" { 3 } default { 3 } }
    $ruta  = "HKLM:\SOFTWARE\Microsoft\Shared Tools\MSConfig\services\$nombre"
    $ahora = Get-Date
    try {
        Set-Reg $ruta $nombre   $tipo        "DWord"
        Set-Reg $ruta "YEAR"    $ahora.Year   "DWord"
        Set-Reg $ruta "MONTH"   $ahora.Month  "DWord"
        Set-Reg $ruta "DAY"     $ahora.Day    "DWord"
        Set-Reg $ruta "HOUR"    $ahora.Hour   "DWord"
        Set-Reg $ruta "MINUTE"  $ahora.Minute "DWord"
        Set-Reg $ruta "SECOND"  $ahora.Second "DWord"
    } catch {
        Write-Warning "  no se pudo registrar en msconfig: $nombre"
    }
}

$copia = @()
$servicios = Get-CimInstance Win32_Service | Where-Object { $_.StartMode -ne "Disabled" }
foreach ($svc in $servicios) {
    $exe = Get-ExePath $svc.PathName
    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { continue }
    $empresa = (Get-Item -LiteralPath $exe).VersionInfo.CompanyName
    if ($empresa -match "Microsoft") { continue }

    if (Test-IsAV "$($svc.Name) $($svc.DisplayName) $($svc.PathName)") {
        Write-Host "  conservado (antivirus): $($svc.DisplayName)"; continue
    }
    $excluido = $false
    foreach ($pat in $ServiciosExcluidos) { if ($svc.Name -like $pat -or $svc.DisplayName -like $pat) { $excluido = $true } }
    if ($excluido) { Write-Host "  conservado (lista de exclusión): $($svc.DisplayName)"; continue }

    $modoOriginal = if ($svc.StartMode -eq "Auto") { "Automatic" } else { $svc.StartMode }
    try {
        Set-Service -Name $svc.Name -StartupType Disabled -ErrorAction Stop
        Register-MsConfigServicio $svc.Name $svc.StartMode
        $copia += [pscustomobject]@{ Name = $svc.Name; DisplayName = $svc.DisplayName; StartMode = $modoOriginal }
        Write-Host "  deshabilitado: $($svc.DisplayName)"
    } catch {
        Write-Warning "  no se pudo deshabilitar: $($svc.DisplayName)"
    }
}
if ($copia.Count -gt 0) {
    $copia | Export-Csv -Path (Join-Path $DataDir "servicios-originales.csv") -NoTypeInformation -Encoding UTF8
    Write-Host "Copia de seguridad: $DataDir\servicios-originales.csv" -ForegroundColor Yellow
}

# ---------------------------------------------------------
# PASO 10: Apps de inicio (todas deshabilitadas salvo el antivirus)
# ---------------------------------------------------------
Step 10 "Deshabilitando apps de inicio"
# Se marcan como "Deshabilitado" igual que hace el Administrador de tareas (se pueden reactivar allí)
$bytesOff = [byte[]](3,0,0,0) + [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc())
$apr = "SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved"

function Disable-Inicio($rutaAprobado, $nombre, $textoAv) {
    if (Test-IsAV "$nombre $textoAv") { Write-Host "  conservado (antivirus): $nombre"; return }
    if ($avDefender -and $nombre -eq "SecurityHealth") { Write-Host "  conservado (Seguridad de Windows): $nombre"; return }
    if (-not (Test-Path $rutaAprobado)) { New-Item -Path $rutaAprobado -Force | Out-Null }
    New-ItemProperty -Path $rutaAprobado -Name $nombre -PropertyType Binary -Value $bytesOff -Force | Out-Null
    Write-Host "  deshabilitado: $nombre"
}

# Claves Run
$claves = @(
    @{ Run = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run";              Apr = "HKCU:\$apr\Run"   },
    @{ Run = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run";              Apr = "HKLM:\$apr\Run"   },
    @{ Run = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run";  Apr = "HKLM:\$apr\Run32" }
)
foreach ($c in $claves) {
    if (-not (Test-Path $c.Run)) { continue }
    $item = Get-Item $c.Run
    foreach ($nombre in $item.GetValueNames()) {
        if (-not $nombre) { continue }
        Disable-Inicio $c.Apr $nombre ([string]$item.GetValue($nombre))
    }
}

# Carpetas de inicio
$wsh = New-Object -ComObject WScript.Shell
$carpetas = @(
    @{ Dir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup";      Apr = "HKCU:\$apr\StartupFolder" },
    @{ Dir = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp";  Apr = "HKLM:\$apr\StartupFolder" }
)
foreach ($f in $carpetas) {
    if (-not (Test-Path $f.Dir)) { continue }
    foreach ($archivo in Get-ChildItem -LiteralPath $f.Dir -File -Force | Where-Object { $_.Name -ne "desktop.ini" }) {
        $destino = ""
        if ($archivo.Extension -eq ".lnk") { $destino = $wsh.CreateShortcut($archivo.FullName).TargetPath }
        Disable-Inicio $f.Apr $archivo.Name $destino
    }
}

# ---------------------------------------------------------
# PASO 11: Aplicaciones predeterminadas (Chrome + Acrobat)
# ---------------------------------------------------------
Step 11 "Estableciendo Chrome y Adobe Acrobat como predeterminados"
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

# ---------------------------------------------------------
# PASO 12: Barra de tareas (Edge, Chrome, Firefox, Explorador de archivos)
# ---------------------------------------------------------
Step 12 "Anclando apps en la barra de tareas"
# Método oficial de Microsoft: XML de diseño de la barra + política "Start Layout".
# Se aplica al cerrar sesión / reiniciar y sustituye los iconos anclados por defecto.
$menuInicio = Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs"
foreach ($acceso in @("Google Chrome.lnk", "Firefox.lnk")) {
    if (-not (Test-Path (Join-Path $menuInicio $acceso))) {
        Write-Warning "No se encuentra el acceso directo '$acceso' en el menú Inicio: ese icono no aparecerá en la barra."
    }
}
$pg = if ($PermitirDesanclar) { ' PinGeneration="1"' } else { '' }
$xmlBarra = @"
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate
    xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification"
    xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout"
    xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout"
    xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout"
    Version="1">
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
        <taskbar:DesktopApp DesktopApplicationID="MSEdge"$pg />
        <taskbar:DesktopApp DesktopApplicationLinkPath="%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\Google Chrome.lnk"$pg />
        <taskbar:DesktopApp DesktopApplicationLinkPath="%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\Firefox.lnk"$pg />
        <taskbar:DesktopApp DesktopApplicationID="Microsoft.Windows.Explorer"$pg />
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
"@
$dirBarra = Join-Path $env:ProgramData "InstalacionBasica"
New-Item -Path $dirBarra -ItemType Directory -Force | Out-Null
$xmlBarraPath = Join-Path $dirBarra "TaskbarLayout.xml"
[IO.File]::WriteAllText($xmlBarraPath, $xmlBarra, (New-Object System.Text.UTF8Encoding($false)))

$polExplorer = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"
Set-Reg $polExplorer "StartLayoutFile"   $xmlBarraPath "ExpandString"
Set-Reg $polExplorer "LockedStartLayout" 1 "DWord"
Write-Host "Barra de tareas configurada: Edge, Chrome, Firefox, Explorador. Se aplica al reiniciar o cerrar sesión." -ForegroundColor Yellow

# ---------------------------------------------------------
# PASO 13: Actualizar apps de Microsoft Store
# ---------------------------------------------------------
Step 13 "Actualizando apps de Microsoft Store"
$winget = Get-Command winget.exe -ErrorAction SilentlyContinue
if (-not $winget) {
    Write-Warning "winget no está disponible; actualiza las apps a mano desde Microsoft Store > Biblioteca."
} else {
    Write-Host "Buscando y actualizando apps de Microsoft Store (puede tardar varios minutos)..."
    try {
        & winget.exe upgrade --all --source msstore --silent --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -eq 0) { Write-Host "Apps de Microsoft Store actualizadas." -ForegroundColor Green }
        else { Write-Warning "winget terminó con código $LASTEXITCODE (puede que no hubiera nada que actualizar o que alguna app no se pudiera actualizar)." }
    } catch {
        Write-Warning "No se pudieron actualizar las apps de Microsoft Store: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------
# PASO 14: Escritorio limpio (Papelera, Este equipo y carpeta de usuario) + Supremo
# ---------------------------------------------------------
Step 14 "Preparando el escritorio"

# Iconos del sistema visibles en el escritorio (0 = mostrar)
$rutaIconos = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel"
$iconosEscritorio = [ordered]@{
    "{645FF040-5081-101B-9F08-00AA002F954E}" = "Papelera de reciclaje"
    "{20D04FE0-3AEA-1069-A2D8-08002B30309D}" = "Este equipo"
    "{59031a47-3f72-44a7-89c5-5595fe6b30ee}" = "Carpeta del usuario"
}
foreach ($clsid in $iconosEscritorio.Keys) {
    Set-Reg $rutaIconos $clsid 0 "DWord"
    Write-Host "  icono visible: $($iconosEscritorio[$clsid])"
}

# Quitar los accesos directos (.lnk y .url) del escritorio del usuario y del escritorio público
$escritorios = @([Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("CommonDesktopDirectory")) |
               Where-Object { $_ } | Select-Object -Unique
foreach ($d in $escritorios) {
    Get-ChildItem -LiteralPath $d -Force -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in ".lnk", ".url" } |
        ForEach-Object {
            Write-Host "  quitando acceso directo: $($_.Name)"
            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
        }
}

# Supremo (portable): se descarga siempre la última versión y se deja en el escritorio
$supremoDestino = Join-Path ([Environment]::GetFolderPath("Desktop")) $SupremoFile
try {
    Write-Host "Descargando Supremo ..."
    & curl.exe -L -s -S --fail -o $supremoDestino $SupremoUrl
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $supremoDestino)) { throw "Falló la descarga desde $SupremoUrl" }
    if ((Get-Item $supremoDestino).Length -lt 100KB) {
        Remove-Item $supremoDestino -Force -ErrorAction SilentlyContinue
        throw "El archivo descargado es demasiado pequeño (no parece el ejecutable de Supremo)"
    }
    Write-Host "Supremo añadido al escritorio." -ForegroundColor Green
} catch {
    Write-Warning "No se pudo añadir Supremo al escritorio: $($_.Exception.Message)"
}

# ---------------------------------------------------------
# PASO 15: Comprobar drivers (penúltimo paso)
# ---------------------------------------------------------
Step 15 "Comprobando drivers"
$avisoDrivers = @()
$textoError = @{
    1 = "mal configurado"; 3 = "driver dañado o falta de memoria"; 10 = "no puede iniciarse"
    12 = "conflicto de recursos"; 14 = "requiere reiniciar"; 18 = "hay que reinstalar el driver"
    19 = "registro dañado"; 28 = "sin driver instalado"; 31 = "no funciona correctamente"
    32 = "servicio del driver deshabilitado"; 39 = "driver dañado o ausente"
    43 = "Windows lo detuvo por un problema"; 52 = "driver sin firma válida"
}

# a) Dispositivos con error (se ignoran los deshabilitados a propósito y los no conectados)
$conError = @(Get-CimInstance Win32_PnPEntity |
    Where-Object { $_.ConfigManagerErrorCode -and ($_.ConfigManagerErrorCode -notin 22, 24, 45) })
foreach ($d in $conError) {
    $cod    = [int]$d.ConfigManagerErrorCode
    $motivo = if ($textoError.ContainsKey($cod)) { $textoError[$cod] } else { "código de error $cod" }
    $nombre = if ($d.Name) { $d.Name } else { "Dispositivo desconocido" }
    $avisoDrivers += "$nombre ($motivo)"
}

# b) Drivers más nuevos que ofrece Windows Update (solo se consulta, no se instala nada)
Write-Host "Consultando Windows Update (puede tardar un minuto)..."
try {
    $sesion   = New-Object -ComObject Microsoft.Update.Session
    $buscador = $sesion.CreateUpdateSearcher()
    $res      = $buscador.Search("IsInstalled=0 and Type='Driver'")
    foreach ($u in $res.Updates) { $avisoDrivers += "Actualización de driver pendiente: $($u.Title)" }
} catch {
    Write-Warning "No se pudo consultar Windows Update (¿sin conexión?): comprueba los drivers a mano."
}

if ($avisoDrivers.Count -gt 0) {
    Write-Host ""
    Write-Host "ATENCIÓN: faltan drivers o hay drivers sin actualizar:" -ForegroundColor Red
    foreach ($linea in $avisoDrivers) { Write-Host "  - $linea" -ForegroundColor Red }
} else {
    Write-Host "Drivers correctos: no hay dispositivos con error ni drivers pendientes." -ForegroundColor Green
}

# ---------------------------------------------------------
# PASO 16: Limpieza de temporales (siempre el último paso)
# ---------------------------------------------------------
Step 16 "Limpiando archivos temporales"
$carpetasTemp = @(
    (Join-Path $env:SystemRoot "Temp"),
    (Join-Path $env:SystemRoot "Prefetch"),
    (Join-Path $env:LOCALAPPDATA "Temp")
)
foreach ($carpeta in $carpetasTemp) {
    if (-not (Test-Path -LiteralPath $carpeta)) { continue }
    Write-Host "  limpiando: $carpeta"
    # Lo que esté en uso se omite sin dar error
    Get-ChildItem -LiteralPath $carpeta -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "Instalación básica completada. REINICIA el equipo para aplicar los predeterminados." -ForegroundColor Green
if ($avisoDrivers.Count -gt 0) {
    Write-Host "RECUERDA: faltan drivers o hay drivers sin actualizar ($($avisoDrivers.Count)). Revisa el paso 15." -ForegroundColor Red
}
