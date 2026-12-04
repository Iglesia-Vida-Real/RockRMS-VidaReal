/*
    19.9.0_respaldo_bd.sql — respaldo COPY_ONLY de la BD de Rock antes de la actualización 19.8.1 -> 19.9.0
    (PLAN_ACTUALIZACION_19.9.0.md, paso C3). Misma lógica que 19.8.1_respaldo_bd.sql (probada en la ventana del
    2026-11-27: 52 s, 1.8 GB comprimido); solo cambia el nombre del archivo.

    Se corre DESDE EL SERVIDOR WEB con Invoke-SqlDesdeWeb.ps1 (conexión del sitio, conectada a Rock18):
        powershell -NoProfile -ExecutionPolicy Bypass -File .\Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_respaldo_bd.sql

    - Escribe en la carpeta de respaldos por defecto del servidor SQL: <InstanceDefaultBackupPath>\Rock18_antes_19.9.0.bak
      (WITH INIT, FORMAT: si ya existe ese archivo, por ejemplo de un ensayo, se REEMPLAZA; así no se acumulan).
      No toca Rock18_antes_19.8.1.bak.
    - COPY_ONLY: no altera la cadena de respaldos automáticos que ya existe.
    - CHECKSUM: SQL valida cada página al escribir. Luego intenta RESTORE VERIFYONLY (puede negarse por permisos: la
      cuenta del sitio no tiene CREATE DATABASE; en ese caso la prueba es el CHECKSUM + el registro en msdb).
    - Al final dice OK solo si msdb registra un respaldo de esta corrida (no uno viejo del mismo archivo), y muestra
      el estado que luego verifica la reversa (19.9.0_reversa_restaurar_bd.sql).
    No modifica la BD.

    Responsable: Fredy Ramirez.
*/
SET NOCOUNT ON;
DECLARE @bd sysname = DB_NAME();
IF @bd <> N'Rock18'
BEGIN
    RAISERROR(N'Este script respalda Rock18 y la conexión está en %s. No se hizo nada.', 16, 1, @bd);
    RETURN;
END;

-- [2026-12-04, revisión P7] Candado: solo se respalda la BD de ANTES de la actualización. Si alguien lo vuelve a
-- correr después de C8/C10 (flecha arriba en la consola, «por si acaso»), con INIT reemplazaría el único respaldo bueno
-- y la reversa restauraría el estado ya actualizado diciendo OK. Estado de antes (A5, 2026-12-04): última migración core
-- 202605122315282_UpdateExistingToCoreAzureBlobStorageProvider, 296 migraciones de plugin «Rock», sin SpecialDate.
DECLARE @MaxPluginRock int = 296;
DECLARE @UltimaCoreAntes nvarchar(150) = N'202605122315282_UpdateExistingToCoreAzureBlobStorageProvider';
DECLARE @ultimaCore nvarchar(150) = (SELECT TOP 1 MigrationId FROM dbo.__MigrationHistory ORDER BY MigrationId DESC);
DECLARE @pluginRock int = (SELECT COUNT(*) FROM dbo.PluginMigration WHERE PluginAssemblyName = 'Rock');
IF COL_LENGTH( 'dbo.SundayServiceReservation', 'SpecialDate' ) IS NOT NULL OR @pluginRock > @MaxPluginRock OR @ultimaCore > @UltimaCoreAntes
BEGIN
    RAISERROR(N'La BD ya no está como antes de la 19.9.0 (migración core %s, %d de plugin «Rock», o ya tiene el script de reservas). Respaldarla ahora reemplazaría el respaldo bueno de antes. No se hizo nada.', 16, 1, @ultimaCore, @pluginRock);
    RETURN;
END;
PRINT N'Candado de estado: OK (la BD sigue como antes de la 19.9.0).';

DECLARE @dir nvarchar(260) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS nvarchar(260));
DECLARE @archivo nvarchar(400) = @dir + N'\' + @bd + N'_antes_19.9.0.bak';
DECLARE @inicio datetime = GETDATE();
DECLARE @ok bit = 0;
PRINT N'== Respaldo de ' + @bd + N' en ' + @archivo + N' (inicio ' + CONVERT(nvarchar(19), @inicio, 120) + N')';

BEGIN TRY
    BACKUP DATABASE @bd TO DISK = @archivo WITH COPY_ONLY, INIT, FORMAT, CHECKSUM, COMPRESSION, STATS = 10;
    SET @ok = 1;
END TRY
BEGIN CATCH
    PRINT N'FALLÓ EL RESPALDO: ' + ERROR_MESSAGE();
END CATCH;

IF @ok = 1
BEGIN
    PRINT N'== Verificación del archivo (RESTORE VERIFYONLY)';
    BEGIN TRY
        RESTORE VERIFYONLY FROM DISK = @archivo WITH CHECKSUM;
        PRINT N'VERIFYONLY: el archivo es válido.';
    END TRY
    BEGIN CATCH
        PRINT N'VERIFYONLY no se pudo correr (' + ERROR_MESSAGE() + N'). Se toma como prueba el CHECKSUM del respaldo y msdb.';
    END CATCH;
END;

PRINT N'== Estado respaldado (la reversa lo vuelve a mostrar para comparar)';
SELECT
    (SELECT TOP 1 MigrationId FROM dbo.__MigrationHistory ORDER BY MigrationId DESC) AS UltimaMigracionCore,
    (SELECT COUNT(*) FROM dbo.PluginMigration WHERE PluginAssemblyName = 'Rock') AS PluginMigracionesRock,
    CASE WHEN COL_LENGTH( 'dbo.SundayServiceReservation', 'SpecialDate' ) IS NULL THEN 'no' ELSE 'sí' END AS ScriptReservasEspeciales;

PRINT N'== Resultado';
SELECT TOP 1 bs.backup_start_date AS Inicio, bs.backup_finish_date AS Termino,
       DATEDIFF(second, bs.backup_start_date, bs.backup_finish_date) AS Segundos,
       CAST(bs.backup_size / 1048576 AS bigint) AS MB, CAST(bs.compressed_backup_size / 1048576 AS bigint) AS MB_comprimido,
       bs.has_backup_checksums AS ConChecksum, bs.is_damaged AS Danado, bmf.physical_device_name AS Archivo,
       CASE WHEN @ok = 1 AND bs.backup_start_date >= DATEADD(second, -5, @inicio) AND bs.has_backup_checksums = 1 AND bs.is_damaged = 0
            THEN 'OK: respaldo de esta corrida, con checksum'
            ELSE 'REVISAR: no hay un respaldo válido de esta corrida. NO seguir con la ventana.' END AS Resultado
FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
WHERE bs.database_name = @bd AND bs.is_copy_only = 1 AND bmf.physical_device_name = @archivo
ORDER BY bs.backup_finish_date DESC;
IF @ok = 0 SELECT 'REVISAR: el respaldo falló (ver el mensaje de arriba). NO seguir con la ventana.' AS Resultado;
