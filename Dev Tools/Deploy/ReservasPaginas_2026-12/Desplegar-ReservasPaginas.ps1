<#
.SYNOPSIS
    Despliegue de las dos páginas de reserva (2026-12): la 860 solo domingos y una página nueva para los servicios
    especiales. Sube SOLO Rock.Blocks.dll (+ .pdb) y el bundle de SundayServiceRegistration (+ .map).

.DESCRIPTION
    Se corre en el servidor web de prod, desde la carpeta herramientas\ del kit. Cuatro modos:

      Revisar    Solo lectura. Antes de la ventana y al empezarla. Comprueba:
                 - que los 4 archivos de prod son los del kit 19.9.0 P7 (nadie desplegó otra cosa) o ya los del kit nuevo;
                 - que Rock.dll, Rock.ViewModels.dll y Rock.Rest.dll son los del P7 (este kit se probó con ellos);
                 - que los archivos del kit coinciden con su MANIFIESTO_SHA256.csv;
                 - que no hay app_offline.htm y que el sitio responde.
      Aplicar    Repite Revisar; si todo está OK, respalda los 4 archivos de prod en -Respaldo (verifica el respaldo),
                 copia los del kit (el DLL al final: su copia reinicia el sitio), verifica cada uno y espera a que el
                 sitio responda con el bundle nuevo. Si una copia falla, restaura solo y termina en rojo.
      Verificar  Solo lectura. Prod = kit nuevo, el sitio responde y entrega el bundle nuevo.
      Reversa    Restaura los 4 archivos desde -Respaldo (solo si el respaldo es exactamente el del P7) y espera al
                 sitio. No toca la BD (este despliegue no tiene SQL).

    No toca web.config, la BD, IIS ni ningún otro archivo. No muestra ni lee secretos. El resultado queda en el
    Escritorio. Código de salida: 0 = OK; 1 = algo que revisar o se detuvo.

.EXAMPLE
    cd C:\upgrade-reservas-paginas\kit_reservas_paginas_2026-12-09\herramientas
    powershell -ExecutionPolicy Bypass -File .\Desplegar-ReservasPaginas.ps1 -Modo Revisar
#>
param(
    [ValidateSet('Revisar', 'Aplicar', 'Verificar', 'Reversa')][string]$Modo = 'Revisar',
    [string]$RockWeb = 'C:\inetpub\wwwroot',
    [string]$Kit,
    [string]$Respaldo = 'C:\deploy-backup\reservas-paginas-2026-12',
    [string]$BaseUrl = 'http://localhost',
    [int]$EsperaSeg = 420,
    # Solo para probar el script en desarrollo: no pide nada al sitio.
    [switch]$SinSitio
)

$ErrorActionPreference = 'Stop'

if ( -not $Kit ) { $Kit = Split-Path -Parent $PSScriptRoot }

# Los 4 archivos del despliegue, en el orden de copia: el DLL al final (su copia recicla el sitio).
$Archivos = @(
    'Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js.map',
    'Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js',
    'Bin\Rock.Blocks.pdb',
    'Bin\Rock.Blocks.dll'
)

# Lo que hay hoy en prod: kit_19.9.0_2026-12-04_P7 (commit 55439dcdcf), desplegado el 2026-12-07.
$AntesP7 = @{
    'Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js.map' = '22A8F793C62BB9F52940744597598BCD36A92E50F6999AEE422EE90CD3DF98A0'
    'Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js'     = '48FB15CD288705C8E408D6739ACD79B8EE38CBD0EB10E3DE86AB595E786E1D36'
    'Bin\Rock.Blocks.pdb'                                          = 'D772B9676C710E2CEEBDB1016D42F48AC44524C01E2A01E0515A9F632525D97D'
    'Bin\Rock.Blocks.dll'                                          = 'A25147918A82A5978262029EA6B2F805B974CA5E4DAFA708B807861028F4EC2F'
}

# DLLs del fork que NO se suben: el Rock.Blocks.dll nuevo se probó con estas (trampa 8 del CLAUDE.md).
$SinCambioP7 = @{
    'Bin\Rock.dll'            = '3C2844394864E1AF249F2468904DF5CBCFB0B130BF56E455A577A313D6F52953'
    'Bin\Rock.ViewModels.dll' = '4C24859CAC7BFEA03DC47E67767FA6DAB9F6538E650B73425A964EF2D6398ABC'
    'Bin\Rock.Rest.dll'       = '91A6A083773AA70556A792C4B2459C6B3AC0F17EC648E20B9C4D65BD17278800'
}

$RutaBundleWeb = '/Obsidian/Blocks/QREVENT/SundayServiceRegistration.obs.js'

$Salida = Join-Path ( [Environment]::GetFolderPath( 'Desktop' ) ) ( 'ReservasPaginas_{0}_{1}.txt' -f $Modo, ( Get-Date -Format 'yyyyMMdd_HHmmss' ) )
$script:Revisar = 0

function Out-Linea( [string]$t, [string]$color ) {
    if ( $color ) { Write-Host $t -ForegroundColor $color } else { Write-Host $t }
    Add-Content -LiteralPath $Salida -Value $t -Encoding UTF8
}

function Out-Ok( [string]$t ) { Out-Linea ( 'OK       ' + $t ) 'Green' }

function Out-Revisar( [string]$t ) {
    $script:Revisar++
    Out-Linea ( 'REVISAR  ' + $t ) 'Red'
}

function Get-Sha( [string]$ruta ) {
    if ( -not ( Test-Path -LiteralPath $ruta ) ) { return $null }
    # Un archivo que otro proceso tiene abierto sin dejar leer: no es ningún hash conocido (el estado sale MEZCLADO).
    try { return ( Get-FileHash -LiteralPath $ruta -Algorithm SHA256 -ErrorAction Stop ).Hash }
    catch { return 'NO-SE-PUEDE-LEER' }
}

function Get-HashCorto( [string]$h ) {
    if ( -not $h ) { return '(no existe)' }
    if ( $h.Length -lt 12 ) { return $h }
    return $h.Substring( 0, 12 )
}

function Stop-Script( [string]$t ) {
    Out-Revisar $t
    Out-Linea ''
    Out-Linea ( 'SE DETUVO. Nada más se cambió después de este punto. Resultado: ' + $Salida ) 'Red'
    exit 1
}

# Hashes del kit según su manifiesto (y que los archivos del kit coincidan).
function Get-HashesKit {
    $manifiesto = Join-Path $Kit 'MANIFIESTO_SHA256.csv'
    if ( -not ( Test-Path -LiteralPath $manifiesto ) ) { Stop-Script "No está $manifiesto (¿-Kit apunta a la carpeta del kit?)" }

    $filas = @( Import-Csv -LiteralPath $manifiesto -Encoding UTF8 )
    $kitHash = @{}
    foreach ( $f in $filas ) { $kitHash[$f.Ruta] = $f.SHA256.ToUpperInvariant() }

    $bien = $true
    foreach ( $a in $Archivos ) {
        if ( -not $kitHash.ContainsKey( $a ) ) { Out-Revisar "El manifiesto no trae $a"; $bien = $false; continue }
        $real = Get-Sha ( Join-Path ( Join-Path $Kit 'RockWeb' ) $a )
        if ( $real -ne $kitHash[$a] ) { Out-Revisar ( "Kit: $a no coincide con el manifiesto ({0})" -f ( Get-HashCorto $real ) ); $bien = $false }
    }

    if ( $filas.Count -ne $Archivos.Count ) { Out-Revisar ( 'El manifiesto trae {0} archivos; se esperaban {1}' -f $filas.Count, $Archivos.Count ); $bien = $false }
    if ( -not $bien ) { Stop-Script 'El kit no está completo o cambió desde que se armó.' }

    Out-Ok ( 'Kit íntegro: {0} archivos = manifiesto' -f $Archivos.Count )
    return $kitHash
}

# ANTES (prod = P7), APLICADO (prod = kit) o MEZCLADO.
function Get-EstadoProd( $kitHash ) {
    $antes = 0; $aplicado = 0
    foreach ( $a in $Archivos ) {
        $h = Get-Sha ( Join-Path $RockWeb $a )
        if ( $h -eq $AntesP7[$a] ) { $antes++; Out-Linea ( '         prod {0} = P7 (antes)  {1}' -f $a, ( Get-HashCorto $h ) ) }
        elseif ( $h -eq $kitHash[$a] ) { $aplicado++; Out-Linea ( '         prod {0} = kit nuevo   {1}' -f $a, ( Get-HashCorto $h ) ) }
        else { Out-Linea ( '         prod {0} = OTRO        {1}' -f $a, ( Get-HashCorto $h ) ) 'Yellow' }
    }
    if ( $antes -eq $Archivos.Count ) { return 'ANTES' }
    if ( $aplicado -eq $Archivos.Count ) { return 'APLICADO' }
    return 'MEZCLADO'
}

function Test-SinCambio {
    $bien = $true
    foreach ( $a in $SinCambioP7.Keys ) {
        $h = Get-Sha ( Join-Path $RockWeb $a )
        if ( $h -eq $SinCambioP7[$a] ) { Out-Ok ( "$a = P7 (no se toca)" ) }
        else { Out-Revisar ( "$a no es el del P7 ({0}): el kit se probó con el del P7 (trampa 8)" -f ( Get-HashCorto $h ) ); $bien = $false }
    }
    return $bien
}

# Espera a que el login responda 200 y devuelve el SHA256 del bundle que entrega el sitio.
function Wait-Sitio( [string]$hashEsperadoBundle ) {
    if ( $SinSitio ) { Out-Linea '         (sin pedir nada al sitio: -SinSitio)'; return $true }

    $t0 = Get-Date
    $ok = $false
    Out-Linea ( "         esperando el sitio ($BaseUrl/page/3), hasta {0} s (la primera carga tarda 1-3 min)..." -f $EsperaSeg )
    while ( -not $ok -and ( ( Get-Date ) - $t0 ).TotalSeconds -lt $EsperaSeg ) {
        try {
            $r = Invoke-WebRequest -Uri "$BaseUrl/page/3" -UseBasicParsing -TimeoutSec 120
            if ( $r.StatusCode -eq 200 ) { $ok = $true }
        } catch {
            Start-Sleep -Seconds 10
        }
    }
    $seg = [int]( ( Get-Date ) - $t0 ).TotalSeconds
    if ( -not $ok ) { Out-Revisar "El sitio no respondió 200 en $seg s"; return $false }
    Out-Ok "El sitio responde (login 200) en $seg s"

    try {
        $wc = New-Object System.Net.WebClient
        $bytes = $wc.DownloadData( $BaseUrl + $RutaBundleWeb + '?nocache=' + ( Get-Date -Format 'HHmmss' ) )
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $h = ( [BitConverter]::ToString( $sha.ComputeHash( $bytes ) ) ).Replace( '-', '' )
        if ( $h -eq $hashEsperadoBundle ) { Out-Ok ( 'El sitio entrega el bundle esperado ({0}, {1} B)' -f ( Get-HashCorto $h ), $bytes.Length ) }
        else { Out-Revisar ( 'El sitio entrega otro bundle ({0}); se esperaba {1}' -f ( Get-HashCorto $h ), ( Get-HashCorto $hashEsperadoBundle ) ); return $false }
    } catch {
        Out-Revisar ( 'No se pudo pedir el bundle: ' + $_.Exception.Message )
        return $false
    }
    return $true
}

function Copy-Lista( [string]$origenRaiz, [string]$destinoRaiz, $hashes, [string]$que ) {
    foreach ( $a in $Archivos ) {
        $origen = Join-Path $origenRaiz $a
        $destino = Join-Path $destinoRaiz $a
        $dir = Split-Path -Parent $destino
        if ( -not ( Test-Path -LiteralPath $dir ) ) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        # Ya igual: no se copia (al restaurar tras una copia fallida, el archivo que no llegó a cambiar).
        if ( ( Get-Sha $destino ) -eq $hashes[$a] ) { Out-Ok ( "$que`: $a ya estaba igual ({0})" -f ( Get-HashCorto $hashes[$a] ) ); continue }
        Copy-Item -LiteralPath $origen -Destination $destino -Force
        $h = Get-Sha $destino
        if ( $h -ne $hashes[$a] ) { throw ( "$que`: $a quedó con {0}, se esperaba {1}" -f ( Get-HashCorto $h ), ( Get-HashCorto $hashes[$a] ) ) }
        Out-Ok ( "$que`: $a ({0})" -f ( Get-HashCorto $h ) )
    }
}

# ---------------------------------------------------------------------------------------------------------------------

Out-Linea ( "Despliegue de las páginas de reserva - modo $Modo - {0}" -f ( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' ) )
Out-Linea "RockWeb: $RockWeb  |  Kit: $Kit  |  Respaldo: $Respaldo"
Out-Linea ''

if ( -not ( Test-Path -LiteralPath ( Join-Path $RockWeb 'web.config' ) ) ) { Stop-Script "$RockWeb no parece el sitio (no tiene web.config)." }
if ( Test-Path -LiteralPath ( Join-Path $RockWeb 'app_offline.htm' ) ) { Out-Revisar 'Hay app_offline.htm en el sitio: el sitio está en mantenimiento. Quitarlo solo si nadie lo puso a propósito.' }

$kitHash = Get-HashesKit
$sinCambio = Test-SinCambio
Out-Linea ''
Out-Linea 'Archivos que cambia este despliegue, en prod:'
$estado = Get-EstadoProd $kitHash
Out-Linea "         Estado de prod: $estado"
Out-Linea ''

switch ( $Modo ) {
    'Revisar' {
        if ( $estado -eq 'MEZCLADO' ) { Out-Revisar 'Prod no está ni como el P7 ni como el kit nuevo: no aplicar; revisar con Claude.' }
        elseif ( $estado -eq 'APLICADO' ) { Out-Ok 'El kit ya está aplicado.' }
        else { Out-Ok 'Prod está como el P7: se puede aplicar.' }

        if ( Test-Path -LiteralPath $Respaldo ) { Out-Linea "         Ya existe $Respaldo (Aplicar lo reutiliza solo si es exactamente el P7)." 'Yellow' }

        $bundle = $AntesP7['Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js']
        if ( $estado -eq 'APLICADO' ) { $bundle = $kitHash['Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js'] }
        Wait-Sitio $bundle | Out-Null
    }

    'Verificar' {
        if ( $estado -ne 'APLICADO' ) { Out-Revisar "Prod no está como el kit nuevo (estado $estado)." }
        else { Out-Ok 'Los 4 archivos de prod son los del kit nuevo.' }
        Wait-Sitio $kitHash['Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js'] | Out-Null
    }

    'Aplicar' {
        if ( $estado -eq 'APLICADO' ) {
            Out-Ok 'El kit ya estaba aplicado: no se copia nada.'
            Wait-Sitio $kitHash['Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js'] | Out-Null
            break
        }
        if ( $estado -ne 'ANTES' ) { Stop-Script 'Prod no está como el P7: no se aplica.' }
        if ( -not $sinCambio ) { Stop-Script 'Rock.dll / ViewModels / Rest no son los del P7: no se aplica.' }
        if ( $script:Revisar -gt 0 ) { Stop-Script 'Hay puntos para revisar arriba: no se aplica.' }

        # 1. Respaldo (si ya existe, tiene que ser exactamente el P7; nunca se pisa).
        $respaldoOk = $true
        $respaldoExiste = $false
        foreach ( $a in $Archivos ) { if ( Test-Path -LiteralPath ( Join-Path $Respaldo $a ) ) { $respaldoExiste = $true } }
        if ( $respaldoExiste ) {
            foreach ( $a in $Archivos ) {
                if ( ( Get-Sha ( Join-Path $Respaldo $a ) ) -ne $AntesP7[$a] ) { $respaldoOk = $false }
            }
            if ( -not $respaldoOk ) { Stop-Script "Ya existe un respaldo en $Respaldo que no es el P7: no se pisa. Usar otro -Respaldo." }
            Out-Ok "Respaldo ya existente = P7 (se reutiliza): $Respaldo"
        } else {
            try { Copy-Lista $RockWeb $Respaldo $AntesP7 'Respaldo' }
            catch { Stop-Script ( 'Falló el respaldo (prod no se tocó): ' + $_.Exception.Message ) }
        }

        # 2. Copia del kit. Si algo falla, se restaura el respaldo.
        Out-Linea ''
        Out-Linea ( 'Copiando el kit ({0}). Al copiar el DLL el sitio se reinicia.' -f ( Get-Date -Format 'HH:mm:ss' ) )
        try {
            Copy-Lista ( Join-Path $Kit 'RockWeb' ) $RockWeb $kitHash 'Copiado'
        } catch {
            Out-Revisar ( 'Falló la copia: ' + $_.Exception.Message )
            Out-Linea 'Restaurando el respaldo...' 'Yellow'
            try { Copy-Lista $Respaldo $RockWeb $AntesP7 'Restaurado' }
            catch { Out-Revisar ( 'También falló la restauración: ' + $_.Exception.Message + ' -> correr -Modo Reversa o copiar a mano desde ' + $Respaldo ) }
            Stop-Script 'Despliegue no aplicado.'
        }
        Out-Linea ( 'Copia terminada a las {0}.' -f ( Get-Date -Format 'HH:mm:ss' ) )

        # 3. El sitio vuelve y entrega el bundle nuevo.
        Wait-Sitio $kitHash['Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js'] | Out-Null
    }

    'Reversa' {
        foreach ( $a in $Archivos ) {
            $h = Get-Sha ( Join-Path $Respaldo $a )
            if ( $h -ne $AntesP7[$a] ) { Stop-Script ( "El respaldo de $a no es el P7 ({0}): no se restaura." -f ( Get-HashCorto $h ) ) }
        }
        Out-Ok "Respaldo íntegro (P7): $Respaldo"
        if ( $estado -eq 'ANTES' ) {
            Out-Ok 'Prod ya está como el P7: no se copia nada.'
        } else {
            Out-Linea ( 'Restaurando ({0}). Al copiar el DLL el sitio se reinicia.' -f ( Get-Date -Format 'HH:mm:ss' ) )
            try { Copy-Lista $Respaldo $RockWeb $AntesP7 'Restaurado' }
            catch { Stop-Script ( 'Falló la restauración: ' + $_.Exception.Message ) }
        }
        Wait-Sitio $AntesP7['Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js'] | Out-Null
        Out-Linea ''
        Out-Linea 'Después de la reversa: la 860 y la página de especiales vuelven a mostrar todo (el DLL viejo no conoce el' 'Yellow'
        Out-Linea 'ajuste «Qué servicios muestra»). Ocultar la página de especiales o quitar su entrada de la app.' 'Yellow'
    }
}

Out-Linea ''
if ( $script:Revisar -gt 0 ) {
    Out-Linea ( "TERMINÓ CON {0} PUNTO(S) PARA REVISAR. Resultado: $Salida" -f $script:Revisar ) 'Red'
    exit 1
}
Out-Linea "LISTO, todo OK. Resultado: $Salida" 'Green'
exit 0
