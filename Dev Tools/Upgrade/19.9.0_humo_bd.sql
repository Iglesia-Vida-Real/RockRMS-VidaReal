/*
    19.9.0_humo_bd.sql — prueba de humo de la BD después de desplegar la 19.9.0 y las reservas de servicios
    especiales. SOLO LECTURA: no cambia nada (usa una variable de tabla para armar el resumen).

    Correr desde el servidor web:  .\Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_humo_bd.sql
    En desarrollo:                 sqlcmd -S . -d Rock19Test -E -I -f 65001 -i "Dev Tools\Upgrade\19.9.0_humo_bd.sql"
    Pareja HTTP: 19.9.0_humo.ps1. Sin GO a propósito (la variable @Desde vale para todo el archivo).

    Qué revisa (cada fila dice OK, REVISAR o INFO):
      1. Script de reservas (Dev Tools/Sql/QREVENT_SundayService_ReservasEspeciales.sql): columnas, índice único
         nuevo y su definición, índice viejo quitado, SP de confirmar con grupos, y que los datos estén de acuerdo.
      2. Migraciones: última del core y «Rock» en PluginMigration, contra la prueba local de la 19.9.0
         (docs/HANDOFF/upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md): core 202605122315282… con 774 filas (la 19.9.0 no
         trae migraciones del core); «Rock» 307 filas, la última 353 (11 hotfixes que se aplican solos al arrancar).
      3. Errores nuevos en ExceptionLog desde @Desde, agrupados, y los que nombran las reservas.
      4. Jobs que terminaron con error o aviso desde @Desde, y jobs de post-actualización que sigan pendientes.

    ÚNICO VALOR A EDITAR: @Desde = fecha y hora del despliegue (hora del servidor). NULL = últimas 24 horas.
*/
SET NOCOUNT ON;

DECLARE @Desde DATETIME = NULL;      -- p. ej. '2026-12-05 22:00'

SET @Desde = ISNULL( @Desde, DATEADD( HOUR, -24, GETDATE() ) );

DECLARE @CategoriaEspecial UNIQUEIDENTIFIER = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F';
DECLARE @R TABLE ( Orden INT IDENTITY(1,1), Revision NVARCHAR(90), Resultado VARCHAR(8), Detalle NVARCHAR(400) );
DECLARE @n INT, @txt NVARCHAR(400), @Def NVARCHAR(MAX);

PRINT N'19.9.0_humo_bd — BD ' + DB_NAME() + N' — ' + CONVERT( NVARCHAR(19), GETDATE(), 120 )
    + N' — errores y jobs desde ' + CONVERT( NVARCHAR(16), @Desde, 120 );

/* ---- 1. Script de reservas de servicios especiales --------------------------- */
PRINT N'';
PRINT N'== 1. Reservas de servicios especiales (QREVENT_SundayService_ReservasEspeciales.sql)';

IF OBJECT_ID( N'dbo.SundayServiceSlot', N'U' ) IS NULL OR OBJECT_ID( N'dbo.SundayServiceReservation', N'U' ) IS NULL
    INSERT INTO @R VALUES ( N'Tablas de QREVENT', 'REVISAR', N'No existen dbo.SundayServiceSlot / dbo.SundayServiceReservation en esta BD' );
ELSE
BEGIN
    INSERT INTO @R
    SELECT N'Columna SundayServiceSlot.AppVisibleFromDate',
        CASE WHEN MAX( t.name ) = 'date' THEN 'OK' ELSE 'REVISAR' END,
        ISNULL( N'tipo ' + MAX( t.name ), N'no existe: falta correr el script' )
    FROM ( SELECT 1 AS x ) u
    LEFT JOIN sys.columns c ON c.object_id = OBJECT_ID( N'dbo.SundayServiceSlot' ) AND c.name = N'AppVisibleFromDate'
    LEFT JOIN sys.types t ON t.user_type_id = c.user_type_id;

    INSERT INTO @R
    SELECT N'Columna SundayServiceReservation.SpecialDate',
        CASE WHEN MAX( t.name ) = 'date' THEN 'OK' ELSE 'REVISAR' END,
        ISNULL( N'tipo ' + MAX( t.name ), N'no existe: falta correr el script' )
    FROM ( SELECT 1 AS x ) u
    LEFT JOIN sys.columns c ON c.object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) AND c.name = N'SpecialDate'
    LEFT JOIN sys.types t ON t.user_type_id = c.user_type_id;

    -- Índice nuevo: único, filtrado por Status = 1, llaves (PersonAliasId, SpecialDate) en ese orden.
    SET @txt = NULL;
    SELECT @txt = N'único=' + CAST( i.is_unique AS NVARCHAR(1) ) + N'; filtro=' + ISNULL( i.filter_definition, N'(ninguno)' ) + N'; llaves='
        + STUFF( ( SELECT N',' + c.name
                   FROM sys.index_columns ic
                   INNER JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                   WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
                   ORDER BY ic.key_ordinal
                   FOR XML PATH( '' ) ), 1, 1, N'' )
    FROM sys.indexes i
    WHERE i.object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) AND i.name = N'UX_SundayServiceReservation_ActivePersonAliasGroup';

    INSERT INTO @R VALUES ( N'Índice único UX_SundayServiceReservation_ActivePersonAliasGroup',
        CASE WHEN @txt = N'único=1; filtro=([Status]=(1)); llaves=PersonAliasId,SpecialDate' THEN 'OK' ELSE 'REVISAR' END,
        ISNULL( @txt, N'no existe: falta correr el script' ) );

    INSERT INTO @R
    SELECT N'Índice viejo UX_SundayServiceReservation_ActivePersonAlias quitado',
        CASE WHEN COUNT(*) = 0 THEN 'OK' ELSE 'REVISAR' END,
        CASE WHEN COUNT(*) = 0 THEN N'ya no está' ELSE N'sigue ahí: con él no se puede tener la normal y una especial' END
    FROM sys.indexes
    WHERE object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) AND name = N'UX_SundayServiceReservation_ActivePersonAlias';

    -- SP de confirmar: la versión con grupos calcula @SpecialDate y solo cancela las activas del mismo grupo.
    SET @Def = OBJECT_DEFINITION( OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm' ) );
    INSERT INTO @R VALUES ( N'sp_SundayServiceReservationConfirm reemplaza solo dentro del grupo',
        CASE WHEN @Def LIKE N'%@SpecialDate%' AND @Def LIKE N'%r.SpecialDate = @SpecialDate%' THEN 'OK' ELSE 'REVISAR' END,
        CASE WHEN @Def IS NULL THEN N'el SP no existe'
             WHEN @Def LIKE N'%@SpecialDate%' AND @Def LIKE N'%r.SpecialDate = @SpecialDate%'
                THEN N'versión con grupos; modificado ' + CONVERT( NVARCHAR(16), ( SELECT modify_date FROM sys.procedures WHERE object_id = OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm' ) ), 120 )
             ELSE N'es la versión VIEJA (reemplaza todas las reservas): volver a correr el script. ¿Se corrió después PersonAlias_Step1, Hardening o StoredProcedures_DB?' END );

    INSERT INTO @R
    SELECT N'Los demás SPs de reservas existen',
        CASE WHEN COUNT(*) = 4 THEN 'OK' ELSE 'REVISAR' END,
        CAST( COUNT(*) AS NVARCHAR(10) ) + N' de 4 (HoldUpsert, ReservationCancel, CheckIn, CleanupExpiredHolds)'
    FROM sys.procedures
    WHERE name IN ( N'sp_SundayServiceHoldUpsert', N'sp_SundayServiceReservationCancel', N'sp_SundayServiceCheckIn', N'sp_SundayServiceCleanupExpiredHolds' );

    INSERT INTO @R
    SELECT N'Categoría «Servicios especiales (Reservas)»',
        'INFO',
        CASE WHEN COUNT(*) = 0 THEN N'todavía no existe (el bloque la crea con el primer servicio especial)'
             ELSE N'existe; horarios en ella: ' + CAST( ( SELECT COUNT(*) FROM dbo.[Schedule] sch INNER JOIN dbo.[Category] c2 ON c2.Id = sch.CategoryId WHERE c2.[Guid] = @CategoriaEspecial ) AS NVARCHAR(10) ) END
    FROM dbo.[Category] WHERE [Guid] = @CategoriaEspecial;

    -- Lo que sigue nombra las columnas nuevas: SQL dinámico, para que el archivo corra aunque falte el script.
    IF COL_LENGTH( N'dbo.SundayServiceReservation', N'SpecialDate' ) IS NOT NULL AND COL_LENGTH( N'dbo.SundayServiceSlot', N'AppVisibleFromDate' ) IS NOT NULL
    BEGIN
        DECLARE @EspSinFecha INT, @NormalConFecha INT, @ConFechaPropia INT, @Duplicadas INT;

        EXEC sp_executesql N'
            SELECT
                @a = ISNULL( SUM( CASE WHEN e.EsEspecial = 1 AND ( r.SpecialDate IS NULL OR r.SpecialDate <> s.OccurrenceDate ) THEN 1 ELSE 0 END ), 0 ),
                @b = ISNULL( SUM( CASE WHEN e.EsEspecial IS NULL AND r.SpecialDate IS NOT NULL THEN 1 ELSE 0 END ), 0 )
            FROM dbo.SundayServiceReservation r
            INNER JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId
            OUTER APPLY ( SELECT 1 AS EsEspecial FROM dbo.[Schedule] sch INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
                          WHERE sch.Id = s.ScheduleId AND cat.[Guid] = @g ) e;
            SELECT @c = COUNT(*) FROM dbo.SundayServiceSlot WHERE AppVisibleFromDate IS NOT NULL AND OccurrenceDate >= CAST( GETDATE() AS DATE );
            SELECT @d = COUNT(*) FROM ( SELECT r.PersonAliasId FROM dbo.SundayServiceReservation r WHERE r.Status = 1
                                        GROUP BY r.PersonAliasId, r.SpecialDate HAVING COUNT(*) > 1 ) x;',
            N'@g UNIQUEIDENTIFIER, @a INT OUTPUT, @b INT OUTPUT, @c INT OUTPUT, @d INT OUTPUT',
            @g = @CategoriaEspecial, @a = @EspSinFecha OUTPUT, @b = @NormalConFecha OUTPUT, @c = @ConFechaPropia OUTPUT, @d = @Duplicadas OUTPUT;

        INSERT INTO @R VALUES ( N'Reservas en cupos especiales con su fecha (SpecialDate)',
            CASE WHEN @EspSinFecha = 0 THEN 'OK' ELSE 'REVISAR' END,
            CAST( @EspSinFecha AS NVARCHAR(10) ) + N' sin su fecha' + CASE WHEN @EspSinFecha > 0 THEN N': volver a correr el script (las marca) y revisar que el SP sea el nuevo' ELSE N'' END );

        INSERT INTO @R VALUES ( N'Reservas en cupos normales sin fecha especial',
            CASE WHEN @NormalConFecha = 0 THEN 'OK' ELSE 'REVISAR' END,
            CAST( @NormalConFecha AS NVARCHAR(10) ) + N' con fecha' + CASE WHEN @NormalConFecha > 0 THEN N' (¿un horario salió de la categoría de especiales después de reservarse?)' ELSE N'' END );

        INSERT INTO @R VALUES ( N'Una sola reserva activa por alias y grupo',
            CASE WHEN @Duplicadas = 0 THEN 'OK' ELSE 'REVISAR' END,
            CAST( @Duplicadas AS NVARCHAR(10) ) + N' alias con más de una activa en el mismo grupo' );

        INSERT INTO @R VALUES ( N'Cupos futuros con «Aparece en la app desde» propio', 'INFO', CAST( @ConFechaPropia AS NVARCHAR(10) ) );
    END;

    -- Contadores de los cupos de hoy en adelante: ReservedCount debe ser la suma de reservas con Status 1 o 3.
    INSERT INTO @R
    SELECT N'Contador ReservedCount de los cupos de hoy en adelante',
        CASE WHEN SUM( CASE WHEN s.ReservedCount <> ISNULL( x.Reservado, 0 ) THEN 1 ELSE 0 END ) = 0 OR COUNT(*) = 0 THEN 'OK' ELSE 'REVISAR' END,
        CAST( ISNULL( SUM( CASE WHEN s.ReservedCount <> ISNULL( x.Reservado, 0 ) THEN 1 ELSE 0 END ), 0 ) AS NVARCHAR(10) ) + N' de ' + CAST( COUNT(*) AS NVARCHAR(10) ) + N' cupos no coinciden con sus reservas'
    FROM dbo.SundayServiceSlot s
    OUTER APPLY ( SELECT SUM( r.Quantity ) AS Reservado FROM dbo.SundayServiceReservation r WHERE r.SlotId = s.Id AND r.Status IN ( 1, 3 ) ) x
    WHERE s.OccurrenceDate >= CAST( GETDATE() AS DATE );
END;

SELECT Revision, Resultado, Detalle FROM @R ORDER BY Orden;

/* ---- 2. Migraciones ----------------------------------------------------------- */
PRINT N'';
PRINT N'== 2. Migraciones (esperado: core 202605122315282… con 774 filas; «Rock» 307 filas, la última 353)';

SELECT TOP ( 1 ) MigrationId AS UltimaMigracionCore, ( SELECT COUNT(*) FROM dbo.__MigrationHistory ) AS Filas,
    CASE WHEN MigrationId = '202605122315282_UpdateExistingToCoreAzureBlobStorageProvider' AND ( SELECT COUNT(*) FROM dbo.__MigrationHistory ) = 774
         THEN 'OK' ELSE 'REVISAR' END AS Resultado
FROM dbo.__MigrationHistory ORDER BY MigrationId DESC;

SELECT PluginAssemblyName AS Ensamblado, MAX( MigrationNumber ) AS Ultima, COUNT(*) AS Filas,
    CASE WHEN PluginAssemblyName <> 'Rock' THEN 'INFO: comparar con antes del despliegue'
         WHEN MAX( MigrationNumber ) = 353 AND COUNT(*) = 307 THEN 'OK'
         WHEN MAX( MigrationNumber ) < 353 OR COUNT(*) < 307 THEN 'REVISAR: faltan hotfixes (se aplican al arrancar el sitio; ver ExceptionLog)'
         ELSE 'REVISAR: hay más que en la prueba local (¿versión posterior a la 19.9.0?)' END AS Resultado
FROM dbo.PluginMigration
GROUP BY PluginAssemblyName
ORDER BY CASE WHEN PluginAssemblyName = 'Rock' THEN 0 ELSE 1 END, PluginAssemblyName;

IF NOT EXISTS ( SELECT 1 FROM dbo.PluginMigration WHERE PluginAssemblyName = 'Rock' )
    PRINT N'REVISAR: PluginMigration no tiene ninguna fila de «Rock».';

/* ---- 3. Errores nuevos ---------------------------------------------------------- */
PRINT N'';
PRINT N'== 3. ExceptionLog desde ' + CONVERT( NVARCHAR(16), @Desde, 120 )
    + N' (ruido conocido: AIAgentSessionAnchor al arrancar, .ascx inexistentes, OpenID, webhook de SendGrid)';

-- «De reservas» = nombra los SPs o los bloques de QREVENT; no cuenta el ruido de los .ascx viejos que ya no existen.
SELECT COUNT(*) AS ErroresNuevos, MIN( CreatedDateTime ) AS Primero, MAX( CreatedDateTime ) AS Ultimo,
    ISNULL( SUM( CASE WHEN ( Description LIKE '%SundayService%' OR StackTrace LIKE '%SundayService%' OR StackTrace LIKE '%Rock.Blocks.QREVENT%' )
                       AND ISNULL( Description, '' ) NOT LIKE '%.ascx%' THEN 1 ELSE 0 END ), 0 ) AS DeReservas,
    CASE WHEN ISNULL( SUM( CASE WHEN ( Description LIKE '%SundayService%' OR StackTrace LIKE '%SundayService%' OR StackTrace LIKE '%Rock.Blocks.QREVENT%' )
                                 AND ISNULL( Description, '' ) NOT LIKE '%.ascx%' THEN 1 ELSE 0 END ), 0 ) > 0 THEN 'REVISAR: hay errores de reservas (detalle abajo)'
         ELSE 'INFO: comparar la lista con el ruido conocido' END AS Resultado
FROM dbo.ExceptionLog
WHERE CreatedDateTime >= @Desde;

-- La descripción se corta a 150 caracteres y, si trae un correo, se corta ahí (la salida no debe llevar datos personales).
SELECT TOP ( 30 ) COUNT(*) AS Veces, MAX( e.CreatedDateTime ) AS Ultima, LEFT( e.ExceptionType, 50 ) AS Tipo, c.Descripcion
FROM dbo.ExceptionLog e
CROSS APPLY ( SELECT LEFT( REPLACE( REPLACE( ISNULL( e.Description, '' ), CHAR(13), ' ' ), CHAR(10), ' ' ), 150 ) AS d ) a
CROSS APPLY ( SELECT CASE WHEN a.d LIKE '%[A-Za-z0-9]@[A-Za-z0-9]%'
                          THEN LEFT( a.d, CHARINDEX( '@', a.d ) - CHARINDEX( ' ', REVERSE( LEFT( a.d, CHARINDEX( '@', a.d ) - 1 ) ) + ' ' ) ) + ' <correo oculto>...'
                          ELSE a.d END AS Descripcion ) c
WHERE e.CreatedDateTime >= @Desde
GROUP BY LEFT( e.ExceptionType, 50 ), c.Descripcion
ORDER BY 1 DESC, 2 DESC;

PRINT N'-- Errores que nombran las reservas (SundayService / Rock.Blocks.QREVENT); sin filas = ninguno';
SELECT TOP ( 10 ) e.Id, e.CreatedDateTime, e.PageId, LEFT( e.ExceptionType, 40 ) AS Tipo, c.Descripcion
FROM dbo.ExceptionLog e
CROSS APPLY ( SELECT LEFT( REPLACE( REPLACE( ISNULL( e.Description, '' ), CHAR(13), ' ' ), CHAR(10), ' ' ), 200 ) AS d ) a
CROSS APPLY ( SELECT CASE WHEN a.d LIKE '%[A-Za-z0-9]@[A-Za-z0-9]%'
                          THEN LEFT( a.d, CHARINDEX( '@', a.d ) - CHARINDEX( ' ', REVERSE( LEFT( a.d, CHARINDEX( '@', a.d ) - 1 ) ) + ' ' ) ) + ' <correo oculto>...'
                          ELSE a.d END AS Descripcion ) c
WHERE e.CreatedDateTime >= @Desde
    AND ( e.Description LIKE '%SundayService%' OR e.StackTrace LIKE '%SundayService%' OR e.StackTrace LIKE '%Rock.Blocks.QREVENT%' )
    AND ISNULL( e.Description, '' ) NOT LIKE '%.ascx%'
ORDER BY e.Id DESC;

/* ---- 4. Jobs -------------------------------------------------------------------- */
PRINT N'';
PRINT N'== 4. Jobs: resumen, y los que terminaron con error o aviso desde ' + CONVERT( NVARCHAR(16), @Desde, 120 );

SELECT
    SUM( CASE WHEN IsActive = 1 THEN 1 ELSE 0 END ) AS Activos,
    SUM( CASE WHEN IsActive = 1 AND LastRunDateTime >= @Desde THEN 1 ELSE 0 END ) AS ActivosQueCorrieron,
    SUM( CASE WHEN LastRunDateTime >= @Desde AND LastStatus = 'Exception' THEN 1 ELSE 0 END ) AS ConError,
    SUM( CASE WHEN LastRunDateTime >= @Desde AND LastStatus = 'Warning' THEN 1 ELSE 0 END ) AS ConAviso,
    CASE WHEN SUM( CASE WHEN LastRunDateTime >= @Desde AND LastStatus = 'Exception' THEN 1 ELSE 0 END ) > 0 THEN 'REVISAR'
         WHEN SUM( CASE WHEN IsActive = 1 THEN 1 ELSE 0 END ) = 0 THEN 'INFO: ningún job activo (normal en una BD de desarrollo aislada)'
         ELSE 'OK' END AS Resultado
FROM dbo.ServiceJob;

SELECT Id, LEFT( [Name], 60 ) AS Job, IsActive AS Activo, LastStatus AS Estado, LastRunDateTime AS UltimaCorrida, LastSuccessfulRunDateTime AS UltimaBuena,
    LEFT( REPLACE( REPLACE( ISNULL( LastStatusMessage, '' ), CHAR(13), ' ' ), CHAR(10), ' ' ), 160 ) AS Mensaje
FROM dbo.ServiceJob
WHERE LastRunDateTime >= @Desde AND LastStatus IN ( 'Exception', 'Warning' )
ORDER BY CASE WHEN LastStatus = 'Exception' THEN 0 ELSE 1 END, LastRunDateTime DESC;

PRINT N'-- Jobs de post-actualización pendientes (al terminar bien se borran solos); sin filas = ninguno';
SELECT Id, LEFT( [Name], 90 ) AS Job, REPLACE( Class, 'Rock.Jobs.', '' ) AS Clase, IsActive AS Activo, ISNULL( LastStatus, '' ) AS Estado, LastRunDateTime AS UltimaCorrida
FROM dbo.ServiceJob
WHERE Class LIKE 'Rock.Jobs.PostV%' OR Class LIKE 'Rock.Jobs.PostUpdate%' OR [Name] LIKE 'Rock Update Helper%'
ORDER BY Id;

PRINT N'';
-- (Esta frase no lleva la palabra de alerta a propósito: Invoke-SqlDesdeWeb cuenta cada aparición y el 2026-12-07
-- reportaba «líneas REVISAR: 1» con todo en verde.)
PRINT N'Fin. Toda fila que no diga OK o INFO se mira antes de dar por bueno el despliegue.';
