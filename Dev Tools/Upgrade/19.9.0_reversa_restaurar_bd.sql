/*
    19.9.0_reversa_restaurar_bd.sql — REVERSA TOTAL: restaura Rock18 desde el respaldo del paso C3 de la 19.9.0
    (PLAN_ACTUALIZACION_19.9.0.md, paso E3). Misma lógica que 19.8.1_reversa_restaurar_bd.sql.

    ¡SOBRESCRIBE LA BD DE PRODUCCIÓN! Último recurso: solo si la reversa parcial (E1/E2 del plan) no alcanza, con el
    sitio detenido y por decisión de Fredy Ramirez. Todo lo guardado en Rock desde el respaldo se pierde.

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

DECLARE @bd sysname = N'Rock18';
DECLARE @dir nvarchar(260) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS nvarchar(260));
DECLARE @archivo nvarchar(400) = @dir + N'\' + @bd + N'_antes_19.9.0.bak';
DECLARE @inicio datetime = GETDATE();
DECLARE @ok bit = 0;

-- El respaldo a restaurar debe ser el de C3 (COPY_ONLY, con checksum) y debe existir en msdb.
IF NOT EXISTS ( SELECT 1 FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
                WHERE bs.database_name = @bd AND bs.is_copy_only = 1 AND bs.has_backup_checksums = 1 AND bmf.physical_device_name = @archivo )
BEGIN
    RAISERROR(N'No hay en msdb un respaldo COPY_ONLY con checksum en %s. No se hizo nada.', 16, 1, @archivo);
    RETURN;
END;

SELECT TOP 1 bs.backup_finish_date AS RespaldoDe, CAST(bs.backup_size / 1048576 AS bigint) AS MB, bmf.physical_device_name AS Archivo
FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
WHERE bs.database_name = @bd AND bs.is_copy_only = 1 AND bmf.physical_device_name = @archivo
ORDER BY bs.backup_finish_date DESC;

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
