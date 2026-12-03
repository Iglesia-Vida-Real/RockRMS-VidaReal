/*
    19.9.0_revision_prod.sql — ¿cómo se ha portado producción desde la 19.8.1? Línea base ANTES de subir la 19.9.0.

    SOLO LECTURA. Solo SELECT, variables y PRINT, más cuatro SET de sesión: NOCOUNT, CONTEXT_INFO (guarda las fechas
    de los parámetros para los lotes siguientes), nivel de aislamiento READ UNCOMMITTED y DEADLOCK_PRIORITY LOW (para
    no bloquear ni estorbar al sitio). Sin INSERT/UPDATE/DELETE/DDL/EXEC ni tablas temporales: cuando un resultado se
    usa dos veces (listado y veredicto) se guarda como JSON en una variable y se lee con OPENJSON.
    Se puede correr con el sitio arriba; tarda segundos. Por leer sin bloqueos, un conteo puede variar en unas pocas
    filas si alguien está guardando en ese momento: ante una diferencia mínima, volver a correrlo.

    Compara ANTES (de @Desde a @Ventana) contra DESPUÉS (de @Ventana a @Hasta), por día y en totales:
        0. Parámetros, reloj y línea base (MAX(Id) de las tablas que crecen)
        1. Versión de Rock y migraciones (core y PluginMigration por assembly)
        2. ExceptionLog: errores por tipo, NUEVOS desde la ventana, ruido conocido aparte
        3. Jobs: último estado, sin éxito desde la ventana, jobs que dejaron de correr
        4. Check-in (Attendance): por día y por kiosco
        5. Reservas dominicales: reservas y check-ins por día, holds colgados, contadores
        6. Pagos (FinancialTransaction) y órdenes de Eventos (boletería)
        7. Comunicaciones: enviados y fallidos por medio y día
        8. Páginas con errores y páginas más usadas
    Cada bloque termina con un renglón «Resultado» que empieza con OK o con REVISAR, y con su tiempo en ms.
    En los listados, «NOTA», «NUEVO», «SUBE», «BAJO» y «CONOCIDO» son informativos; REVISAR es lo que pide mirar.
    (Invoke-SqlDesdeWeb.ps1 pinta de amarillo y cuenta los renglones con REVISAR: por eso los PRINT no usan esa palabra.)

    Datos personales: no muestra nombres de personas, correos, teléfonos, tarjetas ni URLs. Solo conteos, montos
    sumados, Ids técnicos (página, sitio, kiosco, job, cupo, excepción), nombres de configuración (job, kiosco,
    pasarela, página) y fechas. Los textos de error (ExceptionLog.Description, mensajes de jobs y de envíos) salen
    cortados a 70 caracteres, con los dígitos cambiados por # y cortados antes de cualquier «@». Aun así, la salida
    se queda fuera del repo (es público) y se lee antes de compartirla.

    Uso (servidor web de prod; la salida queda en el Escritorio):
        powershell -NoProfile -ExecutionPolicy Bypass -File .\Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_revision_prod.sql
    En local:
        sqlcmd -S . -d Rock19Test -E -I -f 65001 -W -s "|" -i 19.9.0_revision_prod.sql
    Correr el archivo COMPLETO: los parámetros se definen en el primer lote y los demás los leen de la sesión.
    Cada bloque es un lote (GO): si uno falla, los demás siguen.

    Después de subir la 19.9.0: volver a correrlo con @Ventana = inicio de esa ventana y @Desde = '2026-11-27 23:38:00'
    (fin de la ventana de la 19.8.1) para comparar 19.8.1 contra 19.9.0. El bloque 1 ya acepta los dos estados.

    Relojes: las fechas de Rock son hora de Guatemala. «Ahora» se toma de lo último que escribió Rock (no de GETDATE())
    por si el servidor SQL está en otra zona horaria. Las tablas de reservas dominicales las escriben procedimientos
    con GETDATE(): si el bloque 0 avisa que los relojes difieren, las horas del bloque 5 están corridas esa diferencia.

    Requiere SQL Server 2017 o más nuevo y nivel de compatibilidad 130+ (OPENJSON, TRANSLATE, STRING_AGG); prod: 2022 / 160.
*/
SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;   -- lee sin tomar ni esperar bloqueos (vale para toda la sesión)
SET DEADLOCK_PRIORITY LOW;
SET CONTEXT_INFO 0x;

-- ============================== PARÁMETROS ==============================
DECLARE @Ventana datetime = CONVERT( datetime, '2026-11-27 21:52:00', 120 );  -- inicio de la ventana del upgrade a 19.8.1
DECLARE @Desde   datetime = CONVERT( datetime, '2026-11-13 00:00:00', 120 );  -- inicio del periodo «antes» (2 semanas)
DECLARE @Hasta   datetime = NULL;                                             -- fin del periodo «después»; NULL = ahora
-- ========================================================================

DECLARE @t0 datetime2(7) = SYSDATETIME();
DECLARE @AhoraSql datetime = GETDATE();
-- «Ahora» según Rock: lo más reciente que escribió el sitio (log de errores, jobs, interacciones, asistencia).
DECLARE @AhoraRock datetime = ( SELECT MAX( v.f )
                                FROM ( VALUES ( ( SELECT MAX( CreatedDateTime ) FROM dbo.ExceptionLog ) ),
                                              ( ( SELECT MAX( LastRunDateTime ) FROM dbo.ServiceJob WHERE LastRunDateTime IS NOT NULL ) ),
                                              ( ( SELECT MAX( CreatedDateTime ) FROM dbo.Interaction WHERE CreatedDateTime IS NOT NULL ) ),
                                              ( ( SELECT TOP (1) CreatedDateTime FROM dbo.Attendance ORDER BY Id DESC ) ) ) v( f )
                                WHERE v.f IS NOT NULL AND v.f < DATEADD( day, 1, @AhoraSql ) );
SET @AhoraRock = ISNULL( @AhoraRock, @AhoraSql );
DECLARE @HastaEf datetime = ISNULL( @Hasta, DATEADD( minute, 1, @AhoraRock ) );

PRINT N'== 0. Parámetros, reloj y línea base (BD ' + DB_NAME() + N')';
IF @Desde >= @Ventana OR @Ventana >= @HastaEf
BEGIN
    SELECT N'0. Parámetros' AS Bloque,
           N'REVISAR: se necesita @Desde < @Ventana < @Hasta. Lo último que escribió Rock es de ' + CONVERT( varchar(16), @AhoraRock, 120 )
           + N'. No se corre ningún bloque.' AS Resultado,
           CONVERT( varchar(16), @Desde, 120 ) AS Desde, CONVERT( varchar(16), @Ventana, 120 ) AS Ventana, CONVERT( varchar(16), @HastaEf, 120 ) AS Hasta;
END
ELSE
BEGIN
    DECLARE @ctx varbinary(128) = CAST( @Desde AS binary(8) ) + CAST( @Ventana AS binary(8) ) + CAST( @HastaEf AS binary(8) )
                                + CAST( @AhoraRock AS binary(8) ) + CAST( @AhoraSql AS binary(8) );
    SET CONTEXT_INFO @ctx;

    SELECT N'0. Parámetros' AS Bloque,
           CASE WHEN ABS( DATEDIFF( minute, @AhoraRock, @AhoraSql ) ) > 90
                THEN N'OK, con NOTA: el reloj de SQL y lo último que escribió Rock difieren ' + CAST( DATEDIFF( minute, @AhoraRock, @AhoraSql ) AS nvarchar(12) )
                     + N' min (otra zona horaria, o Rock lleva ese tiempo sin escribir nada: ver el bloque 3)'
                ELSE N'OK' END AS Resultado,
           CONVERT( varchar(16), @Desde, 120 ) AS Desde, CONVERT( varchar(16), @Ventana, 120 ) AS Ventana, CONVERT( varchar(16), @HastaEf, 120 ) AS Hasta,
           CAST( DATEDIFF( minute, @Desde, @Ventana ) / 1440.0 AS decimal(9,1) ) AS DiasAntes,
           CAST( DATEDIFF( minute, @Ventana, @HastaEf ) / 1440.0 AS decimal(9,1) ) AS DiasDespues,
           CONVERT( varchar(19), @AhoraRock, 120 ) AS AhoraSegunRock, CONVERT( varchar(19), @AhoraSql, 120 ) AS AhoraSegunSQL;

    PRINT N'-- 0b. Línea base: todo lo que aparezca después con Id mayor es posterior a esta corrida';
    DECLARE @MaxOrden int, @MaxReserva int;
    IF OBJECT_ID( N'dbo._com_vidareal_Events_Order', N'U' ) IS NOT NULL SELECT @MaxOrden = MAX( Id ) FROM dbo._com_vidareal_Events_Order;
    IF OBJECT_ID( N'dbo.SundayServiceReservation', N'U' ) IS NOT NULL SELECT @MaxReserva = MAX( Id ) FROM dbo.SundayServiceReservation;
    SELECT ( SELECT MAX( Id ) FROM dbo.ExceptionLog ) AS MaxExc, ( SELECT MAX( Id ) FROM dbo.FinancialTransaction ) AS MaxTx, @MaxOrden AS MaxOrden,
           ( SELECT MAX( Id ) FROM dbo.Attendance ) AS MaxAsistencia, @MaxReserva AS MaxReserva,
           ( SELECT MAX( Id ) FROM dbo.Communication ) AS MaxComunicacion, ( SELECT MAX( Id ) FROM dbo.CommunicationRecipient ) AS MaxDestinatario,
           ( SELECT MAX( Id ) FROM dbo.Interaction ) AS MaxInteraccion, ( SELECT MAX( Id ) FROM dbo.ServiceJob ) AS MaxJob,
           ( SELECT MAX( Id ) FROM dbo.PluginMigration ) AS MaxPluginMigration;
END;
PRINT N'   [bloque 0: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 1. Versión de Rock y migraciones
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
PRINT N'';
PRINT N'== 1. Versión de Rock y migraciones';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;

-- Valores esperados. Core: la 19.9.0 no trae migraciones del core (queda igual que la 19.8.1).
DECLARE @CoreEsperada nvarchar(150) = N'202605122315282_UpdateExistingToCoreAzureBlobStorageProvider', @CoreFilas int = 774;
DECLARE @RockMaxHoy int = 338, @RockFilasHoy int = 296;       -- PluginMigration «Rock» en 19.8.1 (prod hoy)
DECLARE @RockMaxNueva int = 353, @RockFilasNueva int = 307;   -- PluginMigration «Rock» en 19.9.0 (después de subirla)

DECLARE @IdDesde int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Desde ORDER BY CreatedDateTime, Id ), 2147483647 );
DECLARE @Prefijo nvarchar(100) = N'Exception occurred when adding Plugin Entity Configurations from Rock, Version=';

PRINT N'-- 1a. Versión de Rock.dll en cada arranque del sitio desde @Desde (la deja en el log el aviso inofensivo de AIAgentSessionAnchor)';
DECLARE @Arr nvarchar(max);
;WITH A AS (
    SELECT e.Id, e.CreatedDateTime, CAST( LEFT( e.Description, 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 AS d
    FROM dbo.ExceptionLog e
    WHERE e.Id >= @IdDesde AND CAST( LEFT( e.Description, 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 LIKE @Prefijo + N'%'
)
SELECT @Arr = ( SELECT v.VersionRock, COUNT(*) AS Arranques, MIN( a.CreatedDateTime ) AS Primero, MAX( a.CreatedDateTime ) AS Ultimo, MAX( a.Id ) AS UltimoId
                FROM A a
                CROSS APPLY ( SELECT SUBSTRING( a.d, LEN( @Prefijo ) + 1, CHARINDEX( N',', a.d + N',', LEN( @Prefijo ) + 1 ) - LEN( @Prefijo ) - 1 ) AS VersionRock ) v
                GROUP BY v.VersionRock
                FOR JSON PATH )
OPTION ( MAXDOP 2 );
SELECT a.VersionRock, a.Arranques, CONVERT( varchar(16), a.Primero, 120 ) AS Primero, CONVERT( varchar(16), a.Ultimo, 120 ) AS Ultimo
FROM OPENJSON( @Arr ) WITH ( VersionRock nvarchar(40), Arranques int, Primero datetime2(0), Ultimo datetime2(0), UltimoId int ) a
ORDER BY a.Primero;
DECLARE @VersionDll nvarchar(40) = ( SELECT TOP (1) a.VersionRock FROM OPENJSON( @Arr ) WITH ( VersionRock nvarchar(40), UltimoId int ) a ORDER BY a.UltimoId DESC );

PRINT N'-- 1b. Migraciones del core (__MigrationHistory)';
DECLARE @CoreUltima nvarchar(150) = ( SELECT TOP (1) MigrationId FROM dbo.__MigrationHistory ORDER BY MigrationId DESC );
DECLARE @CoreTotal int = ( SELECT COUNT(*) FROM dbo.__MigrationHistory );
SELECT @CoreUltima AS UltimaMigracion, @CoreTotal AS Total, @CoreEsperada AS EsperadaUltima, @CoreFilas AS EsperadoTotal,
       CASE WHEN @CoreUltima = @CoreEsperada AND @CoreTotal = @CoreFilas THEN N'igual' ELSE N'DISTINTO' END AS Comparacion;

PRINT N'-- 1c. PluginMigration por assembly (esperado = prod después de la ventana del 27-nov; «Rock» acepta 19.8.1 o 19.9.0)';
DECLARE @PM nvarchar(max);
;WITH Esperado AS (
    SELECT * FROM ( VALUES
        ( 'apollosproject.ApollosPlugin', 2, 2 ), ( 'com.bemaservices.MailChimp', 4, 4 ),
        ( 'com.bemaservices.WorkflowExtensions', 3, 3 ), ( 'com.blueboxmoon.AcmeCertificate', 6, 6 ),
        ( 'com.blueboxmoon.DataToolkit', 8, 8 ), ( 'com.minecartstudio.MinePass.Client', 3, 3 ),
        ( 'com.vidareal.DupDetect', 5, 5 ), ( 'com.vidareal.Events', 25, 9 ), ( 'com.vidareal.Qr', 7, 7 ),
        ( 'com.vidareal.Translator', 4, 4 ), ( 'com.vidareal.Wallet', 16, 16 ),
        ( 'Rock.Checkr', 11, 11 ), ( 'Rock.StatementGenerator', 3, 3 ),
        ( 'rocks.pillars.ServiceReservation', 6, 6 ), ( 'tech.triumph.MinistryPass.Client', 3, 3 )
    ) v ( Ensamblado, UltimoNumero, Filas )
), M AS (
    SELECT PluginAssemblyName, MAX( MigrationNumber ) AS UltimoNumero, COUNT(*) AS Filas,
           SUM( CASE WHEN CreatedDateTime >= @Ventana THEN 1 ELSE 0 END ) AS AplicadasDesdeLaVentana, MAX( ISNULL( CreatedDateTime, '19000101' ) ) AS Ultima
    FROM dbo.PluginMigration GROUP BY PluginAssemblyName
)
SELECT @PM = ( SELECT ISNULL( e.Ensamblado, m.PluginAssemblyName ) AS Ensamblado, m.UltimoNumero AS Ultimo, m.Filas,
                      CASE WHEN m.PluginAssemblyName = 'Rock' THEN CAST( @RockMaxHoy AS varchar(6) ) + ' o ' + CAST( @RockMaxNueva AS varchar(6) ) ELSE CAST( e.UltimoNumero AS varchar(6) ) END AS EsperadoUltimo,
                      CASE WHEN m.PluginAssemblyName = 'Rock' THEN CAST( @RockFilasHoy AS varchar(6) ) + ' o ' + CAST( @RockFilasNueva AS varchar(6) ) ELSE CAST( e.Filas AS varchar(6) ) END AS EsperadoFilas,
                      m.AplicadasDesdeLaVentana, m.Ultima,
                      CASE WHEN m.PluginAssemblyName = 'Rock' AND m.UltimoNumero = @RockMaxHoy AND m.Filas = @RockFilasHoy THEN N'igual (19.8.1)'
                           WHEN m.PluginAssemblyName = 'Rock' AND m.UltimoNumero = @RockMaxNueva AND m.Filas = @RockFilasNueva THEN N'igual (19.9.0)'
                           WHEN m.PluginAssemblyName = 'Rock' THEN N'DISTINTO: ni 19.8.1 ni 19.9.0'
                           WHEN e.Ensamblado IS NULL THEN N'DISTINTO: plugin que no estaba el 27-nov'
                           WHEN m.PluginAssemblyName IS NULL THEN N'DISTINTO: falta'
                           WHEN e.UltimoNumero = m.UltimoNumero AND e.Filas = m.Filas THEN N'igual'
                           ELSE N'DISTINTO' END AS Comparacion
               FROM Esperado e FULL JOIN M m ON m.PluginAssemblyName = e.Ensamblado
               FOR JSON PATH, INCLUDE_NULL_VALUES );
SELECT p.Ensamblado, p.Ultimo, p.Filas, p.EsperadoUltimo, p.EsperadoFilas, p.AplicadasDesdeLaVentana, CONVERT( varchar(16), p.Ultima, 120 ) AS UltimaAplicada, p.Comparacion
FROM OPENJSON( @PM ) WITH ( Ensamblado nvarchar(100), Ultimo int, Filas int, EsperadoUltimo varchar(20), EsperadoFilas varchar(20),
                            AplicadasDesdeLaVentana int, Ultima datetime2(0), Comparacion nvarchar(60) ) p
ORDER BY p.Ensamblado;

DECLARE @PluginsDistintos int, @RockComparacion nvarchar(60), @RockMax int, @RockFilas int;
SELECT @PluginsDistintos = ISNULL( SUM( CASE WHEN p.Ensamblado <> N'Rock' AND p.Comparacion LIKE N'DISTINTO%' THEN 1 ELSE 0 END ), 0 ),
       @RockComparacion = MAX( CASE WHEN p.Ensamblado = N'Rock' THEN p.Comparacion ELSE N'' END ),
       @RockMax = MAX( CASE WHEN p.Ensamblado = N'Rock' THEN p.Ultimo ELSE 0 END ), @RockFilas = MAX( CASE WHEN p.Ensamblado = N'Rock' THEN p.Filas ELSE 0 END )
FROM OPENJSON( @PM ) WITH ( Ensamblado nvarchar(100), Ultimo int, Filas int, Comparacion nvarchar(60) ) p;
DECLARE @RockEstado nvarchar(10) = CASE @RockComparacion WHEN N'igual (19.8.1)' THEN N'19.8.1' WHEN N'igual (19.9.0)' THEN N'19.9.0' END;

SELECT N'1. Versión y migraciones' AS Bloque,
       CASE WHEN @CoreUltima <> @CoreEsperada OR @CoreTotal <> @CoreFilas THEN N'REVISAR: las migraciones del core no son las esperadas (1b)'
            WHEN @RockEstado IS NULL THEN N'REVISAR: PluginMigration «Rock» (' + CAST( ISNULL( @RockMax, 0 ) AS nvarchar(6) ) + N'/' + CAST( ISNULL( @RockFilas, 0 ) AS nvarchar(6) ) + N') no corresponde a 19.8.1 ni a 19.9.0 (1c)'
            WHEN @PluginsDistintos > 0 THEN N'REVISAR: ' + CAST( @PluginsDistintos AS nvarchar(6) ) + N' plugin(s) con migraciones distintas de las del 27-nov (1c)'
            WHEN @VersionDll IS NOT NULL AND @VersionDll NOT LIKE @RockEstado + N'%' THEN N'REVISAR: el último arranque fue con Rock.dll ' + @VersionDll + N' pero las migraciones son de ' + @RockEstado
            ELSE N'OK: base en ' + @RockEstado + N'; core y plugins como se esperaba' END AS Resultado,
       ISNULL( @VersionDll, N'(sin arranques en el log)' ) AS RockDllUltimoArranque, @RockEstado AS MigracionesRock, @CoreTotal AS MigracionesCore;
PRINT N'   [bloque 1: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 2. ExceptionLog
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
PRINT N'';
PRINT N'== 2. ExceptionLog: errores antes y después de la ventana';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;

-- Ruido conocido (CLAUDE.md trampa 2; CHECKLIST § «Resultado de la ventana»). Se evalúa en orden sobre los primeros
-- 200 caracteres de Description, distinguiendo mayúsculas. Único lugar donde se define.
DECLARE @Ruido nvarchar(max) = N'[
    {"o":1,"nombre":"TestCybersource (no compila)","patron":"%TestCybersource.ascx%"},
    {"o":2,"nombre":".ascx que no existe","patron":"%.ascx%does not exist%"},
    {"o":3,"nombre":".ascx que no existe","patron":"%.ascx%no existe%"},
    {"o":4,"nombre":"AIAgentSessionAnchor","patron":"%AIAgentSessionAnchor%"},
    {"o":5,"nombre":"AIAgentSessionAnchor","patron":"Exception occurred when adding Plugin Entity Configurations from Rock,%"},
    {"o":6,"nombre":"OIDC https","patron":"OpenID Connect Server could not start%"},
    {"o":7,"nombre":"SendGrid webhook sin llave","patron":"The SendGrid HTTP transport has no Event Webhook Verification Key%"}
]';

-- El rango se toma por Id (clave del índice agrupado): una pasada por la parte reciente de la tabla, sin lookups.
DECLARE @Nunca datetime = CONVERT( datetime, '9999-12-31 00:00:00', 120 );
DECLARE @MinLog datetime = ( SELECT MIN( CreatedDateTime ) FROM dbo.ExceptionLog );
DECLARE @IdDesde int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Desde ORDER BY CreatedDateTime, Id ), 2147483647 );
DECLARE @IdHasta int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Hasta ORDER BY CreatedDateTime, Id ), 2147483647 );
-- Si la limpieza del log ya borró parte del periodo «antes», los promedios por día usan los días que sí quedan.
DECLARE @DesdeEf datetime = CASE WHEN @MinLog > @Desde THEN @MinLog ELSE @Desde END;
DECLARE @DiasAntes decimal(9,2) = CASE WHEN @DesdeEf < @Ventana THEN NULLIF( DATEDIFF( minute, @DesdeEf, @Ventana ), 0 ) / 1440.0 END,
        @DiasDespues decimal(9,2) = NULLIF( DATEDIFF( minute, @Ventana, @Hasta ), 0 ) / 1440.0;

-- Una pasada: se agrupa por el texto crudo (barato) y solo después se enmascara y se clasifica cada grupo.
-- Firma = tipo + primeros 70 caracteres de Description, sin saltos de línea, sin dígitos y sin correos.
DECLARE @F nvarchar(max);
;WITH G AS (
    SELECT LEFT( ISNULL( e.ExceptionType, N'' ), 60 ) AS Tipo,
           CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 AS d,
           SUM( CASE WHEN e.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes,
           SUM( CASE WHEN e.CreatedDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues,
           MIN( CASE WHEN e.CreatedDateTime >= @Ventana THEN e.CreatedDateTime ELSE @Nunca END ) AS PrimeraDespues,
           MAX( e.CreatedDateTime ) AS Ultima, MAX( e.Id ) AS IdEjemplo, MAX( ISNULL( e.PageId, 0 ) ) AS PaginaEjemplo
    FROM dbo.ExceptionLog e
    WHERE e.Id >= @IdDesde AND e.Id < @IdHasta
    GROUP BY LEFT( ISNULL( e.ExceptionType, N'' ), 60 ), CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2
), F AS (
    SELECT g.Tipo, m.Firma, ru.nombre AS Ruido, SUM( g.Antes ) AS Antes, SUM( g.Despues ) AS Despues,
           MIN( g.PrimeraDespues ) AS PrimeraDespues, MAX( g.Ultima ) AS Ultima, MAX( g.IdEjemplo ) AS IdEjemplo, MAX( g.PaginaEjemplo ) AS PaginaEjemplo
    FROM G g
    CROSS APPLY ( SELECT REPLACE( REPLACE( REPLACE( g.d, NCHAR(13), N' ' ), NCHAR(10), N' ' ), NCHAR(9), N' ' ) AS d0 ) a
    CROSS APPLY ( SELECT CHARINDEX( N'@', a.d0 ) AS p ) b
    CROSS APPLY ( SELECT CASE WHEN b.p > 1 THEN CHARINDEX( N' ', REVERSE( LEFT( a.d0, b.p - 1 ) ) ) ELSE 0 END AS k ) c
    CROSS APPLY ( SELECT TRANSLATE( LEFT( CASE WHEN b.p = 0 THEN a.d0 WHEN c.k = 0 THEN N'[correo]' ELSE LEFT( a.d0, b.p - c.k ) + N'[correo]' END, 70 ),
                                    N'0123456789', N'##########' ) AS Firma ) m
    OUTER APPLY ( SELECT TOP (1) r.nombre FROM OPENJSON( @Ruido ) WITH ( o int, nombre nvarchar(40), patron nvarchar(200) ) r
                  WHERE g.d LIKE r.patron ORDER BY r.o ) ru
    GROUP BY g.Tipo, m.Firma, ru.nombre
)
SELECT @F = ( SELECT f.Tipo, f.Firma, f.Ruido, f.Antes, f.Despues, NULLIF( f.PrimeraDespues, @Nunca ) AS PrimeraDespues, f.Ultima, f.IdEjemplo,
                     NULLIF( f.PaginaEjemplo, 0 ) AS PaginaEjemplo
              FROM F f
              FOR JSON PATH, INCLUDE_NULL_VALUES )
OPTION ( MAXDOP 2 );

PRINT N'-- 2a. Totales por clase (las clases con nombre son el ruido conocido; «resto» es lo que hay que mirar)';
SELECT CASE WHEN GROUPING( f.Ruido ) = 1 THEN N'TOTAL' ELSE ISNULL( f.Ruido, N'resto (no es ruido conocido)' ) END AS Clase,
       COUNT(*) AS Firmas, SUM( f.Antes ) AS Antes, SUM( f.Despues ) AS Despues,
       CAST( SUM( f.Antes ) / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( SUM( f.Despues ) / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues,
       CAST( @DiasAntes AS decimal(9,1) ) AS DiasAntes, CAST( @DiasDespues AS decimal(9,1) ) AS DiasDespues
FROM OPENJSON( @F ) WITH ( Ruido nvarchar(40), Antes int, Despues int ) f
GROUP BY GROUPING SETS ( ( f.Ruido ), () )
ORDER BY GROUPING( f.Ruido ), CASE WHEN f.Ruido IS NULL THEN 0 ELSE 1 END, f.Ruido;

PRINT N'-- 2b. Por día (Arranques = veces que arrancó el sitio, contadas por el aviso de AIAgentSessionAnchor)';
-- Segunda y última pasada de este bloque: el agregado por día se guarda en @D para que la unión con el calendario no lo recalcule.
DECLARE @D nvarchar(max);
;WITH G AS (
    SELECT CAST( e.CreatedDateTime AS date ) AS Dia, CASE WHEN e.CreatedDateTime < @Ventana THEN 0 ELSE 1 END AS Despues,
           CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 AS d,
           COUNT(*) AS n, SUM( CASE WHEN e.ParentId IS NULL THEN 1 ELSE 0 END ) AS Raiz, SUM( CASE WHEN e.PageId IS NULL THEN 0 ELSE 1 END ) AS ConPagina
    FROM dbo.ExceptionLog e
    WHERE e.Id >= @IdDesde AND e.Id < @IdHasta
    GROUP BY CAST( e.CreatedDateTime AS date ), CASE WHEN e.CreatedDateTime < @Ventana THEN 0 ELSE 1 END,
             CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2
), D AS (
    SELECT g.Dia, g.Despues, SUM( g.n ) AS Excepciones, SUM( g.Raiz ) AS Raiz, SUM( g.ConPagina ) AS ConPagina,
           SUM( CASE WHEN ru.nombre IS NULL THEN 0 ELSE g.n END ) AS RuidoConocido, SUM( CASE WHEN ru.nombre IS NULL THEN g.n ELSE 0 END ) AS Resto,
           SUM( CASE WHEN ru.nombre IS NULL THEN 1 ELSE 0 END ) AS TextosDistintosResto,
           SUM( CASE WHEN g.d LIKE N'Exception occurred when adding Plugin Entity Configurations from Rock,%' THEN g.n ELSE 0 END ) AS Arranques
    FROM G g
    OUTER APPLY ( SELECT TOP (1) r.nombre FROM OPENJSON( @Ruido ) WITH ( o int, nombre nvarchar(40), patron nvarchar(200) ) r
                  WHERE g.d LIKE r.patron ORDER BY r.o ) ru
    GROUP BY g.Dia, g.Despues
)
SELECT @D = ( SELECT x.Dia, x.Despues, x.Excepciones, x.Raiz, x.ConPagina, x.RuidoConocido, x.Resto, x.TextosDistintosResto, x.Arranques FROM D x FOR JSON PATH )
OPTION ( MAXDOP 2 );
;WITH Cal AS (
    SELECT d.Dia, p.Despues
    FROM ( SELECT TOP ( DATEDIFF( day, @Desde, @Hasta ) + 1 )
                  DATEADD( day, ROW_NUMBER() OVER ( ORDER BY ( SELECT NULL ) ) - 1, CAST( @Desde AS date ) ) AS Dia
           FROM sys.all_columns ) d
    CROSS JOIN ( VALUES ( 0 ), ( 1 ) ) p( Despues )
    WHERE ( p.Despues = 0 AND CAST( d.Dia AS datetime ) < @Ventana )
       OR ( p.Despues = 1 AND DATEADD( day, 1, CAST( d.Dia AS datetime ) ) > @Ventana AND CAST( d.Dia AS datetime ) < @Hasta )
)
SELECT CONVERT( char(10), c.Dia, 23 ) AS Dia, SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', c.Dia ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       CASE c.Despues WHEN 0 THEN 'antes' ELSE 'despues' END AS Periodo,
       ISNULL( x.Excepciones, 0 ) AS Excepciones, ISNULL( x.Raiz, 0 ) AS Raiz, ISNULL( x.RuidoConocido, 0 ) AS RuidoConocido,
       ISNULL( x.Resto, 0 ) AS Resto, ISNULL( x.TextosDistintosResto, 0 ) AS TextosDistintosResto, ISNULL( x.ConPagina, 0 ) AS ConPagina, ISNULL( x.Arranques, 0 ) AS Arranques
FROM Cal c
LEFT JOIN OPENJSON( @D ) WITH ( Dia date, Despues int, Excepciones int, Raiz int, ConPagina int, RuidoConocido int, Resto int, TextosDistintosResto int, Arranques int ) x
       ON x.Dia = c.Dia AND x.Despues = c.Despues
ORDER BY c.Dia, c.Despues;

PRINT N'-- 2c. Firmas de error: primero las NUEVAS desde la ventana (hasta 40), después las 30 más frecuentes del resto';
PRINT N'--     IdEjemplo = Id en ExceptionLog, para abrirlo en Rock (Admin Tools > System Settings > Exception List)';
;WITH T AS (
    SELECT f.*,
           CASE WHEN f.Antes = 0 AND f.Despues > 0 THEN N'NUEVO'
                WHEN f.Despues = 0 THEN N'ya no aparece'
                WHEN f.Despues >= 10 AND f.Despues / @DiasDespues >= 2.0 * f.Antes / @DiasAntes THEN N'SUBE'
                WHEN f.Despues / @DiasDespues <= 0.5 * f.Antes / @DiasAntes THEN N'baja'
                ELSE N'igual' END AS Tendencia,
           CASE WHEN f.Antes = 0 AND f.Despues > 0 AND f.Ruido IS NULL THEN 1 ELSE 0 END AS EsNuevo
    FROM OPENJSON( @F ) WITH ( Tipo nvarchar(60), Firma nvarchar(80), Ruido nvarchar(40), Antes int, Despues int,
                               PrimeraDespues datetime2(0), Ultima datetime2(0), IdEjemplo int, PaginaEjemplo int ) f
), N AS (
    SELECT t.*, ROW_NUMBER() OVER ( PARTITION BY t.EsNuevo ORDER BY t.Despues DESC, t.Antes DESC, t.Tipo, t.Firma ) AS rn FROM T t
)
SELECT n.Tendencia, n.Antes, n.Despues,
       CAST( n.Antes / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( n.Despues / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues,
       CONVERT( varchar(16), n.PrimeraDespues, 120 ) AS PrimeraDespues, CONVERT( varchar(16), n.Ultima, 120 ) AS Ultima,
       n.IdEjemplo, n.PaginaEjemplo, ISNULL( n.Ruido, N'' ) AS RuidoConocido, n.Tipo, n.Firma
FROM N n
WHERE ( n.EsNuevo = 1 AND n.rn <= 40 ) OR ( n.EsNuevo = 0 AND n.rn <= 30 )
ORDER BY n.EsNuevo DESC, n.Despues DESC, n.Antes DESC, n.Tipo, n.Firma;

DECLARE @Nuevas int, @OcNuevas int, @Suben int, @RestoAntes int, @RestoDespues int;
SELECT @Nuevas = ISNULL( SUM( CASE WHEN f.Ruido IS NULL AND f.Antes = 0 AND f.Despues > 0 THEN 1 ELSE 0 END ), 0 ),
       @OcNuevas = ISNULL( SUM( CASE WHEN f.Ruido IS NULL AND f.Antes = 0 AND f.Despues > 0 THEN f.Despues ELSE 0 END ), 0 ),
       @Suben = ISNULL( SUM( CASE WHEN f.Ruido IS NULL AND f.Antes > 0 AND f.Despues >= 10 AND f.Despues / @DiasDespues >= 2.0 * f.Antes / @DiasAntes THEN 1 ELSE 0 END ), 0 ),
       @RestoAntes = ISNULL( SUM( CASE WHEN f.Ruido IS NULL THEN f.Antes ELSE 0 END ), 0 ),
       @RestoDespues = ISNULL( SUM( CASE WHEN f.Ruido IS NULL THEN f.Despues ELSE 0 END ), 0 )
FROM OPENJSON( @F ) WITH ( Ruido nvarchar(40), Antes int, Despues int ) f;

SELECT N'2. ExceptionLog' AS Bloque,
       CASE WHEN @MinLog > DATEADD( hour, 1, @Desde )
                 THEN N'REVISAR: el log empieza el ' + CONVERT( nvarchar(16), @MinLog, 120 ) + N' (la limpieza ya borró parte del periodo «antes»); '
            ELSE N'' END
       + CASE WHEN @Nuevas > 0 OR @Suben > 0
                   THEN N'REVISAR: ' + CAST( @Nuevas AS nvarchar(8) ) + N' tipo(s) de error NUEVOS desde la ventana (' + CAST( @OcNuevas AS nvarchar(10) )
                        + N' veces) y ' + CAST( @Suben AS nvarchar(8) ) + N' que SUBEN al doble o más; ver 2c'
              WHEN @MinLog > DATEADD( hour, 1, @Desde ) THEN N'sin errores nuevos en lo que queda del log'
              ELSE N'OK: sin errores nuevos fuera del ruido conocido y ninguno sube al doble' END AS Resultado,
       @RestoAntes AS RestoAntes, @RestoDespues AS RestoDespues,
       CAST( @RestoAntes / @DiasAntes AS decimal(12,1) ) AS RestoPorDiaAntes, CAST( @RestoDespues / @DiasDespues AS decimal(12,1) ) AS RestoPorDiaDespues;
PRINT N'   [bloque 2: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 3. Jobs
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
PRINT N'';
PRINT N'== 3. Jobs (ServiceJob): último estado, sin éxito desde la ventana, jobs que dejaron de correr';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;
DECLARE @Nunca datetime = CONVERT( datetime, '1900-01-01 00:00:00', 120 );

PRINT N'-- 3a. Jobs por estado';
SELECT CASE WHEN j.IsActive = 1 THEN 'activo' ELSE 'inactivo' END AS Activo, ISNULL( j.LastStatus, N'(nunca ha corrido)' ) AS UltimoEstado, COUNT(*) AS Jobs,
       SUM( CASE WHEN j.LastRunDateTime >= @Ventana THEN 1 ELSE 0 END ) AS CorrieronDesdeLaVentana,
       CONVERT( varchar(16), NULLIF( MAX( ISNULL( j.LastRunDateTime, @Nunca ) ), @Nunca ), 120 ) AS UltimaCorrida
FROM dbo.ServiceJob j
GROUP BY j.IsActive, j.LastStatus
ORDER BY j.IsActive DESC, COUNT(*) DESC;

-- Diagnóstico de cada job ACTIVO. Del cron (seg min hora díaMes mes díaSemana) sale cada cuántas horas debería correr (MaxHoras).
DECLARE @J nvarchar(max);
;WITH C AS (
    SELECT j.Id, j.Name, j.Class, j.CronExpression, j.CreatedDateTime, j.LastRunDateTime, j.LastSuccessfulRunDateTime, j.LastStatus, j.LastStatusMessage,
           JSON_VALUE( f.a, '$[2]' ) AS Hora, JSON_VALUE( f.a, '$[3]' ) AS DiaMes, JSON_VALUE( f.a, '$[4]' ) AS Mes, JSON_VALUE( f.a, '$[5]' ) AS DiaSem
    FROM dbo.ServiceJob j
    CROSS APPLY ( SELECT N'["' + REPLACE( STRING_ESCAPE( LTRIM( RTRIM( REPLACE( REPLACE( ISNULL( j.CronExpression, N'' ), N'  ', N' ' ), N'  ', N' ' ) ) ), 'json' ), N' ', N'","' ) + N'"]' AS a ) f
    WHERE j.IsActive = 1
), K AS (
    SELECT c.*,
           CASE WHEN c.DiaMes IN ( N'*', N'?', N'1/1' ) AND c.Mes IN ( N'*', N'1/1' )
                     AND ( c.DiaSem IN ( N'*', N'?', N'1-7', N'MON-SUN', N'SUN-SAT' ) OR c.DiaSem LIKE N'SUN,MON,TUE,WED,THU,FRI,SAT%' )
                     THEN CASE WHEN c.Hora = N'*' THEN 3 ELSE 26 END                                                              -- diario o más seguido
                WHEN c.DiaMes IN ( N'*', N'?' ) AND c.Mes IN ( N'*', N'1/1' ) AND c.DiaSem IN ( N'MON-FRI', N'2-6' ) THEN 74      -- de lunes a viernes
                WHEN c.DiaMes IN ( N'*', N'?' ) AND c.Mes IN ( N'*', N'1/1' ) AND ( c.DiaSem LIKE N'[A-Z][A-Z][A-Z]' OR c.DiaSem LIKE N'[1-7]' ) THEN 170   -- semanal
                ELSE NULL END AS MaxHoras                                                                                         -- mensual u otro: no se juzga
    FROM C c
), X AS (
    SELECT k.*,
           CASE WHEN k.LastStatus = N'Running' AND k.LastRunDateTime < DATEADD( hour, -6, @Ahora ) THEN N'REVISAR: quedó en «Running» hace más de 6 h'
                WHEN k.LastRunDateTime IS NULL THEN N'NOTA: activo y nunca ha corrido'
                WHEN k.MaxHoras IS NOT NULL AND k.LastRunDateTime < DATEADD( hour, -k.MaxHoras, @Ahora ) AND k.LastRunDateTime < @Ventana
                     THEN N'REVISAR: dejó de correr (no corre desde antes de la ventana)'
                WHEN k.MaxHoras IS NOT NULL AND k.LastRunDateTime < DATEADD( hour, -k.MaxHoras, @Ahora ) THEN N'REVISAR: atrasado (corrió después de la ventana, pero ya debió volver a correr)'
                WHEN k.MaxHoras IS NULL AND k.LastRunDateTime < @Ventana THEN N'NOTA: no ha corrido desde la ventana (horario mensual u otro: ver el cron)'
                WHEN ISNULL( k.LastStatus, N'' ) = N'Success' THEN NULL
                WHEN k.LastSuccessfulRunDateTime >= @Ventana THEN N'NOTA: el último intento falló, pero tuvo éxito después de la ventana'
                WHEN k.LastSuccessfulRunDateTime IS NULL AND ISNULL( k.CreatedDateTime, @Desde ) < @Ventana THEN N'CONOCIDO: nunca ha tenido éxito (ya fallaba antes de la ventana)'
                WHEN k.MaxHoras IS NOT NULL AND k.LastSuccessfulRunDateTime < DATEADD( hour, -2 * k.MaxHoras, @Ventana ) THEN N'CONOCIDO: ya fallaba antes de la ventana'
                ELSE N'REVISAR: sin éxito desde la ventana' END AS Diagnostico
    FROM K k
)
SELECT @J = ( SELECT x.Id, LEFT( x.Name, 45 ) AS Job, RIGHT( x.Class, CHARINDEX( N'.', REVERSE( x.Class ) + N'.' ) - 1 ) AS Clase, x.CronExpression AS Cron, x.MaxHoras,
                     x.LastRunDateTime AS UltimaCorrida, x.LastSuccessfulRunDateTime AS UltimoExito, DATEDIFF( hour, x.LastRunDateTime, @Ahora ) AS HorasSinCorrer,
                     x.LastStatus AS Estado, x.Diagnostico, m.Mensaje
              FROM X x
              CROSS APPLY ( SELECT REPLACE( REPLACE( REPLACE( CAST( LEFT( ISNULL( x.LastStatusMessage, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2, NCHAR(13), N' ' ), NCHAR(10), N' ' ), NCHAR(9), N' ' ) AS d0 ) a
              CROSS APPLY ( SELECT CHARINDEX( N'@', a.d0 ) AS p ) b
              CROSS APPLY ( SELECT CASE WHEN b.p > 1 THEN CHARINDEX( N' ', REVERSE( LEFT( a.d0, b.p - 1 ) ) ) ELSE 0 END AS k ) c
              CROSS APPLY ( SELECT TRANSLATE( LEFT( CASE WHEN b.p = 0 THEN a.d0 WHEN c.k = 0 THEN N'[correo]' ELSE LEFT( a.d0, b.p - c.k ) + N'[correo]' END, 70 ),
                                              N'0123456789', N'##########' ) AS Mensaje ) m
              WHERE x.Diagnostico IS NOT NULL
              FOR JSON PATH, INCLUDE_NULL_VALUES );

PRINT N'-- 3b. Jobs ACTIVOS que piden atención (ahora según Rock: ' + CONVERT( nvarchar(16), @Ahora, 120 ) + N'). MaxHoras = cada cuánto debería correr según su cron';
SELECT x.Id, x.Job, x.Clase, x.Cron, x.MaxHoras, CONVERT( varchar(16), x.UltimaCorrida, 120 ) AS UltimaCorrida, CONVERT( varchar(16), x.UltimoExito, 120 ) AS UltimoExito,
       x.HorasSinCorrer, x.Estado, x.Diagnostico, x.Mensaje
FROM OPENJSON( @J ) WITH ( Id int, Job nvarchar(45), Clase nvarchar(100), Cron nvarchar(120), MaxHoras int, UltimaCorrida datetime2(0), UltimoExito datetime2(0),
                           HorasSinCorrer int, Estado nvarchar(50), Diagnostico nvarchar(120), Mensaje nvarchar(80) ) x
ORDER BY CASE WHEN x.Diagnostico LIKE N'REVISAR%' THEN 0 WHEN x.Diagnostico LIKE N'NOTA%' THEN 1 ELSE 2 END, x.Id;

PRINT N'-- 3c. Historial (ServiceJobHistory) de los jobs con algún fallo desde @Desde. Ojo: el historial guarda pocas corridas por job';
PRINT N'--     (HistoryCount); de los jobs de cada minuto solo quedan horas, así que «antes» puede salir vacío';
SELECT TOP (40) h.ServiceJobId AS Id, LEFT( j.Name, 45 ) AS Job,
       SUM( CASE WHEN h.StartDateTime < @Ventana THEN 1 ELSE 0 END ) AS CorridasAntes,
       SUM( CASE WHEN h.StartDateTime < @Ventana AND ISNULL( h.Status, N'' ) <> N'Success' THEN 1 ELSE 0 END ) AS FallosAntes,
       SUM( CASE WHEN h.StartDateTime >= @Ventana THEN 1 ELSE 0 END ) AS CorridasDespues,
       SUM( CASE WHEN h.StartDateTime >= @Ventana AND ISNULL( h.Status, N'' ) <> N'Success' THEN 1 ELSE 0 END ) AS FallosDespues,
       SUM( CASE WHEN h.StartDateTime >= @Ventana AND h.Status = N'Exception' THEN 1 ELSE 0 END ) AS ExcepcionDespues,
       SUM( CASE WHEN h.StartDateTime >= @Ventana AND h.Status = N'Warning' THEN 1 ELSE 0 END ) AS AvisoDespues,
       CONVERT( varchar(16), MIN( h.StartDateTime ), 120 ) AS HistorialDesde,
       CONVERT( varchar(16), NULLIF( MAX( CASE WHEN ISNULL( h.Status, N'' ) <> N'Success' THEN h.StartDateTime ELSE @Nunca END ), @Nunca ), 120 ) AS UltimoFallo
FROM dbo.ServiceJobHistory h
LEFT JOIN dbo.ServiceJob j ON j.Id = h.ServiceJobId
WHERE h.StartDateTime >= @Desde AND h.StartDateTime < @Hasta
GROUP BY h.ServiceJobId, LEFT( j.Name, 45 )
HAVING SUM( CASE WHEN ISNULL( h.Status, N'' ) <> N'Success' THEN 1 ELSE 0 END ) > 0
ORDER BY 6 DESC, 4 DESC, h.ServiceJobId;

PRINT N'-- 3d. Jobs creados desde @Desde (los de actualización de la 19 se borran solos al terminar; si siguen aquí, no han terminado)';
SELECT j.Id, LEFT( j.Name, 55 ) AS Job, RIGHT( j.Class, CHARINDEX( N'.', REVERSE( j.Class ) + N'.' ) - 1 ) AS Clase, j.IsActive AS Activo, j.CronExpression AS Cron,
       CONVERT( varchar(16), j.CreatedDateTime, 120 ) AS Creado, CONVERT( varchar(16), j.LastRunDateTime, 120 ) AS UltimaCorrida, j.LastStatus AS Estado
FROM dbo.ServiceJob j
WHERE j.CreatedDateTime >= @Desde
ORDER BY j.Id;

DECLARE @JobsActivos int = ( SELECT COUNT(*) FROM dbo.ServiceJob j WHERE j.IsActive = 1 );
DECLARE @SinExito int, @Parados int, @Atrasados int, @Colgados int, @Conocidos int;
SELECT @Colgados = ISNULL( SUM( CASE WHEN x.Diagnostico LIKE N'REVISAR: qued%' THEN 1 ELSE 0 END ), 0 ),
       @Parados = ISNULL( SUM( CASE WHEN x.Diagnostico LIKE N'REVISAR: dej%' THEN 1 ELSE 0 END ), 0 ),
       @Atrasados = ISNULL( SUM( CASE WHEN x.Diagnostico LIKE N'REVISAR: atrasado%' THEN 1 ELSE 0 END ), 0 ),
       @SinExito = ISNULL( SUM( CASE WHEN x.Diagnostico LIKE N'REVISAR: sin %' THEN 1 ELSE 0 END ), 0 ),
       @Conocidos = ISNULL( SUM( CASE WHEN x.Diagnostico LIKE N'CONOCIDO%' THEN 1 ELSE 0 END ), 0 )
FROM OPENJSON( @J ) WITH ( Diagnostico nvarchar(120) ) x;

SELECT N'3. Jobs' AS Bloque,
       CASE WHEN @JobsActivos = 0 THEN N'REVISAR: no hay ningún job activo (normal solo en una BD de desarrollo aislada)'
            WHEN @Colgados + @Parados + @Atrasados + @SinExito > 0
                 THEN N'REVISAR: ' + CAST( @Parados AS nvarchar(6) ) + N' dejaron de correr, ' + CAST( @Atrasados AS nvarchar(6) ) + N' atrasados, '
                      + CAST( @SinExito AS nvarchar(6) ) + N' sin éxito desde la ventana, ' + CAST( @Colgados AS nvarchar(6) ) + N' colgados en Running; ver 3b'
            ELSE N'OK: los ' + CAST( @JobsActivos AS nvarchar(6) ) + N' jobs activos corren a tiempo; ' + CAST( @Conocidos AS nvarchar(6) ) + N' ya fallaban antes de la ventana' END AS Resultado,
       @JobsActivos AS JobsActivos, @Conocidos AS FallabanDesdeAntes;
PRINT N'   [bloque 3: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 4. Check-in (Attendance)
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
DECLARE @DiasAntes decimal(9,2) = NULLIF( DATEDIFF( minute, @Desde, @Ventana ), 0 ) / 1440.0, @DiasDespues decimal(9,2) = NULLIF( DATEDIFF( minute, @Ventana, @Hasta ), 0 ) / 1440.0;
PRINT N'';
PRINT N'== 4. Check-in (Attendance con DidAttend = 1): solo conteos';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;

PRINT N'-- 4a. Totales por periodo';
SELECT CASE WHEN a.StartDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo,
       CAST( CASE WHEN MIN( a.StartDateTime ) < @Ventana THEN @DiasAntes ELSE @DiasDespues END AS decimal(9,1) ) AS Dias,
       COUNT(*) AS Asistencias,
       CAST( COUNT(*) / CASE WHEN MIN( a.StartDateTime ) < @Ventana THEN @DiasAntes ELSE @DiasDespues END AS decimal(12,1) ) AS PorDia,
       SUM( CASE WHEN a.DeviceId IS NULL THEN 0 ELSE 1 END ) AS ConKiosco, SUM( CASE WHEN a.DeviceId IS NULL THEN 1 ELSE 0 END ) AS SinKiosco,
       COUNT( DISTINCT ISNULL( a.DeviceId, 0 ) ) - MAX( CASE WHEN a.DeviceId IS NULL THEN 1 ELSE 0 END ) AS Kioscos,
       COUNT( DISTINCT CAST( a.StartDateTime AS date ) ) AS DiasConCheckIn,
       CONVERT( varchar(16), MAX( a.StartDateTime ), 120 ) AS UltimoCheckIn
FROM dbo.Attendance a
WHERE a.StartDateTime >= @Desde AND a.StartDateTime < @Hasta AND a.DidAttend = 1
GROUP BY CASE WHEN a.StartDateTime < @Ventana THEN 'antes' ELSE 'despues' END
ORDER BY 1;

-- Por día, con el promedio del mismo día de la semana antes de la ventana (los días sin check-in cuentan como 0).
DECLARE @L nvarchar(max);
;WITH Cal AS (
    SELECT d.Dia, p.Despues
    FROM ( SELECT TOP ( DATEDIFF( day, @Desde, @Hasta ) + 1 )
                  DATEADD( day, ROW_NUMBER() OVER ( ORDER BY ( SELECT NULL ) ) - 1, CAST( @Desde AS date ) ) AS Dia
           FROM sys.all_columns ) d
    CROSS JOIN ( VALUES ( 0 ), ( 1 ) ) p( Despues )
    WHERE ( p.Despues = 0 AND CAST( d.Dia AS datetime ) < @Ventana )
       OR ( p.Despues = 1 AND DATEADD( day, 1, CAST( d.Dia AS datetime ) ) > @Ventana AND CAST( d.Dia AS datetime ) < @Hasta )
), A AS (
    SELECT CAST( a.StartDateTime AS date ) AS Dia, CASE WHEN a.StartDateTime < @Ventana THEN 0 ELSE 1 END AS Despues,
           COUNT(*) AS n, SUM( CASE WHEN a.DeviceId IS NULL THEN 0 ELSE 1 END ) AS ConKiosco,
           COUNT( DISTINCT ISNULL( a.DeviceId, 0 ) ) - MAX( CASE WHEN a.DeviceId IS NULL THEN 1 ELSE 0 END ) AS Kioscos,
           MIN( a.StartDateTime ) AS Primero, MAX( a.StartDateTime ) AS Ultimo
    FROM dbo.Attendance a
    WHERE a.StartDateTime >= @Desde AND a.StartDateTime < @Hasta AND a.DidAttend = 1
    GROUP BY CAST( a.StartDateTime AS date ), CASE WHEN a.StartDateTime < @Ventana THEN 0 ELSE 1 END
), W AS (
    SELECT DATEDIFF( day, '19000101', c.Dia ) % 7 AS Dow, SUM( ISNULL( a.n, 0 ) ) * 1.0 / COUNT(*) AS Prom
    FROM Cal c LEFT JOIN A a ON a.Dia = c.Dia AND a.Despues = c.Despues
    WHERE c.Despues = 0
    GROUP BY DATEDIFF( day, '19000101', c.Dia ) % 7
)
SELECT @L = ( SELECT c.Dia, c.Despues, ISNULL( a.n, 0 ) AS n, ISNULL( a.ConKiosco, 0 ) AS ConKiosco, ISNULL( a.Kioscos, 0 ) AS Kioscos,
                     CONVERT( char(5), a.Primero, 108 ) AS Primero, CONVERT( char(5), a.Ultimo, 108 ) AS Ultimo, CAST( w.Prom AS decimal(12,1) ) AS Prom,
                     CASE WHEN c.Despues = 0 THEN N''
                          WHEN c.Dia = CAST( @Ventana AS date ) OR c.Dia = CAST( @Hasta AS date ) THEN N'(día parcial)'
                          WHEN w.Prom >= 30 AND ISNULL( a.n, 0 ) < 0.5 * w.Prom THEN N'BAJO'
                          ELSE N'' END AS Nota
              FROM Cal c
              LEFT JOIN A a ON a.Dia = c.Dia AND a.Despues = c.Despues
              LEFT JOIN W w ON w.Dow = DATEDIFF( day, '19000101', c.Dia ) % 7
              FOR JSON PATH, INCLUDE_NULL_VALUES );

PRINT N'-- 4b. Por día. PromAntesMismoDia = promedio de ese día de la semana antes de la ventana. BAJO = menos de la mitad';
PRINT N'--     (solo si el promedio es de 30 o más; no se juzga el día de la ventana ni el día en curso)';
SELECT CONVERT( char(10), l.Dia, 23 ) AS Dia, SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', l.Dia ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       CASE l.Despues WHEN 0 THEN 'antes' ELSE 'despues' END AS Periodo, l.n AS Asistencias, l.ConKiosco, l.n - l.ConKiosco AS SinKiosco, l.Kioscos,
       l.Primero, l.Ultimo, CASE WHEN l.Despues = 1 THEN l.Prom END AS PromAntesMismoDia, l.Nota
FROM OPENJSON( @L ) WITH ( Dia date, Despues int, n int, ConKiosco int, Kioscos int, Primero char(5), Ultimo char(5), Prom decimal(12,1), Nota nvarchar(20) ) l
ORDER BY l.Dia, l.Despues;

PRINT N'-- 4c. Por kiosco (DeviceId; NULL = asistencia sin kiosco)';
DECLARE @Ki nvarchar(max) = (
    SELECT a.DeviceId, LEFT( MAX( ISNULL( d.Name, N'' ) ), 40 ) AS Kiosco,
           SUM( CASE WHEN a.StartDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes, SUM( CASE WHEN a.StartDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues,
           COUNT( DISTINCT CASE WHEN a.StartDateTime < @Ventana THEN CAST( a.StartDateTime AS date ) ELSE '19000101' END )
               - MAX( CASE WHEN a.StartDateTime < @Ventana THEN 0 ELSE 1 END ) AS DiasConCheckInAntes,
           COUNT( DISTINCT CASE WHEN a.StartDateTime >= @Ventana THEN CAST( a.StartDateTime AS date ) ELSE '19000101' END )
               - MAX( CASE WHEN a.StartDateTime >= @Ventana THEN 0 ELSE 1 END ) AS DiasConCheckInDespues,
           MAX( a.StartDateTime ) AS Ultimo
    FROM dbo.Attendance a
    LEFT JOIN dbo.Device d ON d.Id = a.DeviceId
    WHERE a.StartDateTime >= @Desde AND a.StartDateTime < @Hasta AND a.DidAttend = 1
    GROUP BY a.DeviceId
    FOR JSON PATH, INCLUDE_NULL_VALUES );
SELECT k.DeviceId, k.Kiosco, k.Antes, k.Despues,
       CAST( k.Antes / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( k.Despues / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues,
       k.DiasConCheckInAntes, k.DiasConCheckInDespues, CONVERT( varchar(16), k.Ultimo, 120 ) AS UltimoCheckIn,
       CASE WHEN k.DeviceId IS NOT NULL AND k.Antes >= 20 AND k.Despues = 0 THEN N'REVISAR: kiosco sin check-ins desde la ventana' ELSE N'' END AS Nota
FROM OPENJSON( @Ki ) WITH ( DeviceId int, Kiosco nvarchar(40), Antes int, Despues int, DiasConCheckInAntes int, DiasConCheckInDespues int, Ultimo datetime2(0) ) k
ORDER BY k.Despues DESC, k.Antes DESC;

DECLARE @AsAntes int, @AsDespues int, @DiasBajos int, @KioscosMudos int;
SELECT @AsAntes = ISNULL( SUM( CASE WHEN l.Despues = 0 THEN l.n ELSE 0 END ), 0 ), @AsDespues = ISNULL( SUM( CASE WHEN l.Despues = 1 THEN l.n ELSE 0 END ), 0 ),
       @DiasBajos = ISNULL( SUM( CASE WHEN l.Nota = N'BAJO' THEN 1 ELSE 0 END ), 0 )
FROM OPENJSON( @L ) WITH ( Despues int, n int, Nota nvarchar(20) ) l;
SELECT @KioscosMudos = ISNULL( SUM( CASE WHEN k.DeviceId IS NOT NULL AND k.Antes >= 20 AND k.Despues = 0 THEN 1 ELSE 0 END ), 0 )
FROM OPENJSON( @Ki ) WITH ( DeviceId int, Antes int, Despues int ) k;

SELECT N'4. Check-in' AS Bloque,
       CASE WHEN @AsDespues = 0 AND @AsAntes > 0 THEN N'REVISAR: ningún check-in desde la ventana (antes hubo ' + CAST( @AsAntes AS nvarchar(10) ) + N')'
            WHEN @DiasBajos > 0 OR @KioscosMudos > 0
                 THEN N'REVISAR: ' + CAST( @DiasBajos AS nvarchar(6) ) + N' día(s) con menos de la mitad de lo normal (4b) y ' + CAST( @KioscosMudos AS nvarchar(6) )
                      + N' kiosco(s) sin check-ins desde la ventana (4c); comparar con el calendario de actividades'
            ELSE N'OK: check-ins en el rango normal de cada día de la semana y todos los kioscos con actividad' END AS Resultado,
       @AsAntes AS Antes, @AsDespues AS Despues,
       CAST( @AsAntes / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( @AsDespues / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues;
PRINT N'   [bloque 4: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 5. Reservas dominicales (QREVENT)
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
DECLARE @DiasAntes decimal(9,2) = NULLIF( DATEDIFF( minute, @Desde, @Ventana ), 0 ) / 1440.0, @DiasDespues decimal(9,2) = NULLIF( DATEDIFF( minute, @Ventana, @Hasta ), 0 ) / 1440.0;
PRINT N'';
PRINT N'== 5. Reservas dominicales (SundayServiceSlot / Reservation / Hold). Estados: 1 activa, 2 cancelada, 3 con check-in';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;
IF OBJECT_ID( N'dbo.SundayServiceSlot', N'U' ) IS NULL OR OBJECT_ID( N'dbo.SundayServiceReservation', N'U' ) IS NULL OR OBJECT_ID( N'dbo.SundayServiceHold', N'U' ) IS NULL
BEGIN
    SELECT N'5. Reservas dominicales' AS Bloque, N'REVISAR: faltan tablas de QREVENT en esta BD (SundayServiceSlot / Reservation / Hold)' AS Resultado;
    RETURN;
END;

PRINT N'-- 5a. Estado del esquema (para saber qué scripts de QREVENT ya se corrieron) y del job que limpia los holds';
SELECT CASE WHEN COL_LENGTH( 'dbo.SundayServiceSlot', 'CheckInOpensMinutesBefore' ) IS NULL THEN 'no' ELSE 'si' END AS SlotSettings,
       CASE WHEN COL_LENGTH( 'dbo.SundayServiceReservation', 'SpecialDate' ) IS NULL THEN 'no' ELSE 'si' END AS ColSpecialDate,
       CASE WHEN COL_LENGTH( 'dbo.SundayServiceSlot', 'AppVisibleFromDate' ) IS NULL THEN 'no' ELSE 'si' END AS ColAppVisibleFromDate,
       ( SELECT STRING_AGG( CAST( i.name AS nvarchar(max) ), N', ' ) FROM sys.indexes i
         WHERE i.object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) AND i.is_unique = 1 AND i.has_filter = 1 ) AS IndicesUnicosFiltrados;
SELECT p.name AS Procedimiento, CONVERT( varchar(16), p.create_date, 120 ) AS Creado, CONVERT( varchar(16), p.modify_date, 120 ) AS Modificado
FROM sys.procedures p WHERE p.name LIKE N'sp[_]SundayService%' ORDER BY p.name;
SELECT j.Id, LEFT( j.Name, 40 ) AS JobDeHolds, j.IsActive AS Activo, j.CronExpression AS Cron, CONVERT( varchar(16), j.LastRunDateTime, 120 ) AS UltimaCorrida, j.LastStatus AS Estado
FROM dbo.ServiceJob j
WHERE j.Class = N'Rock.Jobs.RunSQL' AND j.Name LIKE N'%Hold%';

PRINT N'-- 5b. Por día: reservas creadas ese día (y personas) y check-ins hechos ese día';
;WITH Cal AS (
    SELECT d.Dia, p.Despues
    FROM ( SELECT TOP ( DATEDIFF( day, @Desde, @Hasta ) + 1 )
                  DATEADD( day, ROW_NUMBER() OVER ( ORDER BY ( SELECT NULL ) ) - 1, CAST( @Desde AS date ) ) AS Dia
           FROM sys.all_columns ) d
    CROSS JOIN ( VALUES ( 0 ), ( 1 ) ) p( Despues )
    WHERE ( p.Despues = 0 AND CAST( d.Dia AS datetime ) < @Ventana )
       OR ( p.Despues = 1 AND DATEADD( day, 1, CAST( d.Dia AS datetime ) ) > @Ventana AND CAST( d.Dia AS datetime ) < @Hasta )
), RC AS (
    SELECT CAST( r.CreatedDateTime AS date ) AS Dia, CASE WHEN r.CreatedDateTime < @Ventana THEN 0 ELSE 1 END AS Despues,
           COUNT(*) AS Reservas, SUM( r.Quantity ) AS Personas, SUM( CASE WHEN r.Status = 2 THEN 1 ELSE 0 END ) AS Canceladas
    FROM dbo.SundayServiceReservation r
    WHERE r.CreatedDateTime >= @Desde AND r.CreatedDateTime < @Hasta
    GROUP BY CAST( r.CreatedDateTime AS date ), CASE WHEN r.CreatedDateTime < @Ventana THEN 0 ELSE 1 END
), CI AS (
    SELECT CAST( r.CheckedInDateTime AS date ) AS Dia, CASE WHEN r.CheckedInDateTime < @Ventana THEN 0 ELSE 1 END AS Despues,
           COUNT(*) AS CheckIns, SUM( r.Quantity ) AS PersonasCheckIn
    FROM dbo.SundayServiceReservation r
    WHERE r.CheckedInDateTime >= @Desde AND r.CheckedInDateTime < @Hasta AND r.Status = 3
    GROUP BY CAST( r.CheckedInDateTime AS date ), CASE WHEN r.CheckedInDateTime < @Ventana THEN 0 ELSE 1 END
)
SELECT CONVERT( char(10), c.Dia, 23 ) AS Dia, SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', c.Dia ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       CASE c.Despues WHEN 0 THEN 'antes' ELSE 'despues' END AS Periodo,
       ISNULL( rc.Reservas, 0 ) AS ReservasCreadas, ISNULL( rc.Personas, 0 ) AS Personas, ISNULL( rc.Canceladas, 0 ) AS DeEsasCanceladas,
       ISNULL( ci.CheckIns, 0 ) AS CheckIns, ISNULL( ci.PersonasCheckIn, 0 ) AS PersonasCheckIn
FROM Cal c
LEFT JOIN RC rc ON rc.Dia = c.Dia AND rc.Despues = c.Despues
LEFT JOIN CI ci ON ci.Dia = c.Dia AND ci.Despues = c.Despues
ORDER BY c.Dia, c.Despues;

PRINT N'-- 5c. Totales por periodo';
DECLARE @ResAntes int, @ResDespues int, @CiAntes int, @CiDespues int;
SELECT @ResAntes = ISNULL( SUM( CASE WHEN r.CreatedDateTime >= @Desde AND r.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ), 0 ),
       @ResDespues = ISNULL( SUM( CASE WHEN r.CreatedDateTime >= @Ventana AND r.CreatedDateTime < @Hasta THEN 1 ELSE 0 END ), 0 ),
       @CiAntes = ISNULL( SUM( CASE WHEN r.Status = 3 AND r.CheckedInDateTime >= @Desde AND r.CheckedInDateTime < @Ventana THEN 1 ELSE 0 END ), 0 ),
       @CiDespues = ISNULL( SUM( CASE WHEN r.Status = 3 AND r.CheckedInDateTime >= @Ventana AND r.CheckedInDateTime < @Hasta THEN 1 ELSE 0 END ), 0 )
FROM dbo.SundayServiceReservation r
WHERE r.CreatedDateTime >= @Desde OR r.CheckedInDateTime >= @Desde;
SELECT v.Periodo, CAST( v.Dias AS decimal(9,1) ) AS Dias, v.Reservas AS ReservasCreadas, CAST( v.Reservas / v.Dias AS decimal(12,1) ) AS ReservasPorDia,
       v.CheckIns, CAST( v.CheckIns / v.Dias AS decimal(12,1) ) AS CheckInsPorDia
FROM ( VALUES ( 'antes', @DiasAntes, @ResAntes, @CiAntes ), ( 'despues', @DiasDespues, @ResDespues, @CiDespues ) ) v( Periodo, Dias, Reservas, CheckIns );

PRINT N'-- 5d. Por fecha de servicio (desde @Desde hasta 21 días adelante): cupos, capacidad y personas por estado';
PRINT N'--     En servicios pasados, «PersonasActivas» son las que reservaron y no llegaron';
SELECT CONVERT( char(10), s.OccurrenceDate, 23 ) AS FechaServicio, SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', s.OccurrenceDate ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       COUNT(*) AS Cupos, SUM( CASE WHEN s.IsActive = 1 THEN 1 ELSE 0 END ) AS CuposActivos, SUM( s.Capacity ) AS Capacidad,
       SUM( s.ReservedCount ) AS ReservedCount, SUM( s.HoldCount ) AS HoldCount,
       SUM( ISNULL( x.Activas, 0 ) ) AS PersonasActivas, SUM( ISNULL( x.ConCheckIn, 0 ) ) AS PersonasConCheckIn, SUM( ISNULL( x.Canceladas, 0 ) ) AS PersonasCanceladas,
       CAST( 100.0 * SUM( s.ReservedCount ) / NULLIF( SUM( s.Capacity ), 0 ) AS decimal(5,1) ) AS PctOcupado
FROM dbo.SundayServiceSlot s
OUTER APPLY ( SELECT SUM( CASE WHEN r.Status = 1 THEN r.Quantity ELSE 0 END ) AS Activas, SUM( CASE WHEN r.Status = 3 THEN r.Quantity ELSE 0 END ) AS ConCheckIn,
                     SUM( CASE WHEN r.Status = 2 THEN r.Quantity ELSE 0 END ) AS Canceladas
              FROM dbo.SundayServiceReservation r WHERE r.SlotId = s.Id ) x
WHERE s.OccurrenceDate >= CAST( @Desde AS date ) AND s.OccurrenceDate <= DATEADD( day, 21, CAST( @Hasta AS date ) )
GROUP BY s.OccurrenceDate
HAVING SUM( s.ReservedCount ) > 0 OR SUM( ISNULL( x.Activas, 0 ) + ISNULL( x.ConCheckIn, 0 ) + ISNULL( x.Canceladas, 0 ) ) > 0 OR SUM( s.HoldCount ) > 0
ORDER BY s.OccurrenceDate;

PRINT N'-- 5e. Holds colgados (vencidos hace más de 15 min según el reloj de SQL; el job los borra cada 5 min) y contadores HoldCount';
DECLARE @Holds int, @HoldsColgados int, @HoldMasViejo datetime, @SlotsHoldMal int;
SELECT @Holds = COUNT(*), @HoldsColgados = ISNULL( SUM( CASE WHEN h.ExpiresDateTime < DATEADD( minute, -15, GETDATE() ) THEN 1 ELSE 0 END ), 0 ),
       @HoldMasViejo = MIN( h.ExpiresDateTime )
FROM dbo.SundayServiceHold h;
SELECT @SlotsHoldMal = COUNT(*)
FROM dbo.SundayServiceSlot s
WHERE s.HoldCount < 0
   OR ( s.HoldCount > 0 AND NOT EXISTS ( SELECT 1 FROM dbo.SundayServiceHold h WHERE h.SlotId = s.Id ) );
SELECT @Holds AS HoldsEnTabla, @HoldsColgados AS HoldsColgados, CONVERT( varchar(16), @HoldMasViejo, 120 ) AS VencimientoMasViejo,
       @SlotsHoldMal AS CuposConHoldCountSinHolds, CONVERT( varchar(16), GETDATE(), 120 ) AS AhoraSegunSQL;

PRINT N'-- 5f. Cupos con ReservedCount distinto de SUM(Quantity) de las reservas en estado 1 o 3 (hasta 30; sin filas = todo cuadra).';
PRINT N'--     Si sale uno de un servicio con reservas en curso, volver a correr: puede ser una reserva a medio guardar';
DECLARE @SlotsMal int, @SlotsMalFuturos int, @SlotsSobreCapacidad int;
SELECT @SlotsMal = ISNULL( SUM( CASE WHEN s.ReservedCount <> ISNULL( x.SumaReal, 0 ) THEN 1 ELSE 0 END ), 0 ),
       @SlotsMalFuturos = ISNULL( SUM( CASE WHEN s.ReservedCount <> ISNULL( x.SumaReal, 0 ) AND s.OccurrenceDate >= CAST( GETDATE() AS date ) THEN 1 ELSE 0 END ), 0 ),
       @SlotsSobreCapacidad = ISNULL( SUM( CASE WHEN s.ReservedCount + s.HoldCount > s.Capacity THEN 1 ELSE 0 END ), 0 )
FROM dbo.SundayServiceSlot s
OUTER APPLY ( SELECT SUM( r.Quantity ) AS SumaReal FROM dbo.SundayServiceReservation r WHERE r.SlotId = s.Id AND r.Status IN ( 1, 3 ) ) x;
SELECT TOP (30) s.Id AS SlotId, s.CampusId, CONVERT( char(10), s.OccurrenceDate, 23 ) AS FechaServicio, s.ScheduleId, s.IsActive AS Activo, s.Capacity AS Capacidad,
       s.ReservedCount, ISNULL( x.SumaReal, 0 ) AS SumaReal, s.ReservedCount - ISNULL( x.SumaReal, 0 ) AS Diferencia, s.HoldCount,
       CASE WHEN s.OccurrenceDate >= CAST( GETDATE() AS date ) THEN N'REVISAR: servicio futuro con contador descuadrado' ELSE N'servicio pasado' END AS Nota
FROM dbo.SundayServiceSlot s
OUTER APPLY ( SELECT SUM( r.Quantity ) AS SumaReal FROM dbo.SundayServiceReservation r WHERE r.SlotId = s.Id AND r.Status IN ( 1, 3 ) ) x
WHERE s.ReservedCount <> ISNULL( x.SumaReal, 0 )
ORDER BY s.OccurrenceDate DESC, s.Id;

SELECT N'5. Reservas dominicales' AS Bloque,
       CASE WHEN @HoldsColgados > 0 OR @SlotsHoldMal > 0 OR @SlotsMal > 0 OR @SlotsSobreCapacidad > 0
                 THEN N'REVISAR: ' + CAST( @HoldsColgados AS nvarchar(8) ) + N' hold(s) colgados, ' + CAST( @SlotsHoldMal AS nvarchar(8) ) + N' cupo(s) con HoldCount sin holds, '
                      + CAST( @SlotsMal AS nvarchar(8) ) + N' cupo(s) con ReservedCount descuadrado (' + CAST( @SlotsMalFuturos AS nvarchar(8) ) + N' de servicios futuros), '
                      + CAST( @SlotsSobreCapacidad AS nvarchar(8) ) + N' sobre su capacidad'
            WHEN @ResDespues = 0 AND @ResAntes > 0 THEN N'REVISAR: ninguna reserva creada desde la ventana (antes hubo ' + CAST( @ResAntes AS nvarchar(10) ) + N')'
            ELSE N'OK: sin holds colgados y todos los contadores cuadran' END AS Resultado,
       @ResAntes AS ReservasAntes, @ResDespues AS ReservasDespues, @CiAntes AS CheckInsAntes, @CiDespues AS CheckInsDespues;
PRINT N'   [bloque 5: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 6. Pagos y órdenes de Eventos
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
DECLARE @DiasAntes decimal(9,2) = NULLIF( DATEDIFF( minute, @Desde, @Ventana ), 0 ) / 1440.0, @DiasDespues decimal(9,2) = NULLIF( DATEDIFF( minute, @Ventana, @Hasta ), 0 ) / 1440.0;
PRINT N'';
PRINT N'== 6. Pagos y donaciones (FinancialTransaction, por TransactionDateTime) y órdenes de Eventos. Montos en GTQ, sumados';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;

PRINT N'-- 6a. Transacciones: totales por periodo';
DECLARE @TxAntes int, @TxDespues int;
SELECT @TxAntes = ISNULL( SUM( CASE WHEN t.TransactionDateTime < @Ventana THEN 1 ELSE 0 END ), 0 ), @TxDespues = ISNULL( SUM( CASE WHEN t.TransactionDateTime < @Ventana THEN 0 ELSE 1 END ), 0 )
FROM dbo.FinancialTransaction t WHERE t.TransactionDateTime >= @Desde AND t.TransactionDateTime < @Hasta;
SELECT CASE WHEN t.TransactionDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo,
       CAST( CASE WHEN MIN( t.TransactionDateTime ) < @Ventana THEN @DiasAntes ELSE @DiasDespues END AS decimal(9,1) ) AS Dias,
       COUNT(*) AS Transacciones,
       CAST( COUNT(*) / CASE WHEN MIN( t.TransactionDateTime ) < @Ventana THEN @DiasAntes ELSE @DiasDespues END AS decimal(12,1) ) AS PorDia,
       CAST( SUM( ISNULL( d.Monto, 0 ) ) AS decimal(18,2) ) AS MontoGTQ,
       CAST( SUM( ISNULL( d.Monto, 0 ) ) / CASE WHEN MIN( t.TransactionDateTime ) < @Ventana THEN @DiasAntes ELSE @DiasDespues END AS decimal(18,2) ) AS MontoPorDia,
       SUM( CASE WHEN r.Id IS NULL THEN 0 ELSE 1 END ) AS Reembolsos, SUM( CASE WHEN t.ScheduledTransactionId IS NULL THEN 0 ELSE 1 END ) AS Programadas,
       COUNT( DISTINCT CAST( t.TransactionDateTime AS date ) ) AS DiasConTransacciones, CONVERT( varchar(16), MAX( t.TransactionDateTime ), 120 ) AS Ultima
FROM dbo.FinancialTransaction t
OUTER APPLY ( SELECT SUM( fd.Amount ) AS Monto FROM dbo.FinancialTransactionDetail fd WHERE fd.TransactionId = t.Id ) d
LEFT JOIN dbo.FinancialTransactionRefund r ON r.Id = t.Id
WHERE t.TransactionDateTime >= @Desde AND t.TransactionDateTime < @Hasta
GROUP BY CASE WHEN t.TransactionDateTime < @Ventana THEN 'antes' ELSE 'despues' END
ORDER BY 1;

PRINT N'-- 6b. Transacciones por día';
;WITH Cal AS (
    SELECT d.Dia, p.Despues
    FROM ( SELECT TOP ( DATEDIFF( day, @Desde, @Hasta ) + 1 )
                  DATEADD( day, ROW_NUMBER() OVER ( ORDER BY ( SELECT NULL ) ) - 1, CAST( @Desde AS date ) ) AS Dia
           FROM sys.all_columns ) d
    CROSS JOIN ( VALUES ( 0 ), ( 1 ) ) p( Despues )
    WHERE ( p.Despues = 0 AND CAST( d.Dia AS datetime ) < @Ventana )
       OR ( p.Despues = 1 AND DATEADD( day, 1, CAST( d.Dia AS datetime ) ) > @Ventana AND CAST( d.Dia AS datetime ) < @Hasta )
), T AS (
    SELECT CAST( t.TransactionDateTime AS date ) AS Dia, CASE WHEN t.TransactionDateTime < @Ventana THEN 0 ELSE 1 END AS Despues,
           COUNT(*) AS n, SUM( ISNULL( d.Monto, 0 ) ) AS Monto, SUM( CASE WHEN r.Id IS NULL THEN 0 ELSE 1 END ) AS Reembolsos,
           SUM( CASE WHEN t.FinancialGatewayId IS NULL THEN 0 ELSE 1 END ) AS ConPasarela
    FROM dbo.FinancialTransaction t
    OUTER APPLY ( SELECT SUM( fd.Amount ) AS Monto FROM dbo.FinancialTransactionDetail fd WHERE fd.TransactionId = t.Id ) d
    LEFT JOIN dbo.FinancialTransactionRefund r ON r.Id = t.Id
    WHERE t.TransactionDateTime >= @Desde AND t.TransactionDateTime < @Hasta
    GROUP BY CAST( t.TransactionDateTime AS date ), CASE WHEN t.TransactionDateTime < @Ventana THEN 0 ELSE 1 END
)
SELECT CONVERT( char(10), c.Dia, 23 ) AS Dia, SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', c.Dia ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       CASE c.Despues WHEN 0 THEN 'antes' ELSE 'despues' END AS Periodo,
       ISNULL( t.n, 0 ) AS Transacciones, CAST( ISNULL( t.Monto, 0 ) AS decimal(18,2) ) AS MontoGTQ, ISNULL( t.ConPasarela, 0 ) AS ConPasarela, ISNULL( t.Reembolsos, 0 ) AS Reembolsos
FROM Cal c LEFT JOIN T t ON t.Dia = c.Dia AND t.Despues = c.Despues
ORDER BY c.Dia, c.Despues;

PRINT N'-- 6c. Transacciones por pasarela, estado y mensaje de la pasarela (dígitos como #)';
SELECT t.FinancialGatewayId AS PasarelaId, LEFT( g.Name, 30 ) AS Pasarela, t.Status AS Estado,
       TRANSLATE( CAST( LEFT( ISNULL( t.StatusMessage, N'' ), 60 ) AS nvarchar(60) ) COLLATE Latin1_General_100_BIN2, N'0123456789', N'##########' ) AS Mensaje,
       SUM( CASE WHEN t.TransactionDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes, SUM( CASE WHEN t.TransactionDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues,
       CAST( SUM( CASE WHEN t.TransactionDateTime < @Ventana THEN ISNULL( d.Monto, 0 ) ELSE 0 END ) AS decimal(18,2) ) AS MontoAntes,
       CAST( SUM( CASE WHEN t.TransactionDateTime < @Ventana THEN 0 ELSE ISNULL( d.Monto, 0 ) END ) AS decimal(18,2) ) AS MontoDespues,
       CONVERT( varchar(16), MAX( t.TransactionDateTime ), 120 ) AS Ultima
FROM dbo.FinancialTransaction t
OUTER APPLY ( SELECT SUM( fd.Amount ) AS Monto FROM dbo.FinancialTransactionDetail fd WHERE fd.TransactionId = t.Id ) d
LEFT JOIN dbo.FinancialGateway g ON g.Id = t.FinancialGatewayId
WHERE t.TransactionDateTime >= @Desde AND t.TransactionDateTime < @Hasta
GROUP BY t.FinancialGatewayId, LEFT( g.Name, 30 ), t.Status,
         TRANSLATE( CAST( LEFT( ISNULL( t.StatusMessage, N'' ), 60 ) AS nvarchar(60) ) COLLATE Latin1_General_100_BIN2, N'0123456789', N'##########' )
ORDER BY 6 DESC, 5 DESC;

PRINT N'-- 6d. Errores del log que tocan pagos, boletería o facturación, por el texto o por los primeros 1500 caracteres de la pila';
PRINT N'--     (Cybersource, Epay/VisaNet, FinancialPaymentDetail, FinancialGateway, Dar, Eventos, FEL, Odoo; sin el bloque de prueba TestCybersource)';
DECLARE @IdDesde int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Desde ORDER BY CreatedDateTime, Id ), 2147483647 );
DECLARE @IdHasta int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Hasta ORDER BY CreatedDateTime, Id ), 2147483647 );
-- Una pasada: se agrupa por tipo + texto + checksum de la pila; el filtro de palabras se aplica después, sobre una fila
-- representante de cada grupo (IdRep), que se vuelve a leer por su clave.
DECLARE @P nvarchar(max);
;WITH S AS (
    SELECT LEFT( ISNULL( e.ExceptionType, N'' ), 60 ) AS Tipo,
           CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 AS d,
           MIN( e.Id ) AS IdRep,
           SUM( CASE WHEN e.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes,
           SUM( CASE WHEN e.CreatedDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues,
           MAX( e.CreatedDateTime ) AS Ultima, MAX( e.Id ) AS IdEjemplo
    FROM dbo.ExceptionLog e
    CROSS APPLY ( SELECT CAST( LEFT( ISNULL( e.StackTrace, N'' ), 1500 ) AS nvarchar(1500) ) COLLATE Latin1_General_100_BIN2 AS st ) x
    WHERE e.Id >= @IdDesde AND e.Id < @IdHasta
    GROUP BY LEFT( ISNULL( e.ExceptionType, N'' ), 60 ), CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2,
             BINARY_CHECKSUM( x.st )
), G AS (
    SELECT s.Tipo, s.d, s.Antes, s.Despues, s.Ultima, s.IdEjemplo
    FROM S s
    JOIN dbo.ExceptionLog r ON r.Id = s.IdRep
    CROSS APPLY ( SELECT s.d + N' | ' + CAST( LEFT( ISNULL( r.StackTrace, N'' ), 1500 ) AS nvarchar(1500) ) COLLATE Latin1_General_100_BIN2 AS t ) x
    WHERE ( x.t LIKE N'%yber[Ss]ource%' OR x.t LIKE N'%Epay%' OR x.t LIKE N'%Visa[Nn]et%' OR x.t LIKE N'%FinancialPaymentDetail%' OR x.t LIKE N'%FinancialGateway%'
            OR x.t LIKE N'%Rock.Blocks.Dar%' OR x.t LIKE N'%Eventos%' OR x.t LIKE N'%FelService%' OR x.t LIKE N'%[Oo]doo%' )
      AND x.t NOT LIKE N'%TestCybersource.ascx%'
), F AS (
    SELECT g.Tipo, m.Firma, SUM( g.Antes ) AS Antes, SUM( g.Despues ) AS Despues, MAX( g.Ultima ) AS Ultima, MAX( g.IdEjemplo ) AS IdEjemplo
    FROM G g
    CROSS APPLY ( SELECT REPLACE( REPLACE( REPLACE( g.d, NCHAR(13), N' ' ), NCHAR(10), N' ' ), NCHAR(9), N' ' ) AS d0 ) a
    CROSS APPLY ( SELECT CHARINDEX( N'@', a.d0 ) AS p ) b
    CROSS APPLY ( SELECT CASE WHEN b.p > 1 THEN CHARINDEX( N' ', REVERSE( LEFT( a.d0, b.p - 1 ) ) ) ELSE 0 END AS k ) c
    CROSS APPLY ( SELECT TRANSLATE( LEFT( CASE WHEN b.p = 0 THEN a.d0 WHEN c.k = 0 THEN N'[correo]' ELSE LEFT( a.d0, b.p - c.k ) + N'[correo]' END, 70 ),
                                    N'0123456789', N'##########' ) AS Firma ) m
    GROUP BY g.Tipo, m.Firma
)
SELECT @P = ( SELECT f.Tipo, f.Firma, f.Antes, f.Despues, f.Ultima, f.IdEjemplo FROM F f FOR JSON PATH, INCLUDE_NULL_VALUES )
OPTION ( MAXDOP 2 );

SELECT TOP (25) CASE WHEN f.Antes = 0 THEN N'NUEVO' WHEN f.Despues = 0 THEN N'ya no aparece'
                     WHEN f.Despues >= 5 AND f.Despues / @DiasDespues >= 2.0 * f.Antes / @DiasAntes THEN N'SUBE' ELSE N'' END AS Tendencia,
       f.Antes, f.Despues, CAST( f.Antes / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( f.Despues / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues,
       CONVERT( varchar(16), f.Ultima, 120 ) AS Ultima, f.IdEjemplo, f.Tipo, f.Firma
FROM OPENJSON( @P ) WITH ( Tipo nvarchar(60), Firma nvarchar(80), Antes int, Despues int, Ultima datetime2(0), IdEjemplo int ) f
ORDER BY CASE WHEN f.Antes = 0 THEN 0 ELSE 1 END, f.Despues DESC, f.Antes DESC;
DECLARE @ErrPagoAntes int, @ErrPagoDespues int, @ErrPagoNuevos int, @ErrPagoSuben int;
SELECT @ErrPagoAntes = ISNULL( SUM( f.Antes ), 0 ), @ErrPagoDespues = ISNULL( SUM( f.Despues ), 0 ),
       @ErrPagoNuevos = ISNULL( SUM( CASE WHEN f.Antes = 0 AND f.Despues > 0 THEN 1 ELSE 0 END ), 0 ),
       @ErrPagoSuben = ISNULL( SUM( CASE WHEN f.Antes > 0 AND f.Despues >= 5 AND f.Despues / @DiasDespues >= 2.0 * f.Antes / @DiasAntes THEN 1 ELSE 0 END ), 0 )
FROM OPENJSON( @P ) WITH ( Antes int, Despues int ) f;

DECLARE @OrdAntes int = 0, @OrdDespues int = 0, @Cobrando int = 0, @PagadasSinTx int = 0, @SinFel int = 0;
IF OBJECT_ID( N'dbo._com_vidareal_Events_Order', N'U' ) IS NOT NULL AND OBJECT_ID( N'dbo._com_vidareal_Events_Ticket', N'U' ) IS NOT NULL
BEGIN
    PRINT N'-- 6e. Órdenes de Eventos por día (solo días con órdenes; por CreatedDateTime). Estados: 0 pendiente, 1 pagada, 2 fallida, 3 reembolsada, 4 cancelada, 5 cobrando';
    SELECT CONVERT( char(10), CAST( o.CreatedDateTime AS date ), 23 ) AS Dia,
           SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', CAST( o.CreatedDateTime AS date ) ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
           CASE WHEN o.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo,
           COUNT(*) AS Ordenes, SUM( CASE WHEN o.Status = 1 THEN 1 ELSE 0 END ) AS Pagadas,
           CAST( SUM( CASE WHEN o.Status = 1 THEN o.Total ELSE 0 END ) AS decimal(18,2) ) AS MontoPagadoGTQ,
           SUM( CASE WHEN o.Status = 2 THEN 1 ELSE 0 END ) AS Fallidas, SUM( CASE WHEN o.Status = 4 THEN 1 ELSE 0 END ) AS Canceladas,
           SUM( CASE WHEN o.Status = 0 THEN 1 ELSE 0 END ) AS Pendientes, SUM( CASE WHEN o.Status = 5 THEN 1 ELSE 0 END ) AS Cobrando,
           SUM( CASE WHEN o.Status = 3 THEN 1 ELSE 0 END ) AS Reembolsadas, SUM( CASE WHEN o.FelUuid IS NULL THEN 0 ELSE 1 END ) AS ConFel
    FROM dbo._com_vidareal_Events_Order o
    WHERE o.CreatedDateTime >= @Desde AND o.CreatedDateTime < @Hasta
    GROUP BY CAST( o.CreatedDateTime AS date ), CASE WHEN o.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END
    ORDER BY 1, 3;

    PRINT N'-- 6f. Órdenes por periodo, estado y estado en Odoo. Señales de problema que entran al resultado: «cobrando» hace más de';
    PRINT N'--     30 min; pagada con monto y sin transacción; pagada con monto y sin FEL (las dos últimas, desde la ventana)';
    SELECT @OrdAntes = ISNULL( SUM( CASE WHEN o.CreatedDateTime >= @Desde AND o.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ), 0 ),
           @OrdDespues = ISNULL( SUM( CASE WHEN o.CreatedDateTime >= @Ventana AND o.CreatedDateTime < @Hasta THEN 1 ELSE 0 END ), 0 ),
           @Cobrando = ISNULL( SUM( CASE WHEN o.Status = 5 AND o.CreatedDateTime < DATEADD( minute, -30, @Ahora ) THEN 1 ELSE 0 END ), 0 ),
           @PagadasSinTx = ISNULL( SUM( CASE WHEN o.Status = 1 AND o.Total > 0 AND o.FinancialTransactionId IS NULL AND o.CreatedDateTime >= @Ventana THEN 1 ELSE 0 END ), 0 ),
           @SinFel = ISNULL( SUM( CASE WHEN o.Status = 1 AND o.Total > 0 AND o.FelUuid IS NULL AND o.CreatedDateTime >= @Ventana AND o.CreatedDateTime < DATEADD( minute, -30, @Ahora ) THEN 1 ELSE 0 END ), 0 )
    FROM dbo._com_vidareal_Events_Order o;
    SELECT CASE WHEN o.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo, o.Status AS Estado, ISNULL( o.OdooStatus, N'(sin estado Odoo)' ) AS EstadoOdoo,
           COUNT(*) AS Ordenes, CAST( SUM( o.Total ) AS decimal(18,2) ) AS TotalGTQ,
           SUM( CASE WHEN o.FinancialTransactionId IS NULL THEN 0 ELSE 1 END ) AS ConTransaccion, SUM( CASE WHEN o.FelUuid IS NULL THEN 0 ELSE 1 END ) AS ConFel,
           SUM( CASE WHEN o.WantsInvoice = 1 THEN 1 ELSE 0 END ) AS PidieronFactura, CONVERT( varchar(16), MAX( o.CreatedDateTime ), 120 ) AS Ultima
    FROM dbo._com_vidareal_Events_Order o
    WHERE o.CreatedDateTime >= @Desde AND o.CreatedDateTime < @Hasta
    GROUP BY CASE WHEN o.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END, o.Status, ISNULL( o.OdooStatus, N'(sin estado Odoo)' )
    ORDER BY 1, 2, 3;

    PRINT N'-- 6g. Boletos creados y escaneos por periodo (boletos: 0 válido, 1 con check-in, 2 cancelado, 3 reembolsado, 4 apartado)';
    SELECT CASE WHEN t.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo, COUNT(*) AS Boletos,
           SUM( CASE WHEN t.Status IN ( 0, 1 ) THEN 1 ELSE 0 END ) AS Vigentes, SUM( CASE WHEN t.Status = 2 THEN 1 ELSE 0 END ) AS Cancelados,
           SUM( CASE WHEN t.Status = 4 THEN 1 ELSE 0 END ) AS Apartados,
           SUM( CASE WHEN t.Status IN ( 0, 1 ) AND t.EmailSentDateTime IS NULL THEN 1 ELSE 0 END ) AS VigentesSinCorreoEnviado
    FROM dbo._com_vidareal_Events_Ticket t
    WHERE t.CreatedDateTime >= @Desde AND t.CreatedDateTime < @Hasta
    GROUP BY CASE WHEN t.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END
    ORDER BY 1;
    IF OBJECT_ID( N'dbo._com_vidareal_Events_CheckinLog', N'U' ) IS NOT NULL
        SELECT CASE WHEN l.ScannedDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo, COUNT(*) AS Escaneos,
               SUM( CASE WHEN l.Result = 0 THEN 1 ELSE 0 END ) AS Validos, SUM( CASE WHEN l.Result = 1 THEN 1 ELSE 0 END ) AS YaUsados,
               SUM( CASE WHEN l.Result >= 2 THEN 1 ELSE 0 END ) AS Rechazados, CONVERT( varchar(16), MAX( l.ScannedDateTime ), 120 ) AS Ultimo
        FROM dbo._com_vidareal_Events_CheckinLog l
        WHERE l.ScannedDateTime >= @Desde AND l.ScannedDateTime < @Hasta
        GROUP BY CASE WHEN l.ScannedDateTime < @Ventana THEN 'antes' ELSE 'despues' END
        ORDER BY 1;
END
ELSE
    PRINT N'-- 6e. No existen las tablas _com_vidareal_Events_Order / _Ticket en esta BD: se omite boletería.';

SELECT N'6. Pagos y Eventos' AS Bloque,
       CASE WHEN @TxDespues = 0 AND @TxAntes >= 5 THEN N'REVISAR: ninguna transacción desde la ventana (antes hubo ' + CAST( @TxAntes AS nvarchar(10) ) + N')'
            WHEN @Cobrando + @PagadasSinTx + @SinFel > 0
                 THEN N'REVISAR: órdenes de Eventos: ' + CAST( @Cobrando AS nvarchar(6) ) + N' colgadas en «cobrando», ' + CAST( @PagadasSinTx AS nvarchar(6) )
                      + N' pagadas sin transacción, ' + CAST( @SinFel AS nvarchar(6) ) + N' pagadas sin FEL (desde la ventana); ver 6f'
            WHEN @ErrPagoNuevos + @ErrPagoSuben > 0
                 THEN N'REVISAR: ' + CAST( @ErrPagoNuevos AS nvarchar(6) ) + N' error(es) NUEVOS de pagos/boletería y ' + CAST( @ErrPagoSuben AS nvarchar(6) ) + N' que SUBEN al doble o más; ver 6d'
            ELSE N'OK: hay transacciones después de la ventana, ninguna orden colgada y sin errores nuevos de pagos' END AS Resultado,
       @TxAntes AS TxAntes, @TxDespues AS TxDespues, @OrdAntes AS OrdenesAntes, @OrdDespues AS OrdenesDespues,
       @ErrPagoAntes AS ErroresPagoAntes, @ErrPagoDespues AS ErroresPagoDespues;
PRINT N'   [bloque 6: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 7. Comunicaciones
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime );
DECLARE @DiasAntes decimal(9,2) = NULLIF( DATEDIFF( minute, @Desde, @Ventana ), 0 ) / 1440.0, @DiasDespues decimal(9,2) = NULLIF( DATEDIFF( minute, @Ventana, @Hasta ), 0 ) / 1440.0;
PRINT N'';
PRINT N'== 7. Comunicaciones (por fecha de creación de la comunicación). Destinatarios: entregado = estados 1 y 4, fallido = 2, pendiente = 0 y 5, cancelado = 3';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;

-- Una fila por medio y transporte; la leen el listado 7a y el resultado.
DECLARE @M nvarchar(max) = (
    SELECT ISNULL( RIGHT( et.Name, CHARINDEX( N'.', REVERSE( et.Name ) + N'.' ) - 1 ), N'(sin medio)' ) AS Medio,
           ISNULL( RIGHT( cr.TransportEntityTypeName, CHARINDEX( N'.', REVERSE( cr.TransportEntityTypeName ) + N'.' ) - 1 ), N'' ) AS Transporte,
           SUM( CASE WHEN c.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ) AS DestAntes,
           SUM( CASE WHEN c.CreatedDateTime < @Ventana AND cr.Status IN ( 1, 4 ) THEN 1 ELSE 0 END ) AS EntregadosAntes,
           SUM( CASE WHEN c.CreatedDateTime < @Ventana AND cr.Status = 2 THEN 1 ELSE 0 END ) AS FallidosAntes,
           SUM( CASE WHEN c.CreatedDateTime >= @Ventana THEN 1 ELSE 0 END ) AS DestDespues,
           SUM( CASE WHEN c.CreatedDateTime >= @Ventana AND cr.Status IN ( 1, 4 ) THEN 1 ELSE 0 END ) AS EntregadosDespues,
           SUM( CASE WHEN c.CreatedDateTime >= @Ventana AND cr.Status = 2 THEN 1 ELSE 0 END ) AS FallidosDespues,
           SUM( CASE WHEN c.CreatedDateTime >= @Ventana AND cr.Status IN ( 0, 5 ) THEN 1 ELSE 0 END ) AS PendientesDespues,
           SUM( CASE WHEN c.CreatedDateTime >= @Ventana AND cr.Status = 3 THEN 1 ELSE 0 END ) AS CanceladosDespues
    FROM dbo.Communication c
    JOIN dbo.CommunicationRecipient cr ON cr.CommunicationId = c.Id
    LEFT JOIN dbo.EntityType et ON et.Id = cr.MediumEntityTypeId
    WHERE c.CreatedDateTime >= @Desde AND c.CreatedDateTime < @Hasta
    GROUP BY ISNULL( RIGHT( et.Name, CHARINDEX( N'.', REVERSE( et.Name ) + N'.' ) - 1 ), N'(sin medio)' ),
             ISNULL( RIGHT( cr.TransportEntityTypeName, CHARINDEX( N'.', REVERSE( cr.TransportEntityTypeName ) + N'.' ) - 1 ), N'' )
    FOR JSON PATH, INCLUDE_NULL_VALUES );

PRINT N'-- 7a. Totales por medio y transporte. «MAS FALLOS» = 20 o más destinatarios después y % de fallidos mayor que 5 puntos + el doble del de antes';
SELECT m.Medio, m.Transporte, m.DestAntes, m.EntregadosAntes, m.FallidosAntes,
       CAST( 100.0 * m.FallidosAntes / NULLIF( m.DestAntes, 0 ) AS decimal(5,1) ) AS PctFallidosAntes,
       m.DestDespues, m.EntregadosDespues, m.FallidosDespues,
       CAST( 100.0 * m.FallidosDespues / NULLIF( m.DestDespues, 0 ) AS decimal(5,1) ) AS PctFallidosDespues,
       m.PendientesDespues, m.CanceladosDespues,
       CASE WHEN m.DestDespues >= 20 AND 100.0 * m.FallidosDespues / NULLIF( m.DestDespues, 0 ) > 5.0 + 2.0 * ISNULL( 100.0 * m.FallidosAntes / NULLIF( m.DestAntes, 0 ), 7.5 ) THEN N'MAS FALLOS'
            WHEN m.DestDespues = 0 AND m.DestAntes >= 20 THEN N'NOTA: sin envíos desde la ventana'
            ELSE N'' END AS Nota
FROM OPENJSON( @M ) WITH ( Medio nvarchar(60), Transporte nvarchar(60), DestAntes int, EntregadosAntes int, FallidosAntes int,
                           DestDespues int, EntregadosDespues int, FallidosDespues int, PendientesDespues int, CanceladosDespues int ) m
ORDER BY m.Medio, m.Transporte;

PRINT N'-- 7b. Por día y medio (solo días con comunicaciones)';
SELECT CONVERT( char(10), CAST( c.CreatedDateTime AS date ), 23 ) AS Dia,
       SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', CAST( c.CreatedDateTime AS date ) ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       CASE WHEN c.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END AS Periodo,
       ISNULL( RIGHT( et.Name, CHARINDEX( N'.', REVERSE( et.Name ) + N'.' ) - 1 ), N'(sin medio)' ) AS Medio,
       COUNT( DISTINCT c.Id ) AS Comunicaciones, COUNT(*) AS Destinatarios,
       SUM( CASE WHEN cr.Status IN ( 1, 4 ) THEN 1 ELSE 0 END ) AS Entregados, SUM( CASE WHEN cr.Status = 4 THEN 1 ELSE 0 END ) AS Abiertos,
       SUM( CASE WHEN cr.Status = 2 THEN 1 ELSE 0 END ) AS Fallidos, SUM( CASE WHEN cr.Status IN ( 0, 5 ) THEN 1 ELSE 0 END ) AS Pendientes,
       SUM( CASE WHEN cr.Status = 3 THEN 1 ELSE 0 END ) AS Cancelados
FROM dbo.Communication c
JOIN dbo.CommunicationRecipient cr ON cr.CommunicationId = c.Id
LEFT JOIN dbo.EntityType et ON et.Id = cr.MediumEntityTypeId
WHERE c.CreatedDateTime >= @Desde AND c.CreatedDateTime < @Hasta
GROUP BY CAST( c.CreatedDateTime AS date ), CASE WHEN c.CreatedDateTime < @Ventana THEN 'antes' ELSE 'despues' END,
         ISNULL( RIGHT( et.Name, CHARINDEX( N'.', REVERSE( et.Name ) + N'.' ) - 1 ), N'(sin medio)' )
ORDER BY 1, 3, 4;

PRINT N'-- 7c. Motivos de fallo más frecuentes (texto cortado, sin dígitos ni correos)';
;WITH G AS (
    SELECT ISNULL( RIGHT( et.Name, CHARINDEX( N'.', REVERSE( et.Name ) + N'.' ) - 1 ), N'(sin medio)' ) AS Medio,
           CAST( LEFT( ISNULL( cr.StatusNote, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 AS d,
           SUM( CASE WHEN c.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes, SUM( CASE WHEN c.CreatedDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues
    FROM dbo.Communication c
    JOIN dbo.CommunicationRecipient cr ON cr.CommunicationId = c.Id
    LEFT JOIN dbo.EntityType et ON et.Id = cr.MediumEntityTypeId
    WHERE c.CreatedDateTime >= @Desde AND c.CreatedDateTime < @Hasta AND cr.Status = 2
    GROUP BY ISNULL( RIGHT( et.Name, CHARINDEX( N'.', REVERSE( et.Name ) + N'.' ) - 1 ), N'(sin medio)' ),
             CAST( LEFT( ISNULL( cr.StatusNote, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2
)
SELECT TOP (25) g.Medio, SUM( g.Antes ) AS Antes, SUM( g.Despues ) AS Despues,
       CASE WHEN SUM( g.Antes ) = 0 THEN N'NUEVO' ELSE N'' END AS Tendencia, m.Motivo
FROM G g
CROSS APPLY ( SELECT REPLACE( REPLACE( REPLACE( g.d, NCHAR(13), N' ' ), NCHAR(10), N' ' ), NCHAR(9), N' ' ) AS d0 ) a
CROSS APPLY ( SELECT CHARINDEX( N'@', a.d0 ) AS p ) b
CROSS APPLY ( SELECT CASE WHEN b.p > 1 THEN CHARINDEX( N' ', REVERSE( LEFT( a.d0, b.p - 1 ) ) ) ELSE 0 END AS k ) c
CROSS APPLY ( SELECT TRANSLATE( LEFT( CASE WHEN b.p = 0 THEN a.d0 WHEN c.k = 0 THEN N'[correo]' ELSE LEFT( a.d0, b.p - c.k ) + N'[correo]' END, 70 ),
                                N'0123456789', N'##########' ) AS Motivo ) m
GROUP BY g.Medio, m.Motivo
ORDER BY 3 DESC, 2 DESC;

DECLARE @DestAntes int, @DestDespues int, @MediosPeor int, @Atorados int;
SELECT @DestAntes = ISNULL( SUM( m.DestAntes ), 0 ), @DestDespues = ISNULL( SUM( m.DestDespues ), 0 ),
       @MediosPeor = ISNULL( SUM( CASE WHEN m.DestDespues >= 20 AND 100.0 * m.FallidosDespues / NULLIF( m.DestDespues, 0 ) > 5.0 + 2.0 * ISNULL( 100.0 * m.FallidosAntes / NULLIF( m.DestAntes, 0 ), 7.5 ) THEN 1 ELSE 0 END ), 0 )
FROM OPENJSON( @M ) WITH ( DestAntes int, FallidosAntes int, DestDespues int, FallidosDespues int ) m;
-- Destinatarios pendientes de una comunicación aprobada (estado 3) creada después de la ventana, sin envío futuro, con más de 2 h de espera
SELECT @Atorados = COUNT(*)
FROM dbo.Communication c JOIN dbo.CommunicationRecipient cr ON cr.CommunicationId = c.Id
WHERE c.CreatedDateTime >= @Ventana AND c.CreatedDateTime < DATEADD( hour, -2, @Ahora ) AND c.Status = 3
  AND ( c.FutureSendDateTime IS NULL OR c.FutureSendDateTime < DATEADD( hour, -2, @Ahora ) ) AND cr.Status = 0;

SELECT N'7. Comunicaciones' AS Bloque,
       CASE WHEN @DestDespues = 0 AND @DestAntes >= 20 THEN N'REVISAR: ninguna comunicación desde la ventana (antes hubo ' + CAST( @DestAntes AS nvarchar(10) ) + N' destinatarios)'
            WHEN @MediosPeor > 0 OR @Atorados > 0
                 THEN N'REVISAR: ' + CAST( @MediosPeor AS nvarchar(6) ) + N' medio(s) con bastantes más fallos que antes (7a) y ' + CAST( @Atorados AS nvarchar(8) )
                      + N' destinatario(s) pendientes hace más de 2 h (cola atorada)'
            ELSE N'OK: se sigue enviando, sin más fallos que antes ni cola atorada' END AS Resultado,
       @DestAntes AS DestinatariosAntes, @DestDespues AS DestinatariosDespues,
       CAST( @DestAntes / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( @DestDespues / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues;
PRINT N'   [bloque 7: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
GO

-- =====================================================================================================================
-- 8. Páginas con errores y páginas más usadas
-- =====================================================================================================================
DECLARE @t0 datetime2(7) = SYSDATETIME(), @c varbinary(128) = CONTEXT_INFO();
DECLARE @Desde datetime = CAST( SUBSTRING( @c, 1, 8 ) AS datetime ), @Ventana datetime = CAST( SUBSTRING( @c, 9, 8 ) AS datetime ),
        @Hasta datetime = CAST( SUBSTRING( @c, 17, 8 ) AS datetime ), @Ahora datetime = CAST( SUBSTRING( @c, 25, 8 ) AS datetime ),
        @AhoraSql datetime = CAST( SUBSTRING( @c, 33, 8 ) AS datetime );
DECLARE @DiasAntes decimal(9,2) = NULLIF( DATEDIFF( minute, @Desde, @Ventana ), 0 ) / 1440.0, @DiasDespues decimal(9,2) = NULLIF( DATEDIFF( minute, @Ventana, @Hasta ), 0 ) / 1440.0;
PRINT N'';
PRINT N'== 8. Páginas con errores (ExceptionLog.PageId) y páginas más usadas (Interaction de los sitios web)';
IF @c IS NULL BEGIN PRINT N'   Sin parámetros: correr el archivo completo (ver el bloque 0).'; RETURN; END;

DECLARE @IdDesde int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Desde ORDER BY CreatedDateTime, Id ), 2147483647 );
DECLARE @IdHasta int = ISNULL( ( SELECT TOP (1) Id FROM dbo.ExceptionLog WHERE CreatedDateTime >= @Hasta ORDER BY CreatedDateTime, Id ), 2147483647 );
DECLARE @Web int = ( SELECT Id FROM dbo.DefinedValue WHERE [Guid] = 'E503E77D-CF35-E09F-41A2-B213184F48E8' );   -- INTERACTIONCHANNELTYPE_WEBSITE (Rock/SystemGuid/DefinedValue.cs)

DECLARE @Pg nvarchar(max);
;WITH P AS (
    SELECT e.PageId, MAX( ISNULL( e.SiteId, 0 ) ) AS SiteId,
           SUM( CASE WHEN e.CreatedDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes, SUM( CASE WHEN e.CreatedDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues,
           SUM( CASE WHEN e.CreatedDateTime >= @Ventana AND x.d NOT LIKE N'%.ascx%' THEN 1 ELSE 0 END ) AS DespuesSinAscx,
           MAX( e.Id ) AS IdEjemplo, MAX( e.CreatedDateTime ) AS Ultima
    FROM dbo.ExceptionLog e
    CROSS APPLY ( SELECT CAST( LEFT( ISNULL( e.Description, N'' ), 200 ) AS nvarchar(200) ) COLLATE Latin1_General_100_BIN2 AS d ) x
    WHERE e.Id >= @IdDesde AND e.Id < @IdHasta AND e.PageId IS NOT NULL
    GROUP BY e.PageId
), V AS (
    SELECT ic.EntityId AS PageId,
           SUM( CASE WHEN i.InteractionDateTime < @Ventana THEN 1 ELSE 0 END ) AS Antes, SUM( CASE WHEN i.InteractionDateTime < @Ventana THEN 0 ELSE 1 END ) AS Despues
    FROM dbo.Interaction i
    JOIN dbo.InteractionComponent ic ON ic.Id = i.InteractionComponentId
    JOIN dbo.InteractionChannel ch ON ch.Id = ic.InteractionChannelId
    WHERE i.InteractionDateTime >= @Desde AND i.InteractionDateTime < @Hasta AND ch.ChannelTypeMediumValueId = @Web
    GROUP BY ic.EntityId
)
SELECT @Pg = ( SELECT p.PageId, NULLIF( p.SiteId, 0 ) AS SiteId, LEFT( pg.InternalName, 40 ) AS Pagina, p.Antes AS ErroresAntes, p.Despues AS ErroresDespues, p.DespuesSinAscx,
                      ISNULL( v.Antes, 0 ) AS VistasAntes, ISNULL( v.Despues, 0 ) AS VistasDespues, p.IdEjemplo, p.Ultima
               FROM P p
               LEFT JOIN V v ON v.PageId = p.PageId
               LEFT JOIN dbo.[Page] pg ON pg.Id = p.PageId
               FOR JSON PATH, INCLUDE_NULL_VALUES )
OPTION ( MAXDOP 2 );

PRINT N'-- 8a. Páginas con errores (hasta 30). DespuesSinAscx = sin contar los «.ascx que no existe» ni TestCybersource. Vistas = interacciones de la página';
SELECT TOP (30) p.PageId, p.SiteId, p.Pagina, p.ErroresAntes, p.ErroresDespues, p.DespuesSinAscx, p.VistasAntes, p.VistasDespues, p.IdEjemplo,
       CONVERT( varchar(16), p.Ultima, 120 ) AS UltimoError,
       CASE WHEN p.ErroresAntes = 0 AND p.DespuesSinAscx >= 3 THEN N'NUEVO: sin errores antes de la ventana' ELSE N'' END AS Nota
FROM OPENJSON( @Pg ) WITH ( PageId int, SiteId int, Pagina nvarchar(40), ErroresAntes int, ErroresDespues int, DespuesSinAscx int,
                            VistasAntes int, VistasDespues int, IdEjemplo int, Ultima datetime2(0) ) p
ORDER BY p.DespuesSinAscx DESC, p.ErroresDespues DESC, p.ErroresAntes DESC;
DECLARE @PaginasNuevas int = ( SELECT COUNT(*) FROM OPENJSON( @Pg ) WITH ( ErroresAntes int, DespuesSinAscx int ) p WHERE p.ErroresAntes = 0 AND p.DespuesSinAscx >= 3 );

PRINT N'-- 8b. Las 25 páginas más vistas después de la ventana, con su ritmo de antes';
SELECT TOP (25) ch.ChannelEntityId AS SiteId, ic.EntityId AS PageId, LEFT( pg.InternalName, 40 ) AS Pagina,
       SUM( CASE WHEN i.InteractionDateTime < @Ventana THEN 1 ELSE 0 END ) AS VistasAntes, SUM( CASE WHEN i.InteractionDateTime < @Ventana THEN 0 ELSE 1 END ) AS VistasDespues,
       CAST( SUM( CASE WHEN i.InteractionDateTime < @Ventana THEN 1 ELSE 0 END ) / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes,
       CAST( SUM( CASE WHEN i.InteractionDateTime < @Ventana THEN 0 ELSE 1 END ) / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues
FROM dbo.Interaction i
JOIN dbo.InteractionComponent ic ON ic.Id = i.InteractionComponentId
JOIN dbo.InteractionChannel ch ON ch.Id = ic.InteractionChannelId
LEFT JOIN dbo.[Page] pg ON pg.Id = ic.EntityId
WHERE i.InteractionDateTime >= @Desde AND i.InteractionDateTime < @Hasta AND ch.ChannelTypeMediumValueId = @Web
GROUP BY ch.ChannelEntityId, ic.EntityId, LEFT( pg.InternalName, 40 )
ORDER BY 5 DESC, 4 DESC;

PRINT N'-- 8c. Vistas de página por día (todos los sitios)';
-- El agregado por día se guarda en @V para que la unión con el calendario no lo recalcule; de ahí salen también los totales.
DECLARE @V nvarchar(max) = (
    SELECT CAST( i.InteractionDateTime AS date ) AS Dia, CASE WHEN i.InteractionDateTime < @Ventana THEN 0 ELSE 1 END AS Despues,
           COUNT(*) AS Vistas, COUNT( DISTINCT i.InteractionComponentId ) AS PaginasDistintas,
           COUNT( DISTINCT ISNULL( i.InteractionSessionId, 0 ) ) - MAX( CASE WHEN i.InteractionSessionId IS NULL THEN 1 ELSE 0 END ) AS Sesiones
    FROM dbo.Interaction i
    JOIN dbo.InteractionComponent ic ON ic.Id = i.InteractionComponentId
    JOIN dbo.InteractionChannel ch ON ch.Id = ic.InteractionChannelId
    WHERE i.InteractionDateTime >= @Desde AND i.InteractionDateTime < @Hasta AND ch.ChannelTypeMediumValueId = @Web
    GROUP BY CAST( i.InteractionDateTime AS date ), CASE WHEN i.InteractionDateTime < @Ventana THEN 0 ELSE 1 END
    FOR JSON PATH );
DECLARE @VistasAntes int, @VistasDespues int;
SELECT @VistasAntes = ISNULL( SUM( CASE WHEN v.Despues = 0 THEN v.Vistas ELSE 0 END ), 0 ), @VistasDespues = ISNULL( SUM( CASE WHEN v.Despues = 1 THEN v.Vistas ELSE 0 END ), 0 )
FROM OPENJSON( @V ) WITH ( Despues int, Vistas int ) v;
;WITH Cal AS (
    SELECT d.Dia, p.Despues
    FROM ( SELECT TOP ( DATEDIFF( day, @Desde, @Hasta ) + 1 )
                  DATEADD( day, ROW_NUMBER() OVER ( ORDER BY ( SELECT NULL ) ) - 1, CAST( @Desde AS date ) ) AS Dia
           FROM sys.all_columns ) d
    CROSS JOIN ( VALUES ( 0 ), ( 1 ) ) p( Despues )
    WHERE ( p.Despues = 0 AND CAST( d.Dia AS datetime ) < @Ventana )
       OR ( p.Despues = 1 AND DATEADD( day, 1, CAST( d.Dia AS datetime ) ) > @Ventana AND CAST( d.Dia AS datetime ) < @Hasta )
)
SELECT CONVERT( char(10), c.Dia, 23 ) AS Dia, SUBSTRING( 'lunmarmiejueviesabdom', ( DATEDIFF( day, '19000101', c.Dia ) % 7 ) * 3 + 1, 3 ) AS DiaSem,
       CASE c.Despues WHEN 0 THEN 'antes' ELSE 'despues' END AS Periodo,
       ISNULL( v.Vistas, 0 ) AS Vistas, ISNULL( v.PaginasDistintas, 0 ) AS PaginasDistintas, ISNULL( v.Sesiones, 0 ) AS Sesiones
FROM Cal c
LEFT JOIN OPENJSON( @V ) WITH ( Dia date, Despues int, Vistas int, PaginasDistintas int, Sesiones int ) v ON v.Dia = c.Dia AND v.Despues = c.Despues
ORDER BY c.Dia, c.Despues;

SELECT N'8. Páginas' AS Bloque,
       CASE WHEN @PaginasNuevas > 0 THEN N'REVISAR: ' + CAST( @PaginasNuevas AS nvarchar(6) ) + N' página(s) con errores que no tenían antes de la ventana; ver 8a'
            WHEN @VistasAntes >= 100 AND @VistasDespues / @DiasDespues < 0.5 * @VistasAntes / @DiasAntes THEN N'REVISAR: las vistas por día bajaron a menos de la mitad; ver 8c'
            ELSE N'OK: ninguna página con errores nuevos y el uso por día se mantiene' END AS Resultado,
       @VistasAntes AS VistasAntes, @VistasDespues AS VistasDespues,
       CAST( @VistasAntes / @DiasAntes AS decimal(12,1) ) AS PorDiaAntes, CAST( @VistasDespues / @DiasDespues AS decimal(12,1) ) AS PorDiaDespues;
PRINT N'   [bloque 8: ' + CAST( DATEDIFF( ms, @t0, SYSDATETIME() ) AS varchar(12) ) + N' ms]';
PRINT N'';
PRINT N'== Fin. Nada se modificó. Tiempo total: ' + CAST( DATEDIFF( ms, @AhoraSql, GETDATE() ) AS varchar(12) ) + N' ms';
SET CONTEXT_INFO 0x;
