/*
    19.9.0_preflight_bd_prod.sql — revisión de la BD de producción ANTES de la actualización 19.8.1 -> 19.9.0 y del
    script de reservas especiales (PLAN_ACTUALIZACION_19.9.0.md, pasos A2 y R2).

    SOLO LECTURA: no cambia nada (solo SELECT sobre la BD, sys.* y msdb). Se puede correr con el sitio arriba.
    En prod (sin acceso a la VM SQL), desde el servidor web:
        powershell -NoProfile -ExecutionPolicy Bypass -File .\Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_preflight_bd_prod.sql
    No incluye datos de personas: solo versiones, tamaños, conteos y nombres de migraciones.

    Cada bloque dice qué valor se espera. Si algo marca «REVISAR», no seguir hasta entenderlo.
    Valores esperados: copia de prod probada (BD local Rock19Test) en 19.8.1, antes de que corriera la 19.9.0
    (tomados el 2026-12-03). La 19.9.0 no trae migraciones del core: solo 11 hotfixes del plugin «Rock».
*/
SET NOCOUNT ON;

PRINT '== 1. Servidor SQL (la 19 exige SQL Server 2016 o más nuevo)';
SELECT CAST(SERVERPROPERTY('ProductVersion') AS varchar(20)) AS VersionProducto,
       CAST(SERVERPROPERTY('Edition') AS varchar(60)) AS Edicion,
       CASE WHEN CAST(PARSENAME(CAST(SERVERPROPERTY('ProductVersion') AS varchar(20)), 4) AS int) >= 13
            THEN 'OK' ELSE 'REVISAR: menor que SQL Server 2016' END AS Resultado;

PRINT '== 2. Base de datos (compatibilidad >= 130, en línea, lectura y escritura)';
SELECT d.name AS BD, d.compatibility_level AS NivelCompat, d.recovery_model_desc AS Recuperacion,
       d.state_desc AS Estado, d.is_read_only AS SoloLectura,
       CASE WHEN d.compatibility_level >= 130 AND d.state_desc = 'ONLINE' AND d.is_read_only = 0
            THEN 'OK' ELSE 'REVISAR' END AS Resultado
FROM sys.databases d WHERE d.name = DB_NAME();

PRINT '== 3. Tamaño de la BD (referencia 27-nov: ~7.9 GB de datos; el respaldo comprimido fue de ~1.8 GB)';
SELECT type_desc AS Tipo, name AS ArchivoLogico,
       CAST(size * 8 / 1024 AS int) AS MB, CAST(FILEPROPERTY(name, 'SpaceUsed') * 8 / 1024 AS int) AS MB_usados
FROM sys.database_files;

PRINT '== 4. Espacio libre en los discos de la BD (el .bak COPY_ONLY + crecimiento del log)';
-- Necesita VIEW SERVER PERFORMANCE STATE; la cuenta del sitio en prod no lo tiene (A3, 2026-12-04): se avisa en vez
-- de dejar 2 errores SQL. El espacio lo confirma el ensayo del respaldo (A5).
BEGIN TRY
    SELECT DISTINCT vs.volume_mount_point AS Disco,
           CAST(vs.total_bytes / 1048576 AS bigint) AS MB_total,
           CAST(vs.available_bytes / 1048576 AS bigint) AS MB_libres,
           CASE WHEN vs.available_bytes / 1048576 > 3 * (SELECT SUM(size) * 8 / 1024 FROM sys.database_files)
                THEN 'OK' ELSE 'REVISAR: poco espacio para .bak + crecimiento del log' END AS Resultado
    FROM sys.database_files f CROSS APPLY sys.dm_os_volume_stats(DB_ID(), f.file_id) vs;
END TRY
BEGIN CATCH
    PRINT 'Sin permiso para ver el disco del servidor SQL (' + ERROR_MESSAGE() + '). No es un fallo: lo confirma el ensayo del respaldo (A5).';
END CATCH;

PRINT '== 5. Últimos respaldos registrados en msdb (debe aparecer el automático diario y, tras el ensayo, el de antes_19.9.0)';
SELECT TOP 6 bs.type AS Tipo /* D=completo, I=diferencial, L=log */, bs.is_copy_only AS CopyOnly,
       bs.backup_finish_date AS Termino, CAST(bs.backup_size / 1048576 AS bigint) AS MB,
       bmf.physical_device_name AS Archivo
FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
WHERE bs.database_name = DB_NAME() ORDER BY bs.backup_finish_date DESC;

PRINT '== 6. Migraciones del core (esperado en 19.8.1: última 202605122315282_UpdateExistingToCoreAzureBlobStorageProvider, 774 filas)';
SELECT (SELECT TOP 1 MigrationId FROM dbo.__MigrationHistory ORDER BY MigrationId DESC) AS UltimaMigracion,
       (SELECT COUNT(*) FROM dbo.__MigrationHistory) AS Total,
       CASE WHEN (SELECT TOP 1 MigrationId FROM dbo.__MigrationHistory ORDER BY MigrationId DESC) = '202605122315282_UpdateExistingToCoreAzureBlobStorageProvider'
                 AND (SELECT COUNT(*) FROM dbo.__MigrationHistory) = 774
            THEN 'OK (igual que la copia probada)' ELSE 'REVISAR: prod no está donde la copia probada' END AS Resultado;

PRINT '== 7. Migraciones de plugins (esperado = columnas Esperado; la 19.9.0 lleva «Rock» de 296 filas / última 338 a 307 / 353)';
WITH Esperado AS (
    SELECT * FROM (VALUES
        ('apollosproject.ApollosPlugin', 2, 2), ('com.bemaservices.MailChimp', 4, 4),
        ('com.bemaservices.WorkflowExtensions', 3, 3), ('com.blueboxmoon.AcmeCertificate', 6, 6),
        ('com.blueboxmoon.DataToolkit', 8, 8), ('com.minecartstudio.MinePass.Client', 3, 3),
        ('com.vidareal.DupDetect', 5, 5), ('com.vidareal.Events', 25, 9), ('com.vidareal.Qr', 7, 7),
        ('com.vidareal.Translator', 4, 4), ('com.vidareal.Wallet', 16, 16), ('Rock', 338, 296),
        ('Rock.Checkr', 11, 11), ('Rock.StatementGenerator', 3, 3),
        ('rocks.pillars.ServiceReservation', 6, 6), ('tech.triumph.MinistryPass.Client', 3, 3)
    ) v (Ensamblado, UltimoNumero, Filas)
)
SELECT COALESCE(e.Ensamblado, m.PluginAssemblyName) AS Ensamblado,
       e.UltimoNumero AS EsperadoUltimo, m.UltimoNumero AS ProdUltimo, e.Filas AS EsperadoFilas, m.Filas AS ProdFilas,
       CASE WHEN e.UltimoNumero = m.UltimoNumero AND e.Filas = m.Filas THEN 'OK'
            WHEN e.Ensamblado IS NULL THEN 'REVISAR: plugin que no estaba en la copia probada'
            WHEN m.PluginAssemblyName IS NULL THEN 'REVISAR: falta en prod'
            ELSE 'REVISAR: distinto de la copia probada' END AS Resultado
FROM Esperado e
FULL JOIN (SELECT PluginAssemblyName, MAX(MigrationNumber) AS UltimoNumero, COUNT(*) AS Filas
           FROM dbo.PluginMigration GROUP BY PluginAssemblyName) m ON m.PluginAssemblyName = e.Ensamblado
ORDER BY 1;

PRINT '== 8. Reservas dominicales: scripts aplicados (esperado: SlotSettings SÍ desde el 27-nov; ReservasEspeciales TODAVÍA NO)';
SELECT CASE WHEN COL_LENGTH('dbo.SundayServiceSlot', 'CheckInOpensMinutesBefore') IS NOT NULL
                 AND COL_LENGTH('dbo.SundayServiceSlot', 'CheckInClosesMinutesAfter') IS NOT NULL
                 AND COL_LENGTH('dbo.SundayServiceSlot', 'ShowInApp') IS NOT NULL THEN 'sí' ELSE 'no' END AS SlotSettings,
       CASE WHEN COL_LENGTH('dbo.SundayServiceReservation', 'SpecialDate') IS NULL THEN 'no' ELSE 'sí' END AS ReservasEspeciales,
       CASE WHEN EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UX_SundayServiceReservation_ActivePersonAlias') THEN 'sí' ELSE 'no' END AS IndiceViejo,
       CASE WHEN COL_LENGTH('dbo.SundayServiceSlot', 'ShowInApp') IS NOT NULL
                 AND COL_LENGTH('dbo.SundayServiceReservation', 'SpecialDate') IS NULL
                 AND EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UX_SundayServiceReservation_ActivePersonAlias')
            THEN 'OK (estado esperado antes del paso C8)' ELSE 'REVISAR' END AS Resultado;

PRINT '== 9. Reservas: datos consistentes (esperado 0 en las tres; el script de reservas especiales no las cambia)';
SELECT
    (SELECT COUNT(*) FROM dbo.SundayServiceSlot s
     WHERE s.ReservedCount <> ISNULL((SELECT SUM(r.Quantity) FROM dbo.SundayServiceReservation r
                                      WHERE r.SlotId = s.Id AND r.Status IN (1, 3)), 0)) AS CuposConContadorDistinto,
    (SELECT COUNT(*) FROM (SELECT r.PersonAliasId FROM dbo.SundayServiceReservation r WHERE r.Status = 1
                           GROUP BY r.PersonAliasId HAVING COUNT(*) > 1) x) AS AliasConDosActivas,
    (SELECT COUNT(*) FROM dbo.SundayServiceHold h WHERE h.ExpiresDateTime < DATEADD(hour, -1, GETDATE())) AS HoldsVencidosHaceMasDe1h,
    (SELECT COUNT(*) FROM dbo.SundayServiceReservation r WHERE r.Status = 1) AS ReservasActivas_soloInfo;

PRINT '== 10. Bloque de prueba que se retira en la ventana (TestCybersource.ascx, páginas 850/851; no compila desde la 19)';
SELECT b.Id AS BlockId, b.PageId, bt.Path
FROM dbo.Block b JOIN dbo.BlockType bt ON bt.Id = b.BlockTypeId
WHERE bt.Path LIKE '%TestCybersource%';

PRINT '== 11. Actividad en este momento (el día de la ventana debe estar en 0 o casi)';
-- Sin VIEW SERVER STATE la cuenta solo ve su propia sesión: este número siempre da 0 en prod y NO prueba que no haya
-- otras conexiones (revisión P7, 2026-12-04). Se deja como referencia; lo que vale es el sitio detenido.
SELECT COUNT(*) AS SesionesVisibles_NoConfiable FROM sys.dm_exec_sessions WHERE database_id = DB_ID() AND session_id <> @@SPID;
SELECT COUNT(*) AS CheckInsAbiertosHoy FROM dbo.Attendance
WHERE StartDateTime >= CAST(GETDATE() AS date) AND EndDateTime IS NULL AND DidAttend = 1;
SELECT COUNT(*) AS HoldsVigentes FROM dbo.SundayServiceHold WHERE ExpiresDateTime > GETDATE();

PRINT '== 12b. Lo único que la 19.9.0 BORRA: el hotfix 341 (corrección de seguridad de Spark) quita las reglas «All Users» con que Rock sembró la API de Tags/TaggedItems';
-- Solo las que siguen exactamente como Rock las sembró (Guid + valores); las que un administrador cambió o agregó se
-- quedan. Nada del código propio usa esa API (revisado 2026-12-03). En la copia de prod del 5-nov (Rock18 local) eran 3.
-- Esperado en prod: 3 (o 0 si alguien ya las quitó). Quedan en el respaldo de C3 por si hubiera que volver.
SELECT COUNT(*) AS ReglasQueBorraria341,
       CASE WHEN COUNT(*) <= 3 THEN 'OK: anotar el número; el hotfix 341 borrará esas reglas de Rock (esperado)'
            ELSE 'REVISAR: más reglas de las que sembró Rock' END AS Resultado
FROM dbo.Auth
WHERE [Guid] IN ( '9D921716-A946-4DEF-9EF9-40A5CD3FFAA4', 'A9576D72-A98B-42AE-8A04-DEDCEEEF0671', '6212376F-B47B-46E1-B5DC-47B317BEC5F5' )
    AND AllowOrDeny = 'A' AND SpecialRole = 1;

PRINT '== 12. Permisos de la cuenta con que se corre (la ventana necesita RESPALDAR la BD y, si algo falla, RESTAURARLA)';
-- RESTORE sobre una BD existente: sysadmin, dbcreator o el dueño (dbo) de la BD. BACKUP: db_owner o db_backupoperator.
SELECT IS_SRVROLEMEMBER('sysadmin') AS EsSysadmin, IS_SRVROLEMEMBER('dbcreator') AS EsDbcreator,
       IS_MEMBER('db_owner') AS EsDbOwner,
       CASE WHEN SUSER_SID() = (SELECT owner_sid FROM sys.databases WHERE name = DB_NAME()) THEN 1 ELSE 0 END AS EsDuenoBD,
       HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'BACKUP DATABASE') AS PuedeRespaldar,
       CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS nvarchar(260)) AS CarpetaRespaldosPorDefecto,
       CASE WHEN HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'BACKUP DATABASE') = 1
                 AND (IS_SRVROLEMEMBER('sysadmin') = 1 OR IS_SRVROLEMEMBER('dbcreator') = 1
                      OR SUSER_SID() = (SELECT owner_sid FROM sys.databases WHERE name = DB_NAME()))
            THEN 'OK: puede respaldar y restaurar'
            WHEN HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'BACKUP DATABASE') = 1
            THEN 'REVISAR: puede respaldar pero NO restaurar (la reversa total necesita otra cuenta)'
            ELSE 'REVISAR: no puede respaldar con esta cuenta' END AS Resultado;
PRINT '== 13. Horarios de reservas que en Rock repiten varios días (p. ej. «Domingo 7:00 h» con BYDAY de los 7 días)';
-- En la copia local Rock19Test el Schedule 3 quedó con los 7 días por una prueba de check-in del 2026-11-20; en la copia
-- de prod anterior era solo domingo. Desde el 2026-12-03 la plantilla crea un solo día por horario, así que no rompe
-- nada; esto es para saber si en prod hay que corregir el horario en Rock (Admin → Horarios → Editar → solo domingo).
-- Esperado: 0 filas.
SELECT sch.Id, sch.[Name], SUBSTRING( sch.iCalendarContent, CHARINDEX( 'RRULE:', sch.iCalendarContent ), 60 ) AS Regla
FROM dbo.Schedule sch
WHERE sch.Id IN ( SELECT DISTINCT ScheduleId FROM dbo.SundayServiceSlot WHERE OccurrenceDate >= DATEADD( day, -60, CAST( GETDATE() AS date ) ) )
    AND sch.iCalendarContent LIKE '%BYDAY=%,%';

PRINT '== Fin. Nada se modificó.';
