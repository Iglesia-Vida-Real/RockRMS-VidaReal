/*
    19.9.0_reversa_restaurar_bd.sql — REVERSA TOTAL: restaura Rock18 desde el respaldo del paso C3 de la 19.9.0
    (PLAN_ACTUALIZACION_19.9.0.md, fase E, paso E2.2). Misma lógica que 19.8.1_reversa_restaurar_bd.sql, más el
    candado de antigüedad (2026-12-04).

    ¡SOBRESCRIBE LA BD DE PRODUCCIÓN! Último recurso: solo si la reversa parcial de reservas (E1 del plan) no alcanza,
    con el sitio detenido y por decisión de Fredy Ramirez. Todo lo guardado en Rock desde el respaldo se pierde.

    Candado de antigüedad: el ensayo A5 (días antes) y el respaldo C3 (en la ventana) escriben el MISMO archivo. Si C3
    no corrió o falló, el respaldo más reciente registrado sería el del ensayo y restaurarlo perdería días de datos.
    Por eso se niega si el respaldo más reciente de ese archivo tiene más de @MaxHoras horas (8 por omisión: la ventana
    y la verificación caben de sobra). Para restaurar A PROPÓSITO un respaldo más viejo, Fredy sube @MaxHoras en este
    archivo sabiendo que se pierde todo lo guardado desde la fecha que el mensaje muestra.

    Se corre DESDE EL SERVIDOR WEB con Invoke-SqlDesdeWeb.ps1 y -BaseMaster (la conexión del sitio, pero en master):
        powershell -NoProfile -ExecutionPolicy Bypass -File .\Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_reversa_restaurar_bd.sql -BaseMaster

    La cuenta del sitio es dueña (dbo) de Rock18: eso alcanza para RESTORE sobre la BD existente (probado el
    2026-11-25 en local con una cuenta con los mismos permisos).
*/
SET NOCOUNT ON;
DECLARE @conectada sysname = DB_NAME();
IF @conectada <> N'master'
BEGIN
    RAISERROR(N'Correr con -BaseMaster (la conexión está en %s). No se hizo nada.', 16, 1, @conectada);
    RETURN;
END;

DECLARE @MaxHoras int = 8;  -- antigüedad máxima del respaldo a restaurar (ver el encabezado antes de cambiarlo)

DECLARE @bd sysname = N'Rock18';
DECLARE @dir nvarchar(260) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS nvarchar(260));
DECLARE @archivo nvarchar(400) = @dir + N'\' + @bd + N'_antes_19.9.0.bak';
DECLARE @inicio datetime = GETDATE();
DECLARE @ok bit = 0;

PRINT N'== Respaldos registrados en msdb para ' + @archivo + N' (el más reciente debe ser el de C3 de esta ventana)';
SELECT bs.backup_start_date AS Inicio, bs.backup_finish_date AS Termino, CAST(bs.backup_size / 1048576 AS bigint) AS MB,
       bs.is_copy_only AS CopyOnly, bs.has_backup_checksums AS ConChecksum, bs.is_damaged AS Danado,
       DATEDIFF(minute, bs.backup_finish_date, @inicio) / 60 AS HorasAtras
FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
WHERE bs.database_name = @bd AND bmf.physical_device_name = @archivo
ORDER BY bs.backup_finish_date DESC;

-- El más reciente de ese archivo (el último BACKUP ... WITH INIT lo reemplazó) debe ser COPY_ONLY, con checksum,
-- sin daño y de las últimas @MaxHoras horas.
DECLARE @termino datetime, @copyOnly bit, @checksum bit, @danado bit;
SELECT TOP 1 @termino = bs.backup_finish_date, @copyOnly = bs.is_copy_only, @checksum = bs.has_backup_checksums, @danado = bs.is_damaged
FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
WHERE bs.database_name = @bd AND bmf.physical_device_name = @archivo
ORDER BY bs.backup_finish_date DESC;

IF @termino IS NULL OR @copyOnly = 0 OR @checksum = 0 OR @danado = 1
BEGIN
    RAISERROR(N'El respaldo más reciente de %s no está en msdb o no es COPY_ONLY, con checksum y sin daño. No se hizo nada.', 16, 1, @archivo);
    RETURN;
END;

IF DATEDIFF(minute, @termino, @inicio) > @MaxHoras * 60
BEGIN
    DECLARE @terminoTxt nvarchar(19) = CONVERT(nvarchar(19), @termino, 120);
    DECLARE @horas int = DATEDIFF(minute, @termino, @inicio) / 60;
    RAISERROR(N'El respaldo más reciente es del %s (hace %d h; el máximo es %d h). Puede ser el del ensayo A5 y no el de C3: restaurarlo perdería todo lo guardado desde esa fecha. No se hizo nada. Revisar que C3 haya dado OK; para restaurarlo A PROPÓSITO, subir @MaxHoras en este archivo.', 16, 1, @terminoTxt, @horas, @MaxHoras);
    RETURN;
END;

PRINT N'Candado de antigüedad: OK (respaldo terminado el ' + CONVERT(nvarchar(19), @termino, 120) + N').';

PRINT N'== Restaurando ' + @bd + N' desde ' + @archivo + N' (' + CONVERT(nvarchar(19), @inicio, 120) + N')';
BEGIN TRY
    ALTER DATABASE [Rock18] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    RESTORE DATABASE [Rock18] FROM DISK = @archivo WITH REPLACE, CHECKSUM, STATS = 10;
    SET @ok = 1;
END TRY
BEGIN CATCH
    PRINT N'FALLÓ LA RESTAURACIÓN: ' + ERROR_MESSAGE();
END CATCH;

-- Siempre dejar la BD abierta a todos, haya salido bien o no.
BEGIN TRY ALTER DATABASE [Rock18] SET MULTI_USER; END TRY BEGIN CATCH PRINT N'MULTI_USER: ' + ERROR_MESSAGE(); END CATCH;

-- Mismas columnas que «Estado respaldado» de 19.9.0_respaldo_bd.sql: deben coincidir.
SELECT d.name AS BD, d.state_desc AS Estado, d.user_access_desc AS Acceso,
       (SELECT TOP 1 MigrationId FROM [Rock18].dbo.__MigrationHistory ORDER BY MigrationId DESC) AS UltimaMigracionCore,
       (SELECT COUNT(*) FROM [Rock18].dbo.PluginMigration WHERE PluginAssemblyName = 'Rock') AS PluginMigracionesRock,
       CASE WHEN COL_LENGTH( 'Rock18.dbo.SundayServiceReservation', 'SpecialDate' ) IS NULL THEN 'no' ELSE 'sí' END AS ScriptReservasEspeciales,
       CASE WHEN @ok = 1 AND d.state_desc = 'ONLINE' AND d.user_access_desc = 'MULTI_USER'
                 AND EXISTS ( SELECT 1 FROM msdb.dbo.restorehistory rh WHERE rh.destination_database_name = @bd AND rh.restore_date >= DATEADD(second, -5, @inicio) )
            THEN 'OK: Rock18 restaurada desde el respaldo de antes de la 19.9.0 (comparar con «Estado respaldado»)'
            ELSE 'REVISAR: la restauración no quedó bien (ver mensajes)' END AS Resultado
FROM sys.databases d WHERE d.name = @bd;
