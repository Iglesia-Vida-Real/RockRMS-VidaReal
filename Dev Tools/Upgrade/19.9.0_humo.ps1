<#
.SYNOPSIS
    Prueba de humo de SOLO LECTURA después de desplegar Rock 19.9.0 (o las reservas de servicios especiales):
    pide las páginas clave del sitio y dice, por cada una, código HTTP, tiempo y si salió la página de error de Rock.

.DESCRIPTION
    Sin credenciales y sin sesión: solo peticiones GET, como las haría un visitante anónimo. No envía formularios,
    no llama acciones de bloques y no escribe en la BD (Rock sí registra la visita a las páginas públicas, como la de
    cualquier navegador).

    Qué se puede saber sin iniciar sesión:
      - Páginas públicas (login, Dar): deben responder 200 sin la página de error.
      - Páginas protegidas (reservas 860 y 1100, configuración 862, escáner 863, Wallet 993, QR 1038/1040/1041, check-in):
        Rock redirige al login. Eso prueba que el sitio arrancó, que la página existe (si no, 404) y que el layout
        compila; NO prueba el bloque. Los bloques se revisan a mano con sesión (ver la checklist del upgrade).
      - api/vidareal/wallet/v1/log solo acepta POST (y un POST escribe en ExceptionLog): se pide con GET y se
        espera 405. Un 404 significa que Rock.Rest.dll no trae el controlador de Wallet.
      - Bundles de los bloques de reservas: 200, con su fecha (Last-Modified) para confirmar que son los nuevos
        (el DLL y el bundle de un bloque van juntos).
      - La versión que muestra la página de login («Rock v19.9.0…») contra -VersionEsperada.

    La primera petición después de reiniciar el sitio puede tardar más de 2 minutos: por eso el tiempo límite por
    omisión es de 5 minutos. Guarda la salida en el Escritorio. Código de salida: 0 = todo OK, 1 = hay algo que REVISAR.

.PARAMETER BaseUrl
    Raíz del sitio. Por omisión http://localhost (correrlo en el propio servidor web). En desarrollo:
    http://localhost:6229.

.PARAMETER VersionEsperada
    Comienzo de la versión que debe mostrar la página de login. Por omisión 19.9.0. Vacío = no se revisa.

.PARAMETER TimeoutSeg
    Tiempo límite por petición, en segundos. Por omisión 300.

.PARAMETER CarpetaSalida
    Dónde guardar el resultado. Por omisión, el Escritorio.

.PARAMETER IgnorarCertificado
    Acepta el certificado aunque no corresponda al nombre (p. ej. https://localhost con el certificado del
    dominio público). Solo para esta prueba.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\19.9.0_humo.ps1
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File ".\Dev Tools\Upgrade\19.9.0_humo.ps1" -BaseUrl http://localhost:6229

.NOTES
    Windows PowerShell 5.1. No modifica nada. Responsable del upgrade: Fredy Ramirez.
    Pareja de BD: 19.9.0_humo_bd.sql.
#>
[CmdletBinding()]
param(
    [string]$BaseUrl = 'http://localhost',
    [string]$VersionEsperada = '19.9.0',
    [ValidateRange(5, 3600)][int]$TimeoutSeg = 300,
    [string]$CarpetaSalida = [Environment]::GetFolderPath('Desktop'),
    [switch]$IgnorarCertificado
)

$ErrorActionPreference = 'Stop'

$base = $null
if (-not [Uri]::TryCreate($BaseUrl.TrimEnd('/') + '/', [UriKind]::Absolute, [ref]$base) -or $base.Scheme -notin @('http', 'https')) {
    throw "BaseUrl no es una dirección http(s) válida: $BaseUrl"
}
if (-not (Test-Path -LiteralPath $CarpetaSalida -PathType Container)) { throw "No existe la carpeta de salida: $CarpetaSalida" }

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$validacionOriginal = [Net.ServicePointManager]::ServerCertificateValidationCallback
if ($IgnorarCertificado) {
    # Delegado compilado: un bloque de PowerShell como callback falla si se invoca desde otro hilo.
    if (-not ('VidaRealHumo.Certificados' -as [type])) {
        Add-Type -TypeDefinition @'
namespace VidaRealHumo {
    public static class Certificados {
        public static bool Aceptar(object sender, System.Security.Cryptography.X509Certificates.X509Certificate cert,
            System.Security.Cryptography.X509Certificates.X509Chain chain, System.Net.Security.SslPolicyErrors errors) { return true; }
        public static System.Net.Security.RemoteCertificateValidationCallback Delegado() { return Aceptar; }
    }
}
'@
    }
    [Net.ServicePointManager]::ServerCertificateValidationCallback = [VidaRealHumo.Certificados]::Delegado()
}

# Textos que solo aparecen cuando Rock o ASP.NET muestran un error (error.aspx, pantalla amarilla, bloque que no cargó).
$marcadoresError = @(
    'Rock - Error',
    "That Wasn't Supposed To Happen",
    'class="error-wrap"',
    "Server Error in '",
    '<title>Runtime Error</title>',
    'Error Loading Block'
)

# Tipo: Publica = debe dar 200 · Protegida = 200 o redirección al login · Api405 = debe dar 405 · Estatico = debe dar 200.
$pruebas = @(
    @{ Nombre = 'Login (página 3)';                      Ruta = 'page/3';    Tipo = 'Publica';   Version = $true }
    @{ Nombre = 'Reservas — app (860)';                  Ruta = 'page/860';  Tipo = 'Protegida' }
    @{ Nombre = 'Reservas — servicios especiales (1100)'; Ruta = 'page/1100'; Tipo = 'Protegida' }
    @{ Nombre = 'Reservas — Configuración Domingos (862)'; Ruta = 'page/862'; Tipo = 'Protegida' }
    @{ Nombre = 'Reservas — escáner de la puerta (863)'; Ruta = 'page/863';  Tipo = 'Protegida' }
    @{ Nombre = 'Check-in (checkin)';                    Ruta = 'checkin';   Tipo = 'Protegida' }
    @{ Nombre = 'Dar (962)';                             Ruta = 'page/962';  Tipo = 'Publica' }
    @{ Nombre = 'Wallet — plantillas (993)';             Ruta = 'page/993';  Tipo = 'Protegida' }
    @{ Nombre = 'QR — códigos (1038)';                   Ruta = 'page/1038'; Tipo = 'Protegida' }
    @{ Nombre = 'QR — uso (1040)';                       Ruta = 'page/1040'; Tipo = 'Protegida' }
    @{ Nombre = 'QR — reportería (1041)';                Ruta = 'page/1041'; Tipo = 'Protegida' }
    @{ Nombre = 'API Wallet: log con GET';               Ruta = 'api/vidareal/wallet/v1/log'; Tipo = 'Api405' }
    @{ Nombre = 'Bundle: app de reservas';               Ruta = 'Obsidian/Blocks/QREVENT/SundayServiceRegistration.obs.js';  Tipo = 'Estatico' }
    @{ Nombre = 'Bundle: Configuración Domingos';        Ruta = 'Obsidian/Blocks/QREVENT/SundayServiceCapacityAdmin.obs.js'; Tipo = 'Estatico' }
    @{ Nombre = 'Bundle: escáner de la puerta';          Ruta = 'Obsidian/Blocks/QREVENT/ReservationScanner.obs.js';         Tipo = 'Estatico' }
)

$maxSaltos = 5
$maxCuerpo = 2MB

function Get-WebException([Exception]$e) {
    while ($e) {
        if ($e -is [Net.WebException]) { return $e }
        $e = $e.InnerException
    }
    return $null
}

# Una petición GET sin seguir redirecciones. Devuelve código, Location, Last-Modified, tamaño y el comienzo del cuerpo.
function Invoke-Get([Uri]$uri) {
    $r = @{ Codigo = 0; Location = $null; Modificado = $null; Bytes = 0; Cuerpo = ''; Error = $null }
    $req = [Net.HttpWebRequest]::Create($uri)
    $req.Method = 'GET'
    $req.AllowAutoRedirect = $false
    $req.UseDefaultCredentials = $false
    $req.Credentials = $null
    $req.Timeout = $TimeoutSeg * 1000
    $req.ReadWriteTimeout = $TimeoutSeg * 1000
    $req.UserAgent = 'VidaReal-Humo/19.9.0 (PowerShell; solo lectura)'
    $req.Accept = '*/*'
    $req.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate

    $resp = $null
    try {
        try {
            $resp = $req.GetResponse()
        }
        catch {
            $we = Get-WebException $_.Exception
            if ($we -and $we.Response) { $resp = $we.Response }     # 4xx / 5xx: también traen cuerpo
            elseif ($we) { $r.Error = "$($we.Status): $($we.Message)"; return $r }
            else { $r.Error = $_.Exception.Message; return $r }
        }

        $r.Codigo = [int]$resp.StatusCode
        $r.Location = $resp.Headers['Location']
        $r.Modificado = $resp.Headers['Last-Modified']

        $stream = $resp.GetResponseStream()
        $ms = New-Object IO.MemoryStream
        try {
            $buf = New-Object byte[] 65536
            while ($ms.Length -lt $maxCuerpo) {
                $n = $stream.Read($buf, 0, $buf.Length)
                if ($n -le 0) { break }
                $ms.Write($buf, 0, $n)
            }
            $r.Bytes = $ms.Length
            $r.Cuerpo = [Text.Encoding]::UTF8.GetString($ms.ToArray())
        }
        catch {
            $r.Error = 'lectura del cuerpo: ' + $_.Exception.Message
        }
        finally {
            $ms.Dispose()
            if ($stream) { $stream.Dispose() }
        }
    }
    finally {
        if ($resp) { $resp.Close() }
    }
    return $r
}

function Test-EsLogin([string]$url) {
    return $url -match '(?i)/page/3(\?|$)' -or $url -match '(?i)/login(\?|/|$)'
}

$lineas = New-Object System.Collections.Generic.List[string]
function Add-Linea([string]$t = '', [string]$color) {
    $lineas.Add($t)
    if ($color) { Write-Host $t -ForegroundColor $color } else { Write-Host $t }
}

$resultados = New-Object System.Collections.Generic.List[object]
$inicio = Get-Date
Add-Linea ("Prueba de humo 19.9.0 — {0} — {1} — equipo {2}" -f $base.AbsoluteUri, $inicio.ToString('yyyy-MM-dd HH:mm:ss'), $env:COMPUTERNAME)
Add-Linea 'Solo lectura: peticiones GET sin credenciales.'
Add-Linea ''

try {
    foreach ($p in $pruebas) {
        $uri = New-Object Uri($base, $p.Ruta)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $primerCodigo = 0
        $saltos = 0
        $nota = New-Object System.Collections.Generic.List[string]
        $r = $null
        $pideLogin = $false
        $otroHost = $false

        while ($true) {
            $r = Invoke-Get $uri
            if ($primerCodigo -eq 0) { $primerCodigo = $r.Codigo }
            if ($r.Error -or $r.Codigo -lt 300 -or $r.Codigo -ge 400 -or -not $r.Location) { break }

            $destino = New-Object Uri($uri, $r.Location)
            if (Test-EsLogin $destino.AbsoluteUri) { $pideLogin = $true }
            if ($destino.Host -ne $base.Host) {
                $otroHost = $true
                $nota.Add("redirige a otro equipo ($($destino.Host)); no se sigue: correr con -BaseUrl $($destino.Scheme)://$($destino.Host)")
                break
            }
            if ($saltos -ge $maxSaltos) { $nota.Add("más de $maxSaltos redirecciones"); break }
            $saltos++
            $uri = $destino
        }
        $sw.Stop()

        # En un bundle de JavaScript esos textos pueden aparecer como literales: ahí solo cuenta el código HTTP.
        $hallados = @()
        if ($p.Tipo -ne 'Estatico' -and $r.Cuerpo) {
            $hallados = @($marcadoresError | Where-Object { $r.Cuerpo.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
        }
        $sinTerminar = $otroHost -or ($r.Codigo -ge 300 -and $r.Codigo -lt 400)
        $ok = $true

        if ($r.Error) {
            $ok = $false
            $nota.Add("sin respuesta ($($r.Error))")
        }
        elseif ($hallados.Count -gt 0) {
            $ok = $false
            $nota.Add('PÁGINA DE ERROR: «' + ($hallados -join '», «') + '»')
        }
        elseif ($sinTerminar) {
            # Redirección que no se siguió (otro equipo, demasiados saltos) o 3xx sin Location: la nota ya dice cuál.
            $ok = $false
            if ($nota.Count -eq 0) { $nota.Add('redirección sin destino') }
        }
        else {
            switch ($p.Tipo) {
                'Publica' {
                    if ($r.Codigo -ne 200) { $ok = $false; $nota.Add('se esperaba 200') }
                    elseif ($pideLogin) { $ok = $false; $nota.Add('pide iniciar sesión y debería ser pública') }
                }
                'Protegida' {
                    if ($r.Codigo -ne 200) {
                        $ok = $false
                        if ($r.Codigo -eq 404) { $nota.Add('la página o la ruta no existe') } else { $nota.Add('se esperaba 200 o el login') }
                    }
                    elseif ($pideLogin) { $nota.Add('protegida: redirige al login (correcto sin sesión; el bloque se revisa a mano)') }
                    else { $nota.Add('respondió sin pedir sesión') }
                }
                'Api405' {
                    if ($r.Codigo -eq 405) { $nota.Add('405 esperado: la ruta existe y solo acepta POST') }
                    elseif ($r.Codigo -eq 404) { $ok = $false; $nota.Add('404: la ruta no está registrada (¿Rock.Rest.dll sin el controlador de Wallet?)') }
                    else { $ok = $false; $nota.Add('se esperaba 405') }
                }
                'Estatico' {
                    if ($r.Codigo -ne 200) { $ok = $false; $nota.Add('falta el archivo en RockWeb\Obsidian\Blocks') }
                    elseif ($r.Modificado) {
                        $f = [DateTime]::MinValue
                        if ([DateTime]::TryParse($r.Modificado, [ref]$f)) { $nota.Add('archivo del ' + $f.ToString('yyyy-MM-dd HH:mm')) } else { $nota.Add("Last-Modified: $($r.Modificado)") }
                    }
                }
            }
        }

        if ($ok -and $p.Version) {
            $m = [regex]::Match($r.Cuerpo, 'Rock v(\d+(\.\d+){1,3})')
            if ($m.Success) {
                $nota.Add('muestra Rock v' + $m.Groups[1].Value)
                if ($VersionEsperada -and -not $m.Groups[1].Value.StartsWith($VersionEsperada)) {
                    $ok = $false
                    $nota.Add("se esperaba $VersionEsperada")
                }
            }
            elseif ($VersionEsperada) {
                $ok = $false
                $nota.Add('la página no muestra la versión de Rock')
            }
        }

        $resultados.Add([pscustomobject]@{
                Veredicto = $(if ($ok) { 'OK' } else { 'REVISAR' })
                Http      = $(if ($primerCodigo -eq $r.Codigo -or $r.Codigo -eq 0) { "$primerCodigo" } else { "$primerCodigo>$($r.Codigo)" })
                Seg       = [Math]::Round($sw.Elapsed.TotalSeconds, 2)
                KB        = [Math]::Round($r.Bytes / 1KB, 1)
                Prueba    = $p.Nombre
                Ruta      = '/' + $p.Ruta
                Nota      = ($nota -join '; ')
            })

        $ult = $resultados[$resultados.Count - 1]
        Add-Linea ('{0,-8} {1,-8} {2,7:N2} s {3,8:N1} KB  {4}' -f $ult.Veredicto, $ult.Http, $ult.Seg, $ult.KB, $ult.Prueba) $(if ($ok) { 'Green' } else { 'Red' })
        Add-Linea ('{0,-8} {1}{2}' -f '', $ult.Ruta, $(if ($ult.Nota) { '  ->  ' + $ult.Nota } else { '' }))

        # Sin ninguna respuesta (sitio caído, colgado o tiempo agotado): no se espera otra vez por cada página.
        if ($r.Error -and $r.Codigo -eq 0) {
            $sinCorrer = $pruebas.Count - $resultados.Count
            if ($sinCorrer -gt 0) { Add-Linea "SE DETUVO: el sitio no responde; quedaron $sinCorrer pruebas sin correr." 'Red' }
            break
        }
    }
}
finally {
    [Net.ServicePointManager]::ServerCertificateValidationCallback = $validacionOriginal
}

$malas = @($resultados | Where-Object { $_.Veredicto -ne 'OK' })
Add-Linea ''
Add-Linea ('TOTAL: {0} pruebas — OK {1} — REVISAR {2} — {3:N0} s' -f $resultados.Count, ($resultados.Count - $malas.Count), $malas.Count, ((Get-Date) - $inicio).TotalSeconds) $(if ($malas.Count -eq 0) { 'Green' } else { 'Red' })
Add-Linea 'Columna Http: «302>200» = primera respuesta 302 y, siguiendo la redirección, 200.'
if ($malas.Count -gt 0) {
    Add-Linea 'Ver el error real: abrir la página en el propio servidor (http://localhost/…) o el Visor de eventos; después correr 19.9.0_humo_bd.sql.'
}

$archivo = Join-Path $CarpetaSalida ('19.9.0_humo_' + $inicio.ToString('yyyyMMdd_HHmmss') + '.txt')
[IO.File]::WriteAllLines($archivo, $lineas, (New-Object Text.UTF8Encoding($true)))
Write-Host ''
Write-Host "Resultado guardado en: $archivo"

if ($malas.Count -gt 0) { exit 1 }
exit 0
