/*
================================================================================
  QREVENT · Sunday Service — PRUEBA DE INTEGRACIÓN de las reservas de servicios
  especiales (QREVENT_SundayService_ReservasEspeciales.sql, 2026-12-02)
================================================================================

  Qué prueba: los SPs reales (sp_SundayServiceHoldUpsert, sp_SundayServiceReservationConfirm,
  sp_SundayServiceReservationCancel) y el índice único, con datos propios:
    · una reserva activa NORMAL + una por cada FECHA de servicio especial;
    · cambiar de hora dentro del mismo grupo reemplaza solo ese grupo;
    · contadores ReservedCount / HoldCount; cancelar; @ForceReplaceExisting = 0;
    · persona fusionada (dos alias); identidad por @PersonId (legado);
    · llenado de SpecialDate en reservas anteriores al script (backfill);
    · la regla «Aparece en la app desde» tal como la arma el código C#.

  SOLO PARA DESARROLLO. Se niega a correr si el servidor SQL no está en la misma máquina
  (igual que Aislar_BD_Dev.sql). Nunca correrlo en producción.

  Correr (desde la raíz del repo):
    sqlcmd -S . -d Rock19Test -E -I -f 65001 -i "Dev Tools\Sql\Tests\QREVENT_ReservasEspeciales_Pruebas.sql"
  -I es obligatorio (índices filtrados). Con -b el código de salida es 1 si algún caso falla.
  Tarda un par de segundos y se puede correr las veces que haga falta.

  Datos que crea (y borra al final, y también al empezar si quedó algo de una corrida cortada):
    · 1 persona «ZZ_PRUEBA_QREVENT» (Guid fijo, inactiva) con 2 alias;
    · 4 horarios «ZZ_PRUEBA_QREVENT …» inactivos (3 en la categoría de servicios especiales);
    · 5 cupos en la sede inexistente 990001, fechas de junio de 2027 (ninguna pantalla los lista);
    · sus holds y reservas.
  No toca reservas, cupos ni holds reales: al final compara una huella de las tablas con la del
  inicio. Lo único que queda es el avance de los contadores IDENTITY.

  Por qué no va todo en una transacción con ROLLBACK: los SPs abren y confirman la suya, y sus
  caminos de rechazo (-1, -2, -3; cancelar 0 / -2) hacen ROLLBACK TRANSACTION, que desharía
  también una transacción externa. Por eso la prueba confirma de verdad y limpia al final
  (el último lote corre aunque un caso falle; cada caso va en su TRY/CATCH).

  Cómo se leen los códigos de los SPs: no tienen parámetros OUTPUT, así que se capturan con
  INSERT … EXEC. Eso solo sirve en los caminos que terminan en COMMIT (un ROLLBACK dentro de
  INSERT … EXEC da el error 3915). En los rechazos esperados el SP se llama con EXEC directo
  —como lo llama el bloque—, su conjunto de resultados sale en la salida (ResultCode a la vista)
  y el caso se decide por el estado de las tablas.

  Notación de los casos:
    Historial = reservas de la persona de prueba en orden de creación:
                [a2:]<cupo>x<cantidad>:<Status>@<MMdd de SpecialDate o ->
                (Status 1 activa, 2 cancelada, 3 con ingreso; a2 = hecha con el alias secundario)
    Cupos     = <cupo>=<ReservedCount>/<HoldCount> de los cinco cupos de prueba.
    Cupos: N1 normal 06-jun (horario sin categoría especial) · N2 normal 13-jun (sin horario)
           E1 especial 10-jun 13:00 · E2 especial 10-jun 17:00 (capacidad 3) · E3 especial 17-jun
================================================================================
*/

SET NOCOUNT ON;
SET XACT_ABORT OFF;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NOEXEC OFF;

IF OBJECT_ID( N'tempdb..#qr_Res' ) IS NOT NULL DROP TABLE #qr_Res;
IF OBJECT_ID( N'tempdb..#qr_Id' ) IS NOT NULL DROP TABLE #qr_Id;
IF OBJECT_ID( N'tempdb..#qr_Huella' ) IS NOT NULL DROP TABLE #qr_Huella;
IF OBJECT_ID( N'tempdb..#qr_Check' ) IS NOT NULL DROP PROCEDURE #qr_Check;
IF OBJECT_ID( N'tempdb..#qr_Limpiar' ) IS NOT NULL DROP PROCEDURE #qr_Limpiar;
IF OBJECT_ID( N'tempdb..#qr_Reservar' ) IS NOT NULL DROP PROCEDURE #qr_Reservar;
IF OBJECT_ID( N'tempdb..#qr_Foto' ) IS NOT NULL DROP PROCEDURE #qr_Foto;
IF OBJECT_ID( N'tempdb..#qr_Contadores' ) IS NOT NULL DROP PROCEDURE #qr_Contadores;
IF OBJECT_ID( N'tempdb..#qr_TomarHuella' ) IS NOT NULL DROP PROCEDURE #qr_TomarHuella;

PRINT N'QREVENT · prueba de integración de reservas especiales — BD ' + DB_NAME() + N' en ' + @@SERVERNAME
    + N' — ' + CONVERT( NVARCHAR(19), GETDATE(), 120 );

/* ---- Guardas: nada se crea si alguna no se cumple ---------------------------- */
DECLARE @Motivo NVARCHAR(400) = NULL;

IF CAST( SERVERPROPERTY( 'MachineName' ) AS NVARCHAR(128) ) <> HOST_NAME()
    SET @Motivo = N'el servidor SQL no está en esta máquina (¿producción?). Esta prueba es solo para desarrollo.';
ELSE IF OBJECT_ID( N'dbo.SundayServiceSlot', N'U' ) IS NULL
    OR OBJECT_ID( N'dbo.SundayServiceHold', N'U' ) IS NULL
    OR OBJECT_ID( N'dbo.SundayServiceReservation', N'U' ) IS NULL
    OR OBJECT_ID( N'dbo.sp_SundayServiceHoldUpsert', N'P' ) IS NULL
    OR OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm', N'P' ) IS NULL
    OR OBJECT_ID( N'dbo.sp_SundayServiceReservationCancel', N'P' ) IS NULL
    SET @Motivo = N'faltan tablas o SPs de QREVENT en esta BD.';
ELSE IF COL_LENGTH( N'dbo.SundayServiceReservation', N'SpecialDate' ) IS NULL
    OR COL_LENGTH( N'dbo.SundayServiceSlot', N'AppVisibleFromDate' ) IS NULL
    OR NOT EXISTS ( SELECT 1 FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAliasGroup'
                        AND object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) )
    OR OBJECT_DEFINITION( OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm' ) ) NOT LIKE N'%@SpecialDate%'
    SET @Motivo = N'falta correr QREVENT_SundayService_ReservasEspeciales.sql en esta BD (columnas, índice o SP).';
ELSE IF EXISTS ( SELECT 1 FROM dbo.Campus WHERE Id = 990001 )
    SET @Motivo = N'existe una sede real con Id 990001, el que usa la prueba para sus cupos.';
ELSE IF @@TRANCOUNT > 0
    SET @Motivo = N'hay una transacción abierta en esta sesión.';

IF @Motivo IS NOT NULL
BEGIN
    RAISERROR( N'ABORTADO, no se creó nada: %s', 16, 1, @Motivo );
    SET NOEXEC ON;
END;
GO

/* ---- Tablas temporales de la prueba ----------------------------------------- */
CREATE TABLE #qr_Res ( Orden INT IDENTITY(1,1) PRIMARY KEY, Caso NVARCHAR(200) NOT NULL, Ok BIT NOT NULL, Detalle NVARCHAR(2000) NULL );
CREATE TABLE #qr_Id ( Clave VARCHAR(20) NOT NULL PRIMARY KEY, Valor INT NULL );
CREATE TABLE #qr_Huella ( Momento VARCHAR(10) NOT NULL PRIMARY KEY, Huella NVARCHAR(400) NOT NULL );
GO

/* ---- Ayudantes (procedimientos temporales: viven en tempdb y mueren con la sesión) ---- */
CREATE PROCEDURE #qr_Check
    @Caso NVARCHAR(200),
    @Ok BIT,
    @Detalle NVARCHAR(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @Ok = ISNULL( @Ok, 0 );
    INSERT INTO #qr_Res ( Caso, Ok, Detalle ) VALUES ( @Caso, @Ok, @Detalle );
    PRINT CASE WHEN @Ok = 1 THEN N'  PASA   ' ELSE N'  FALLA  ' END + @Caso
        + CASE WHEN @Ok = 0 AND @Detalle IS NOT NULL THEN NCHAR(13) + NCHAR(10) + N'           -> ' + @Detalle ELSE N'' END;
END;
GO

/* Borra TODO lo que crea la prueba, por sus marcas fijas (no depende de #qr_Id): sirve al final
   y al empezar, para los restos de una corrida cortada. */
CREATE PROCEDURE #qr_Limpiar
    @Filas INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @Filas = 0;

    DECLARE @Persona TABLE ( Id INT PRIMARY KEY );
    DECLARE @Alias TABLE ( Id INT PRIMARY KEY );
    DECLARE @Horario TABLE ( Id INT PRIMARY KEY );
    DECLARE @Cupo TABLE ( Id INT PRIMARY KEY );

    INSERT INTO @Persona ( Id )
    SELECT p.Id FROM dbo.Person p WHERE p.[Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0001';

    INSERT INTO @Alias ( Id )
    SELECT pa.Id FROM dbo.PersonAlias pa
    WHERE pa.PersonId IN ( SELECT Id FROM @Persona )
        OR pa.[Guid] IN ( 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0002', 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0003' );

    INSERT INTO @Horario ( Id )
    SELECT sch.Id FROM dbo.[Schedule] sch
    WHERE sch.[Guid] IN ( 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0011', 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0012',
                          'C0FFEE00-51D5-4E57-A001-5E5E5E5E0013', 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0014' );

    INSERT INTO @Cupo ( Id )
    SELECT s.Id FROM dbo.SundayServiceSlot s
    WHERE s.CampusId = 990001 OR s.ScheduleId IN ( SELECT Id FROM @Horario );

    BEGIN TRY
        BEGIN TRANSACTION;

        DELETE h FROM dbo.SundayServiceHold h
        WHERE h.SlotId IN ( SELECT Id FROM @Cupo ) OR h.PersonAliasId IN ( SELECT Id FROM @Alias );
        SET @Filas += @@ROWCOUNT;

        DELETE r FROM dbo.SundayServiceReservation r
        WHERE r.SlotId IN ( SELECT Id FROM @Cupo ) OR r.PersonAliasId IN ( SELECT Id FROM @Alias );
        SET @Filas += @@ROWCOUNT;

        DELETE s FROM dbo.SundayServiceSlot s WHERE s.Id IN ( SELECT Id FROM @Cupo );
        SET @Filas += @@ROWCOUNT;

        DELETE sch FROM dbo.[Schedule] sch WHERE sch.Id IN ( SELECT Id FROM @Horario );
        SET @Filas += @@ROWCOUNT;

        -- La categoría solo se borra si la creó la prueba (nombre de prueba); la real no se toca.
        DELETE cat FROM dbo.[Category] cat
        WHERE cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F' AND cat.[Name] = N'ZZ_PRUEBA_QREVENT (borrar)';
        SET @Filas += @@ROWCOUNT;

        UPDATE p SET p.PrimaryAliasId = NULL FROM dbo.Person p WHERE p.Id IN ( SELECT Id FROM @Persona );

        DELETE pa FROM dbo.PersonAlias pa WHERE pa.Id IN ( SELECT Id FROM @Alias );
        SET @Filas += @@ROWCOUNT;

        DELETE p FROM dbo.Person p WHERE p.Id IN ( SELECT Id FROM @Persona );
        SET @Filas += @@ROWCOUNT;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/* Huella de las tablas que la prueba toca: debe ser la misma antes de crear los datos de prueba
   y después de borrarlos. */
CREATE PROCEDURE #qr_TomarHuella
    @Momento VARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Huella NVARCHAR(400) =
          N'Reservas '  + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) + N'/' + CAST( ISNULL( CHECKSUM_AGG( CHECKSUM( Id, SlotId, PersonAliasId, Quantity, Status, SpecialDate, ModifiedDateTime ) ), 0 ) AS NVARCHAR(20) ) FROM dbo.SundayServiceReservation )
        + N' · Cupos '   + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) + N'/' + CAST( ISNULL( CHECKSUM_AGG( CHECKSUM( Id, CampusId, OccurrenceDate, ScheduleId, Capacity, ReservedCount, HoldCount, IsActive, AppVisibleFromDate, ModifiedDateTime ) ), 0 ) AS NVARCHAR(20) ) FROM dbo.SundayServiceSlot )
        + N' · Holds '   + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) + N'/' + CAST( ISNULL( CHECKSUM_AGG( CHECKSUM( Id, SlotId, PersonAliasId, Quantity, HoldToken ) ), 0 ) AS NVARCHAR(20) ) FROM dbo.SundayServiceHold )
        + N' · Personas ' + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) FROM dbo.Person )
        + N' · Alias '   + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) FROM dbo.PersonAlias )
        + N' · Horarios ' + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) FROM dbo.[Schedule] )
        + N' · Categorías ' + ( SELECT CAST( COUNT_BIG(*) AS NVARCHAR(20) ) FROM dbo.[Category] );

    DELETE FROM #qr_Huella WHERE Momento = @Momento;
    INSERT INTO #qr_Huella ( Momento, Huella ) VALUES ( @Momento, @Huella );
END;
GO

/* Aparta (HoldUpsert) y confirma (ReservationConfirm) un cupo como la persona de prueba.
   @EsperaRechazo = 1: el confirmar se llama con EXEC directo (se espera un camino con ROLLBACK;
   el ResultCode sale en la salida y @ConfirmCode queda NULL).
   Códigos propios: -1000 = el SP hizo ROLLBACK dentro de INSERT … EXEC (un rechazo que no se
   esperaba); -1001 = otro error. */
CREATE PROCEDURE #qr_Reservar
    @Cupo VARCHAR(20),
    @Cantidad INT,
    @Forzar BIT = 1,
    @UsarPersonId BIT = 0,
    @EsperaRechazo BIT = 0,
    @HoldCode INT OUTPUT,
    @ConfirmCode INT OUTPUT,
    @ReservationId INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @SlotId INT = ( SELECT Valor FROM #qr_Id WHERE Clave = @Cupo );
    DECLARE @PersonId INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' );
    DECLARE @AliasId INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' );
    DECLARE @CampusId INT, @Fecha DATE, @ScheduleId INT, @Token UNIQUEIDENTIFIER;
    DECLARE @pPerson INT = CASE WHEN @UsarPersonId = 1 THEN @PersonId END;
    DECLARE @pAlias INT = CASE WHEN @UsarPersonId = 1 THEN NULL ELSE @AliasId END;
    DECLARE @h TABLE ( ResultCode INT, HoldToken UNIQUEIDENTIFIER, AvailableAfter INT );
    DECLARE @c TABLE ( ResultCode INT, ReservationId INT, ReservationCode VARCHAR(10) );

    SELECT @HoldCode = NULL, @ConfirmCode = NULL, @ReservationId = NULL;

    SELECT @CampusId = s.CampusId, @Fecha = s.OccurrenceDate, @ScheduleId = s.ScheduleId
    FROM dbo.SundayServiceSlot s WHERE s.Id = @SlotId;

    BEGIN TRY
        INSERT INTO @h ( ResultCode, HoldToken, AvailableAfter )
        EXEC dbo.sp_SundayServiceHoldUpsert
            @CampusId = @CampusId, @OccurrenceDate = @Fecha, @ScheduleId = @ScheduleId,
            @PersonId = @pPerson, @Quantity = @Cantidad, @HoldMinutes = 2, @PersonAliasId = @pAlias;

        SELECT @HoldCode = ResultCode, @Token = HoldToken FROM @h;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @HoldCode = CASE WHEN ERROR_NUMBER() = 3915 THEN -1000 ELSE -1001 END;
        PRINT N'           (sp_SundayServiceHoldUpsert, error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE() + N')';
    END CATCH;

    IF ISNULL( @HoldCode, 0 ) <> 1
        RETURN;

    IF @EsperaRechazo = 1
    BEGIN
        EXEC dbo.sp_SundayServiceReservationConfirm
            @PersonId = @pPerson, @HoldToken = @Token, @ForceReplaceExisting = @Forzar, @PersonAliasId = @pAlias;
        RETURN;
    END;

    BEGIN TRY
        INSERT INTO @c ( ResultCode, ReservationId, ReservationCode )
        EXEC dbo.sp_SundayServiceReservationConfirm
            @PersonId = @pPerson, @HoldToken = @Token, @ForceReplaceExisting = @Forzar, @PersonAliasId = @pAlias;

        SELECT @ConfirmCode = ResultCode, @ReservationId = ReservationId FROM @c;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @ConfirmCode = CASE WHEN ERROR_NUMBER() = 3915 THEN -1000 ELSE -1001 END;
        PRINT N'           (sp_SundayServiceReservationConfirm, error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE() + N')';
    END CATCH;
END;
GO

/* Estado de la persona de prueba (Historial) y de los cupos de prueba (Cupos); ver el encabezado. */
CREATE PROCEDURE #qr_Foto
    @Historial NVARCHAR(2000) OUTPUT,
    @Cupos NVARCHAR(400) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @PersonId INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' );
    DECLARE @Alias2 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias2' );

    SET @Historial = LTRIM( ISNULL( (
        SELECT N' ' + CASE WHEN r.PersonAliasId = @Alias2 THEN N'a2:' ELSE N'' END
            + ISNULL( k.Clave, N'?' ) + N'x' + CAST( r.Quantity AS NVARCHAR(10) )
            + N':' + CAST( r.Status AS NVARCHAR(3) )
            + N'@' + ISNULL( RIGHT( CONVERT( CHAR(8), r.SpecialDate, 112 ), 4 ), N'-' )
        FROM dbo.SundayServiceReservation r
        LEFT JOIN #qr_Id k ON k.Valor = r.SlotId AND k.Clave IN ( 'N1', 'N2', 'E1', 'E2', 'E3' )
        WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
        ORDER BY r.Id
        FOR XML PATH( '' ), TYPE ).value( '.', 'NVARCHAR(2000)' ), N'' ) );

    SET @Cupos = LTRIM( ISNULL( (
        SELECT N' ' + k.Clave + N'=' + CAST( s.ReservedCount AS NVARCHAR(10) ) + N'/' + CAST( s.HoldCount AS NVARCHAR(10) )
        FROM #qr_Id k
        INNER JOIN dbo.SundayServiceSlot s ON s.Id = k.Valor
        WHERE k.Clave IN ( 'N1', 'N2', 'E1', 'E2', 'E3' )
        ORDER BY k.Clave
        FOR XML PATH( '' ), TYPE ).value( '.', 'NVARCHAR(400)' ), N'' ) );
END;
GO

/* Los contadores guardados en cada cupo de prueba coinciden con lo que hay en las tablas:
   ReservedCount = suma de reservas con Status 1 o 3; HoldCount = suma de holds vigentes. */
CREATE PROCEDURE #qr_Contadores
    @Caso NVARCHAR(200)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Mal NVARCHAR(1000) = LTRIM( ISNULL( (
        SELECT N' ' + k.Clave + N' guarda ' + CAST( s.ReservedCount AS NVARCHAR(10) ) + N'/' + CAST( s.HoldCount AS NVARCHAR(10) )
            + N' y hay ' + CAST( ISNULL( x.Reservado, 0 ) AS NVARCHAR(10) ) + N'/' + CAST( ISNULL( y.Apartado, 0 ) AS NVARCHAR(10) ) + N';'
        FROM #qr_Id k
        INNER JOIN dbo.SundayServiceSlot s ON s.Id = k.Valor
        OUTER APPLY ( SELECT SUM( r.Quantity ) AS Reservado FROM dbo.SundayServiceReservation r WHERE r.SlotId = s.Id AND r.Status IN ( 1, 3 ) ) x
        OUTER APPLY ( SELECT SUM( h.Quantity ) AS Apartado FROM dbo.SundayServiceHold h WHERE h.SlotId = s.Id AND h.ExpiresDateTime > GETDATE() ) y
        WHERE k.Clave IN ( 'N1', 'N2', 'E1', 'E2', 'E3' )
            AND ( s.ReservedCount <> ISNULL( x.Reservado, 0 ) OR s.HoldCount <> ISNULL( y.Apartado, 0 ) )
        ORDER BY k.Clave
        FOR XML PATH( '' ), TYPE ).value( '.', 'NVARCHAR(1000)' ), N'' ) );

    DECLARE @Ok BIT = CASE WHEN @Mal = N'' THEN 1 ELSE 0 END;
    EXEC #qr_Check @Caso, @Ok, @Mal;
END;
GO

/* ---- Preparación: restos de una corrida anterior, huella y datos de prueba ---- */
BEGIN TRY
    DECLARE @Restos INT;
    EXEC #qr_Limpiar @Filas = @Restos OUTPUT;
    IF @Restos > 0
        PRINT N'  AVISO  Se borraron ' + CAST( @Restos AS NVARCHAR(10) ) + N' filas que dejó una corrida anterior de esta prueba.';

    EXEC #qr_TomarHuella @Momento = 'antes';

    DECLARE @Ahora DATETIME = GETDATE();
    DECLARE @PersonId INT, @Alias1 INT, @Alias2 INT, @CatId INT, @OtraCatId INT;
    DECLARE @EntidadHorario INT = ( SELECT Id FROM dbo.EntityType WHERE [Name] = N'Rock.Model.Schedule' );

    BEGIN TRANSACTION;

    INSERT INTO dbo.Person ( IsSystem, RecordTypeValueId, RecordStatusValueId, IsDeceased, FirstName, NickName, LastName, Gender, IsEmailActive, [Guid], CreatedDateTime, ModifiedDateTime )
    VALUES ( 0,
        ( SELECT Id FROM dbo.DefinedValue WHERE [Guid] = '36CF10D6-C695-413D-8E7C-4546EFEF385E' ),   -- tipo Persona
        ( SELECT Id FROM dbo.DefinedValue WHERE [Guid] = '1DAD99D5-41A9-4865-8366-F269902B80A4' ),   -- estado Inactivo
        0, N'ZZ_PRUEBA_QREVENT', N'ZZ_PRUEBA_QREVENT', N'Reservas especiales (prueba automática, borrar)', 0, 0,
        'C0FFEE00-51D5-4E57-A001-5E5E5E5E0001', @Ahora, @Ahora );
    SET @PersonId = SCOPE_IDENTITY();

    INSERT INTO dbo.PersonAlias ( PersonId, AliasPersonId, AliasPersonGuid, [Guid] )
    VALUES ( @PersonId, @PersonId, 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0001', 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0002' );
    SET @Alias1 = SCOPE_IDENTITY();

    -- Alias secundario, como el que queda después de fusionar dos registros de persona.
    INSERT INTO dbo.PersonAlias ( PersonId, AliasPersonId, AliasPersonGuid, [Guid] )
    VALUES ( @PersonId, NULL, 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0004', 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0003' );
    SET @Alias2 = SCOPE_IDENTITY();

    UPDATE dbo.Person SET PrimaryAliasId = @Alias1 WHERE Id = @PersonId;

    -- Categoría de servicios especiales: la real si existe; si no, una de prueba con el mismo Guid.
    SELECT @CatId = Id FROM dbo.[Category] WHERE [Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F';
    IF @CatId IS NULL
    BEGIN
        INSERT INTO dbo.[Category] ( IsSystem, EntityTypeId, [Name], [Guid], [Order] )
        VALUES ( 0, @EntidadHorario, N'ZZ_PRUEBA_QREVENT (borrar)', '8D391E10-1D7E-40CD-BF57-05F4D63FA89F', 0 );
        SET @CatId = SCOPE_IDENTITY();
        PRINT N'  AVISO  La categoría de servicios especiales no existía: se creó una de prueba (se borra al final).';
    END;

    -- El horario normal va en OTRA categoría de horarios (si hay alguna): «especial» es solo la del Guid.
    SELECT TOP ( 1 ) @OtraCatId = Id FROM dbo.[Category]
    WHERE EntityTypeId = @EntidadHorario AND [Guid] <> '8D391E10-1D7E-40CD-BF57-05F4D63FA89F' ORDER BY Id;

    INSERT INTO dbo.[Schedule] ( [Name], [Description], IsActive, CategoryId, [Guid], CreatedDateTime, ModifiedDateTime )
    VALUES
        ( N'ZZ_PRUEBA_QREVENT normal',         N'Prueba automática: borrar', 0, @OtraCatId, 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0011', @Ahora, @Ahora ),
        ( N'ZZ_PRUEBA_QREVENT especial 13:00', N'Prueba automática: borrar', 0, @CatId,     'C0FFEE00-51D5-4E57-A001-5E5E5E5E0012', @Ahora, @Ahora ),
        ( N'ZZ_PRUEBA_QREVENT especial 17:00', N'Prueba automática: borrar', 0, @CatId,     'C0FFEE00-51D5-4E57-A001-5E5E5E5E0013', @Ahora, @Ahora ),
        ( N'ZZ_PRUEBA_QREVENT especial otro día', N'Prueba automática: borrar', 0, @CatId,  'C0FFEE00-51D5-4E57-A001-5E5E5E5E0014', @Ahora, @Ahora );

    INSERT INTO dbo.SundayServiceSlot ( CampusId, OccurrenceDate, ScheduleId, Capacity, ReservedCount, HoldCount, IsActive )
    VALUES
        ( 990001, '2027-06-06', ( SELECT Id FROM dbo.[Schedule] WHERE [Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0011' ), 10, 0, 0, 1 ),   -- N1
        ( 990001, '2027-06-13', NULL,                                                                                    10, 0, 0, 1 ),   -- N2
        ( 990001, '2027-06-10', ( SELECT Id FROM dbo.[Schedule] WHERE [Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0012' ), 10, 0, 0, 1 ),   -- E1
        ( 990001, '2027-06-10', ( SELECT Id FROM dbo.[Schedule] WHERE [Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0013' ),  3, 0, 0, 1 ),   -- E2
        ( 990001, '2027-06-17', ( SELECT Id FROM dbo.[Schedule] WHERE [Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0014' ), 10, 0, 0, 1 );   -- E3

    INSERT INTO #qr_Id ( Clave, Valor )
    SELECT 'Persona', @PersonId UNION ALL
    SELECT 'Alias1', @Alias1 UNION ALL
    SELECT 'Alias2', @Alias2 UNION ALL
    SELECT 'N1', ( SELECT Id FROM dbo.SundayServiceSlot WHERE CampusId = 990001 AND OccurrenceDate = '2027-06-06' ) UNION ALL
    SELECT 'N2', ( SELECT Id FROM dbo.SundayServiceSlot WHERE CampusId = 990001 AND OccurrenceDate = '2027-06-13' ) UNION ALL
    SELECT 'E1', ( SELECT s.Id FROM dbo.SundayServiceSlot s INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId WHERE sch.[Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0012' ) UNION ALL
    SELECT 'E2', ( SELECT s.Id FROM dbo.SundayServiceSlot s INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId WHERE sch.[Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0013' ) UNION ALL
    SELECT 'E3', ( SELECT s.Id FROM dbo.SundayServiceSlot s INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId WHERE sch.[Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0014' );

    COMMIT TRANSACTION;

    DECLARE @Listo BIT = CASE WHEN ( SELECT COUNT(*) FROM #qr_Id WHERE Valor IS NOT NULL ) = 8 THEN 1 ELSE 0 END;
    EXEC #qr_Check N'00 Datos de prueba creados (persona con 2 alias, 4 horarios, 5 cupos)', @Listo;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrPrep NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'00 Datos de prueba creados', 0, @ErrPrep;
END CATCH;
GO

/* ============================ CASOS ========================================= */

/* ---- 01 a 05: la regla de grupos ------------------------------------------- */
BEGIN TRY
    DECLARE @H INT, @C INT, @R INT, @Ok BIT, @Hist NVARCHAR(2000), @Cupos NVARCHAR(400), @Det NVARCHAR(2000), @Esp NVARCHAR(2000);

    -- 01 Normal nueva
    EXEC #qr_Reservar @Cupo = 'N1', @Cantidad = 2, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R1', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:1@-',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @R IS NOT NULL AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'01 Normal nueva: queda activa con SpecialDate NULL', @Ok, @Det;

    SELECT @Esp = N'E1=0/0 E2=0/0 E3=0/0 N1=2/0 N2=0/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'01 Normal nueva: el cupo cuenta 2 reservados y el hold se consumió', @Ok, @Det;

    SET @Ok = CASE WHEN EXISTS ( SELECT 1 FROM dbo.SundayServiceReservation r
                                 WHERE r.Id = @R AND r.PersonId = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' )
                                     AND r.PersonAliasId = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' )
                                     AND LEN( r.ReservationCode ) = 8 ) THEN 1 ELSE 0 END;
    EXEC #qr_Check N'01 Normal nueva: guarda PersonId, PersonAliasId y un código de 8 caracteres', @Ok;

    -- 02 Especial nueva conserva la normal
    EXEC #qr_Reservar @Cupo = 'E1', @Cantidad = 1, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R2', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:1@- E1x1:1@0610',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'02 Especial nueva: conserva la normal y guarda SpecialDate = fecha del servicio', @Ok, @Det;

    SELECT @Esp = N'E1=1/0 E2=0/0 E3=0/0 N1=2/0 N2=0/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'02 Especial nueva: contadores (el normal sigue en 2)', @Ok, @Det;

    -- 03 Otra hora del mismo día especial reemplaza solo la especial
    EXEC #qr_Reservar @Cupo = 'E2', @Cantidad = 1, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R3', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:1@- E1x1:2@0610 E2x1:1@0610',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'03 Otra hora del mismo día especial: cancela la de las 13:00 y la normal sigue activa', @Ok, @Det;

    SELECT @Esp = N'E1=0/0 E2=1/0 E3=0/0 N1=2/0 N2=0/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'03 Otra hora del mismo día especial: el cupo de las 13:00 vuelve a 0', @Ok, @Det;

    -- 04 Otra fecha especial convive (identidad por @PersonId, el camino de legado)
    EXEC #qr_Reservar @Cupo = 'E3', @Cantidad = 3, @UsarPersonId = 1, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R4', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:1@- E1x1:2@0610 E2x1:1@0610 E3x3:1@0617',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'04 Otra fecha especial: convive con la normal y con la del otro día (3 activas)', @Ok, @Det;

    SET @Ok = CASE WHEN EXISTS ( SELECT 1 FROM dbo.SundayServiceReservation r
                                 WHERE r.Id = @R AND r.PersonAliasId = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' ) ) THEN 1 ELSE 0 END;
    EXEC #qr_Check N'04 Con @PersonId (sin alias) la reserva queda con el alias primario', @Ok;

    -- 05 Segunda normal reemplaza la normal y no las especiales
    EXEC #qr_Reservar @Cupo = 'N2', @Cantidad = 1, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R5', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:2@- E1x1:2@0610 E2x1:1@0610 E3x3:1@0617 N2x1:1@-',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'05 Segunda normal (otro domingo): reemplaza la normal y deja las dos especiales', @Ok, @Det;

    SELECT @Esp = N'E1=0/0 E2=1/0 E3=3/0 N1=0/0 N2=1/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'05 Segunda normal: contadores de los cinco cupos', @Ok, @Det;

    EXEC #qr_Contadores N'05 Contadores guardados = reservas y holds reales (tras los cinco primeros casos)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err1 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'01-05 Regla de grupos: excepción inesperada', 0, @Err1;
END CATCH;
GO

/* ---- 06: el índice único ---------------------------------------------------- */
BEGIN TRY
    DECLARE @Ok BIT, @Hist0 NVARCHAR(2000), @Hist NVARCHAR(2000), @Cupos NVARCHAR(400), @Det NVARCHAR(2000), @Num INT;
    DECLARE @Alias1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' );
    DECLARE @Persona INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' );
    DECLARE @N1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'N1' );
    DECLARE @E1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'E1' );
    DECLARE @E3 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'E3' );

    EXEC #qr_Foto @Hist0 OUTPUT, @Cupos OUTPUT;

    -- a) segunda normal activa a mano
    SET @Num = NULL;
    BEGIN TRY
        INSERT INTO dbo.SundayServiceReservation ( SlotId, PersonId, PersonAliasId, Quantity, ReservationCode, Status, SpecialDate )
        VALUES ( @N1, @Persona, @Alias1, 1, 'ZZQRT001', 1, NULL );
    END TRY
    BEGIN CATCH
        SELECT @Num = ERROR_NUMBER(), @Det = ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    END CATCH;
    SET @Ok = CASE WHEN @Num = 2601 AND @Det LIKE N'%UX_SundayServiceReservation_ActivePersonAliasGroup%' THEN 1 ELSE 0 END;
    SET @Det = ISNULL( N'error ' + CAST( @Num AS NVARCHAR(10) ) + N': ' + @Det, N'el INSERT fue aceptado' );
    EXEC #qr_Check N'06 Índice único: rechaza una segunda normal activa insertada a mano', @Ok, @Det;

    -- b) segunda activa de la MISMA fecha especial a mano
    SELECT @Num = NULL, @Det = NULL;
    BEGIN TRY
        INSERT INTO dbo.SundayServiceReservation ( SlotId, PersonId, PersonAliasId, Quantity, ReservationCode, Status, SpecialDate )
        VALUES ( @E1, @Persona, @Alias1, 1, 'ZZQRT002', 1, '2027-06-10' );
    END TRY
    BEGIN CATCH
        SELECT @Num = ERROR_NUMBER(), @Det = ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    END CATCH;
    SET @Ok = CASE WHEN @Num = 2601 AND @Det LIKE N'%UX_SundayServiceReservation_ActivePersonAliasGroup%' THEN 1 ELSE 0 END;
    SET @Det = ISNULL( N'error ' + CAST( @Num AS NVARCHAR(10) ) + N': ' + @Det, N'el INSERT fue aceptado' );
    EXEC #qr_Check N'06 Índice único: rechaza una segunda activa de la misma fecha especial', @Ok, @Det;

    -- c) una activa de OTRA fecha especial y una cancelada del mismo grupo sí se aceptan
    SELECT @Num = NULL, @Det = NULL;
    BEGIN TRY
        INSERT INTO dbo.SundayServiceReservation ( SlotId, PersonId, PersonAliasId, Quantity, ReservationCode, Status, SpecialDate )
        VALUES ( @E3, @Persona, @Alias1, 1, 'ZZQRT003', 1, '2027-06-24' ),
               ( @N1, @Persona, @Alias1, 1, 'ZZQRT004', 2, NULL );
    END TRY
    BEGIN CATCH
        SELECT @Num = ERROR_NUMBER(), @Det = ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    END CATCH;
    SET @Ok = CASE WHEN @Num IS NULL THEN 1 ELSE 0 END;
    SET @Det = N'error ' + CAST( @Num AS NVARCHAR(10) ) + N': ' + @Det;
    EXEC #qr_Check N'06 Índice único: acepta otra fecha especial activa y una cancelada del mismo grupo', @Ok, @Det;

    DELETE FROM dbo.SundayServiceReservation WHERE ReservationCode IN ( 'ZZQRT001', 'ZZQRT002', 'ZZQRT003', 'ZZQRT004' );

    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SET @Ok = CASE WHEN @Hist = @Hist0 THEN 1 ELSE 0 END;
    SET @Det = N'historial «' + @Hist + N'», antes «' + @Hist0 + N'»';
    EXEC #qr_Check N'06 Índice único: los intentos a mano no dejaron filas', @Ok, @Det;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err2 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'06 Índice único: excepción inesperada', 0, @Err2;
END CATCH;
GO

/* ---- 07 a 09: rechazos (@ForceReplaceExisting = 0, hold vencido, sin cupo) ---- */
BEGIN TRY
    DECLARE @H INT, @C INT, @R INT, @Ok BIT, @Hist0 NVARCHAR(2000), @Hist NVARCHAR(2000), @Cupos NVARCHAR(400), @Det NVARCHAR(2000), @Esp NVARCHAR(2000);
    DECLARE @Alias1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' );
    DECLARE @E1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'E1' );
    DECLARE @E2 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'E2' );
    DECLARE @Token UNIQUEIDENTIFIER, @Tran INT;

    EXEC #qr_Foto @Hist0 OUTPUT, @Cupos OUTPUT;

    -- 07 @ForceReplaceExisting = 0 con el grupo ocupado (tiene la de las 17:00 del 10-jun)
    PRINT N'         (07: el SP se llama con EXEC directo; abajo debe verse ResultCode = -3)';
    EXEC #qr_Reservar @Cupo = 'E1', @Cantidad = 1, @Forzar = 0, @EsperaRechazo = 1, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    SET @Tran = @@TRANCOUNT;
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'E1=0/1 E2=1/0 E3=3/0 N1=0/0 N2=1/0',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N'; @@TRANCOUNT ' + CAST( @Tran AS NVARCHAR(10) ) + N'; historial «' + @Hist + N'», antes «' + @Hist0 + N'»; cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @Tran = 0 AND @Hist = @Hist0 AND @Cupos = @Esp
                        AND EXISTS ( SELECT 1 FROM dbo.SundayServiceHold h WHERE h.SlotId = @E1 AND h.PersonAliasId = @Alias1 AND h.ExpiresDateTime > GETDATE() )
                   THEN 1 ELSE 0 END;
    EXEC #qr_Check N'07 Sin forzar y con el grupo ocupado: no reserva, no cancela y el hold sigue vigente', @Ok, @Det;

    -- 08 Hold vencido: confirmar no reserva nada
    SELECT @Token = h.HoldToken FROM dbo.SundayServiceHold h WHERE h.SlotId = @E1 AND h.PersonAliasId = @Alias1;
    UPDATE dbo.SundayServiceHold SET ExpiresDateTime = DATEADD( MINUTE, -1, GETDATE() ) WHERE SlotId = @E1 AND PersonAliasId = @Alias1;
    PRINT N'         (08: hold vencido; abajo debe verse ResultCode = -1)';
    EXEC dbo.sp_SundayServiceReservationConfirm @HoldToken = @Token, @ForceReplaceExisting = 1, @PersonAliasId = @Alias1;
    SET @Tran = @@TRANCOUNT;
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SET @Det = N'@@TRANCOUNT ' + CAST( @Tran AS NVARCHAR(10) ) + N'; historial «' + @Hist + N'», antes «' + @Hist0 + N'»';
    SET @Ok = CASE WHEN @Token IS NOT NULL AND @Tran = 0 AND @Hist = @Hist0 THEN 1 ELSE 0 END;
    EXEC #qr_Check N'08 Hold vencido: confirmar no crea ni cancela reservas', @Ok, @Det;

    PRINT N'         (08: token que no existe; abajo debe verse ResultCode = -1)';
    SET @Token = NEWID();
    EXEC dbo.sp_SundayServiceReservationConfirm @HoldToken = @Token, @ForceReplaceExisting = 1, @PersonAliasId = @Alias1;
    SET @Tran = @@TRANCOUNT;
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SET @Det = N'@@TRANCOUNT ' + CAST( @Tran AS NVARCHAR(10) ) + N'; historial «' + @Hist + N'», antes «' + @Hist0 + N'»';
    SET @Ok = CASE WHEN @Tran = 0 AND @Hist = @Hist0 THEN 1 ELSE 0 END;
    EXEC #qr_Check N'08 Token de hold inexistente: confirmar no cambia nada', @Ok, @Det;

    -- Lo que haría el job «Limpiar Hold reservas» (sp_SundayServiceCleanupExpiredHolds), solo en el cupo de prueba.
    DELETE FROM dbo.SundayServiceHold WHERE SlotId = @E1 AND ExpiresDateTime <= GETDATE();
    UPDATE s SET s.HoldCount = ISNULL( ( SELECT SUM( h.Quantity ) FROM dbo.SundayServiceHold h WHERE h.SlotId = s.Id AND h.ExpiresDateTime > GETDATE() ), 0 )
    FROM dbo.SundayServiceSlot s WHERE s.Id = @E1;

    -- 09 Sin cupo: E2 tiene capacidad 3 y 1 reservado; pedir 4 no aparta nada
    EXEC #qr_Reservar @Cupo = 'E2', @Cantidad = 4, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'E1=0/0 E2=1/0 E3=3/0 N1=0/0 N2=1/0',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», antes «' + @Hist0 + N'»; cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 0 AND @C IS NULL AND @Hist = @Hist0 AND @Cupos = @Esp
                        AND NOT EXISTS ( SELECT 1 FROM dbo.SundayServiceHold h WHERE h.SlotId = @E2 )
                   THEN 1 ELSE 0 END;
    EXEC #qr_Check N'09 Sin cupo (pide 4, quedan 2): HoldUpsert responde 0 y no aparta ni toca reservas', @Ok, @Det;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err3 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'07-09 Rechazos: excepción inesperada', 0, @Err3;
END CATCH;
GO

/* ---- 10 y 11: cancelar una no afecta las otras; sin forzar en un grupo libre ---- */
BEGIN TRY
    DECLARE @H INT, @C INT, @R INT, @Ok BIT, @Hist0 NVARCHAR(2000), @Hist NVARCHAR(2000), @Cupos NVARCHAR(400), @Det NVARCHAR(2000), @Esp NVARCHAR(2000);
    DECLARE @Alias1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' );
    DECLARE @R3 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'R3' );
    DECLARE @Tran INT;
    DECLARE @x TABLE ( ResultCode INT );

    -- 10 Cancelar la especial del 10-jun
    INSERT INTO @x ( ResultCode )
    EXEC dbo.sp_SundayServiceReservationCancel @ReservationId = @R3, @PersonAliasId = @Alias1;
    SELECT @C = ResultCode FROM @x;
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:2@- E1x1:2@0610 E2x1:2@0610 E3x3:1@0617 N2x1:1@-',
           @Det = N'cancelar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'10 Cancelar la especial: la normal y la otra fecha especial siguen activas', @Ok, @Det;

    SELECT @Esp = N'E1=0/0 E2=0/0 E3=3/0 N1=0/0 N2=1/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'10 Cancelar la especial: solo baja el contador de su cupo', @Ok, @Det;

    SET @Hist0 = @Hist;
    PRINT N'         (10: cancelar otra vez la misma; abajo debe verse ResultCode = 0)';
    EXEC dbo.sp_SundayServiceReservationCancel @ReservationId = @R3, @PersonAliasId = @Alias1;
    SET @Tran = @@TRANCOUNT;
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SET @Det = N'@@TRANCOUNT ' + CAST( @Tran AS NVARCHAR(10) ) + N'; historial «' + @Hist + N'», antes «' + @Hist0 + N'»; cupos «' + @Cupos + N'»';
    SET @Ok = CASE WHEN @Tran = 0 AND @Hist = @Hist0 AND @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'10 Cancelar dos veces la misma: la segunda no cambia nada', @Ok, @Det;

    -- 11 @ForceReplaceExisting = 0 con el grupo libre (ya no tiene reserva del 10-jun)
    EXEC #qr_Reservar @Cupo = 'E1', @Cantidad = 1, @Forzar = 0, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R6', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:2@- E1x1:2@0610 E2x1:2@0610 E3x3:1@0617 N2x1:1@- E1x1:1@0610',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'11 Sin forzar y con el grupo libre: reserva (tener la normal y otra fecha no lo impide)', @Ok, @Det;

    EXEC #qr_Contadores N'11 Contadores guardados = reservas y holds reales (tras cancelar y volver a reservar)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err4 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'10-11 Cancelar: excepción inesperada', 0, @Err4;
END CATCH;
GO

/* ---- 12 a 14: persona fusionada, mismo cupo otra vez, reserva con ingreso ---- */
BEGIN TRY
    DECLARE @H INT, @C INT, @R INT, @Ok BIT, @Hist NVARCHAR(2000), @Cupos NVARCHAR(400), @Det NVARCHAR(2000), @Esp NVARCHAR(2000), @Num INT;
    DECLARE @Persona INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' );
    DECLARE @Alias2 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias2' );
    DECLARE @N1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'N1' );

    -- 12 Persona fusionada: una normal activa con el alias secundario además de la del primario.
    --    El índice es por alias, así que la acepta; el SP debe cancelar las dos al reservar otra normal.
    SELECT @Num = NULL, @Det = NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT INTO dbo.SundayServiceReservation ( SlotId, PersonId, PersonAliasId, Quantity, ReservationCode, Status, SpecialDate )
        VALUES ( @N1, @Persona, @Alias2, 1, 'ZZQRT005', 1, NULL );
        UPDATE dbo.SundayServiceSlot SET ReservedCount = ReservedCount + 1 WHERE Id = @N1;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        SELECT @Num = ERROR_NUMBER(), @Det = N'error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    END CATCH;
    SET @Ok = CASE WHEN @Num IS NULL THEN 1 ELSE 0 END;
    EXEC #qr_Check N'12 Persona fusionada: el índice (por alias) admite una normal activa en cada alias', @Ok, @Det;

    EXEC #qr_Reservar @Cupo = 'N1', @Cantidad = 2, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R8', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:2@- E1x1:2@0610 E2x1:2@0610 E3x3:1@0617 N2x1:2@- E1x1:1@0610 a2:N1x1:2@- N1x2:1@-',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'12 Persona fusionada: una normal nueva cancela las normales de TODOS sus alias y deja las especiales', @Ok, @Det;

    SELECT @Esp = N'E1=1/0 E2=0/0 E3=3/0 N1=2/0 N2=0/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'12 Persona fusionada: contadores (el cupo destino no suma la reserva cancelada)', @Ok, @Det;

    -- 13 El mismo cupo otra vez, con otra cantidad
    EXEC #qr_Reservar @Cupo = 'N1', @Cantidad = 3, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R9', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:2@- E1x1:2@0610 E2x1:2@0610 E3x3:1@0617 N2x1:2@- E1x1:1@0610 a2:N1x1:2@- N1x2:2@- N1x3:1@-',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'13 El mismo cupo otra vez: reemplaza la anterior', @Ok, @Det;

    SELECT @Esp = N'E1=1/0 E2=0/0 E3=3/0 N1=3/0 N2=0/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'13 El mismo cupo otra vez: el contador queda en la cantidad nueva (3, no 5)', @Ok, @Det;

    -- 14 Reserva con ingreso (Status 3, puesto a mano: no se llama al SP de la puerta): no se reemplaza y sigue contando
    UPDATE dbo.SundayServiceReservation SET Status = 3, CheckedInDateTime = GETDATE() WHERE Id = @R;
    EXEC #qr_Reservar @Cupo = 'N2', @Cantidad = 1, @HoldCode = @H OUTPUT, @ConfirmCode = @C OUTPUT, @ReservationId = @R OUTPUT;
    INSERT INTO #qr_Id ( Clave, Valor ) VALUES ( 'R10', @R );
    EXEC #qr_Foto @Hist OUTPUT, @Cupos OUTPUT;
    SELECT @Esp = N'N1x2:2@- E1x1:2@0610 E2x1:2@0610 E3x3:1@0617 N2x1:2@- E1x1:1@0610 a2:N1x1:2@- N1x2:2@- N1x3:3@- N2x1:1@-',
           @Det = N'hold ' + ISNULL( CAST( @H AS NVARCHAR(10) ), N'NULL' ) + N', confirmar ' + ISNULL( CAST( @C AS NVARCHAR(10) ), N'NULL' ) + N'; historial «' + @Hist + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @H = 1 AND @C = 1 AND @Hist = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'14 Reserva con ingreso (Status 3): una normal nueva no la cancela', @Ok, @Det;

    SELECT @Esp = N'E1=1/0 E2=0/0 E3=3/0 N1=3/0 N2=1/0', @Det = N'cupos «' + @Cupos + N'», esperado «' + @Esp + N'»';
    SET @Ok = CASE WHEN @Cupos = @Esp THEN 1 ELSE 0 END;
    EXEC #qr_Check N'14 Reserva con ingreso: su cupo la sigue contando', @Ok, @Det;

    EXEC #qr_Contadores N'14 Contadores guardados = reservas y holds reales (final de los casos de reserva)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err5 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'12-14 Fusión, mismo cupo, ingreso: excepción inesperada', 0, @Err5;
END CATCH;
GO

/* ---- 15: SpecialDate — consistencia y llenado de reservas anteriores al script ---- */
BEGIN TRY
    DECLARE @Ok BIT, @Det NVARCHAR(2000), @n INT, @n2 INT;
    DECLARE @Persona INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' );
    DECLARE @Alias1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Alias1' );
    DECLARE @N1 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'N1' );
    DECLARE @E3 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'E3' );

    -- Todas las reservas de la persona de prueba: especial <=> SpecialDate = fecha del cupo; normal <=> NULL.
    SELECT @n = COUNT(*)
    FROM dbo.SundayServiceReservation r
    INNER JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId
    OUTER APPLY ( SELECT 1 AS EsEspecial FROM dbo.[Schedule] sch INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
                  WHERE sch.Id = s.ScheduleId AND cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F' ) e
    WHERE r.PersonId = @Persona
        AND ( ( e.EsEspecial = 1 AND ( r.SpecialDate IS NULL OR r.SpecialDate <> s.OccurrenceDate ) )
            OR ( e.EsEspecial IS NULL AND r.SpecialDate IS NOT NULL ) );
    SET @Ok = CASE WHEN @n = 0 THEN 1 ELSE 0 END;
    SET @Det = CAST( @n AS NVARCHAR(10) ) + N' reservas de prueba con SpecialDate que no corresponde a su cupo';
    EXEC #qr_Check N'15 SpecialDate: todas las reservas hechas por el SP tienen el grupo de su cupo', @Ok, @Det;

    SELECT @n = COUNT(*) FROM dbo.SundayServiceReservation r
    WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @Persona ) AND r.PersonId <> @Persona;
    SET @Ok = CASE WHEN @n = 0 THEN 1 ELSE 0 END;
    EXEC #qr_Check N'15 Doble escritura: todas las reservas de sus alias llevan el PersonId de la persona', @Ok;

    -- Reservas «anteriores al script»: SpecialDate NULL en un cupo especial (y una normal, que no debe cambiar).
    INSERT INTO dbo.SundayServiceReservation ( SlotId, PersonId, PersonAliasId, Quantity, ReservationCode, Status, SpecialDate )
    VALUES ( @E3, @Persona, @Alias1, 1, 'ZZQRT006', 2, NULL ),
           ( @N1, @Persona, @Alias1, 1, 'ZZQRT007', 2, NULL );

    -- La misma sentencia del paso 2 de QREVENT_SundayService_ReservasEspeciales.sql, limitada a la persona de prueba.
    UPDATE r
    SET r.SpecialDate = s.OccurrenceDate
    FROM dbo.SundayServiceReservation r
    INNER JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId
    INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
    INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
    WHERE cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F'
        AND r.SpecialDate IS NULL
        AND r.PersonId = @Persona;
    SET @n = @@ROWCOUNT;

    SET @Ok = CASE WHEN @n = 1
                        AND EXISTS ( SELECT 1 FROM dbo.SundayServiceReservation WHERE ReservationCode = 'ZZQRT006' AND SpecialDate = '2027-06-17' )
                        AND EXISTS ( SELECT 1 FROM dbo.SundayServiceReservation WHERE ReservationCode = 'ZZQRT007' AND SpecialDate IS NULL )
                   THEN 1 ELSE 0 END;
    SET @Det = CAST( @n AS NVARCHAR(10) ) + N' filas marcadas (se esperaba 1)';
    EXEC #qr_Check N'15 Llenado de reservas viejas: marca la del cupo especial con su fecha y no toca la normal', @Ok, @Det;

    UPDATE r
    SET r.SpecialDate = s.OccurrenceDate
    FROM dbo.SundayServiceReservation r
    INNER JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId
    INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
    INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
    WHERE cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F'
        AND r.SpecialDate IS NULL
        AND r.PersonId = @Persona;
    SET @n2 = @@ROWCOUNT;
    SET @Ok = CASE WHEN @n2 = 0 THEN 1 ELSE 0 END;
    SET @Det = CAST( @n2 AS NVARCHAR(10) ) + N' filas marcadas en la segunda pasada';
    EXEC #qr_Check N'15 Llenado de reservas viejas: correrlo otra vez no cambia nada', @Ok, @Det;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err6 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'15 SpecialDate: excepción inesperada', 0, @Err6;
END CATCH;
GO

/* ---- 16: las expresiones SQL que arma el código C# -------------------------------
   Copia literal de lo que devuelven SundayServiceCapacityAdmin.OfferedInAppSqlCondition( ctx, "s", "@Today" )
   e IsSpecialSqlExpression( "s" ) con los dos scripts corridos. Las pruebas unitarias
   (Rock.Tests.VidaReal, SundayServiceCapacityAdminTests) fijan ese texto: si allá cambia, cambiarlo aquí.
   Se evalúa con un «hoy» simulado: ningún cupo de prueba llega a ofrecerse de verdad en la app. */
BEGIN TRY
    DECLARE @Ok BIT, @Det NVARCHAR(2000), @Sql NVARCHAR(MAX), @Obtenido NVARCHAR(200), @Esperado NVARCHAR(200);
    DECLARE @E2 INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'E2' );

    IF COL_LENGTH( N'dbo.SundayServiceSlot', N'ShowInApp' ) IS NULL
        PRINT N'  AVISO  16 no se corre: falta QREVENT_SundayService_SlotSettings.sql (columna ShowInApp).';
    ELSE
    BEGIN
        -- E1: fecha propia 1-may. E2: fecha propia 1-may pero oculto. E3 y N1: sin fecha propia (6 días antes).
        UPDATE dbo.SundayServiceSlot SET AppVisibleFromDate = '2027-05-01' WHERE Id IN ( SELECT Valor FROM #qr_Id WHERE Clave IN ( 'E1', 'E2' ) );
        EXEC sp_executesql N'UPDATE dbo.SundayServiceSlot SET ShowInApp = 0 WHERE Id = @Id', N'@Id INT', @Id = @E2;

        SET @Sql = N'
SELECT @Res = LTRIM( ISNULL( (
    SELECT N'' '' + k.Clave + N''@'' + RIGHT( CONVERT( CHAR(8), d.Hoy, 112 ), 4 ) + N''=''
        + CASE WHEN ( CAST( ISNULL( s.ShowInApp, 1 ) AS bit ) = 1 AND COALESCE( s.AppVisibleFromDate, DATEADD( DAY, -6, s.OccurrenceDate ) ) <= d.Hoy ) THEN N''1'' ELSE N''0'' END
    FROM ( VALUES ( ''E1'', CAST( ''2027-04-30'' AS DATE ), 1 ), ( ''E1'', ''2027-05-01'', 2 ),
                  ( ''E2'', ''2027-06-10'', 3 ),
                  ( ''E3'', ''2027-06-10'', 4 ), ( ''E3'', ''2027-06-11'', 5 ),
                  ( ''N1'', ''2027-05-30'', 6 ), ( ''N1'', ''2027-05-31'', 7 ) ) d ( Clave, Hoy, Orden )
    INNER JOIN #qr_Id k ON k.Clave = d.Clave
    INNER JOIN dbo.SundayServiceSlot s ON s.Id = k.Valor
    ORDER BY d.Orden
    FOR XML PATH( '''' ), TYPE ).value( ''.'', ''NVARCHAR(200)'' ), N'''' ) );';
        EXEC sp_executesql @Sql, N'@Res NVARCHAR(200) OUTPUT', @Res = @Obtenido OUTPUT;

        SET @Esperado = N'E1@0430=0 E1@0501=1 E2@0610=0 E3@0610=0 E3@0611=1 N1@0530=0 N1@0531=1';
        SET @Ok = CASE WHEN @Obtenido = @Esperado THEN 1 ELSE 0 END;
        SET @Det = N'obtenido «' + ISNULL( @Obtenido, N'NULL' ) + N'», esperado «' + @Esperado + N'»';
        EXEC #qr_Check N'16 «Aparece en la app desde»: fecha propia, 6 días antes sin fecha, y oculto nunca', @Ok, @Det;

        UPDATE dbo.SundayServiceSlot SET AppVisibleFromDate = NULL WHERE Id IN ( SELECT Valor FROM #qr_Id WHERE Clave IN ( 'E1', 'E2' ) );
        EXEC sp_executesql N'UPDATE dbo.SundayServiceSlot SET ShowInApp = NULL WHERE Id = @Id', N'@Id INT', @Id = @E2;
    END;

    SET @Sql = N'
SELECT @Res = LTRIM( ISNULL( (
    SELECT N'' '' + k.Clave + N''=''
        + CAST( CAST( CASE WHEN EXISTS (
        SELECT 1 FROM dbo.[Schedule] xsch INNER JOIN dbo.[Category] xcat ON xcat.Id = xsch.CategoryId
        WHERE xsch.Id = s.ScheduleId AND xcat.[Guid] = @SpecialGuid ) THEN 1 ELSE 0 END AS bit ) AS NCHAR(1) )
    FROM #qr_Id k
    INNER JOIN dbo.SundayServiceSlot s ON s.Id = k.Valor
    WHERE k.Clave IN ( ''N1'', ''N2'', ''E1'', ''E2'', ''E3'' )
    ORDER BY k.Clave
    FOR XML PATH( '''' ), TYPE ).value( ''.'', ''NVARCHAR(200)'' ), N'''' ) );';
    EXEC sp_executesql @Sql, N'@SpecialGuid UNIQUEIDENTIFIER, @Res NVARCHAR(200) OUTPUT',
        @SpecialGuid = '8d391e10-1d7e-40cd-bf57-05f4d63fa89f', @Res = @Obtenido OUTPUT;

    SET @Esperado = N'E1=1 E2=1 E3=1 N1=0 N2=0';
    SET @Ok = CASE WHEN @Obtenido = @Esperado THEN 1 ELSE 0 END;
    SET @Det = N'obtenido «' + ISNULL( @Obtenido, N'NULL' ) + N'», esperado «' + @Esperado + N'»';
    EXEC #qr_Check N'16 «Es especial» del código C#: misma respuesta que el SP (horario en otra categoría o sin horario = normal)', @Ok, @Det;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err7 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE();
    EXEC #qr_Check N'16 Expresiones del código C#: excepción inesperada', 0, @Err7;
END CATCH;
GO

/* ---- Aviso (no cuenta como caso): consistencia de SpecialDate en los datos REALES ---- */
BEGIN TRY
    DECLARE @EspSinFecha INT, @NormalConFecha INT;
    DECLARE @PersonaAv INT = ( SELECT Valor FROM #qr_Id WHERE Clave = 'Persona' );

    SELECT
        @EspSinFecha = SUM( CASE WHEN e.EsEspecial = 1 AND ( r.SpecialDate IS NULL OR r.SpecialDate <> s.OccurrenceDate ) THEN 1 ELSE 0 END ),
        @NormalConFecha = SUM( CASE WHEN e.EsEspecial IS NULL AND r.SpecialDate IS NOT NULL THEN 1 ELSE 0 END )
    FROM dbo.SundayServiceReservation r
    INNER JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId
    OUTER APPLY ( SELECT 1 AS EsEspecial FROM dbo.[Schedule] sch INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
                  WHERE sch.Id = s.ScheduleId AND cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F' ) e
    WHERE r.PersonId <> ISNULL( @PersonaAv, -1 );

    IF ISNULL( @EspSinFecha, 0 ) + ISNULL( @NormalConFecha, 0 ) = 0
        PRINT N'  INFO   Datos reales: SpecialDate coincide con la categoría del horario en todas las reservas.';
    ELSE
        PRINT N'  AVISO  Datos reales: ' + CAST( ISNULL( @EspSinFecha, 0 ) AS NVARCHAR(10) ) + N' reservas en cupos especiales sin su fecha y '
            + CAST( ISNULL( @NormalConFecha, 0 ) AS NVARCHAR(10) ) + N' en cupos normales con fecha (¿SP viejo reinstalado, o un horario cambió de categoría?).';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'  AVISO  No se pudo revisar la consistencia de los datos reales: ' + ERROR_MESSAGE();
END CATCH;
GO

/* ---- Limpieza (corre aunque algún caso haya fallado) y verificación de rastros ---- */
BEGIN TRY
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;

    DECLARE @Borradas INT, @Ok BIT, @Det NVARCHAR(2000), @Quedan INT, @Antes NVARCHAR(400), @Despues NVARCHAR(400);

    EXEC #qr_Limpiar @Filas = @Borradas OUTPUT;

    SELECT @Quedan =
          ( SELECT COUNT(*) FROM dbo.Person WHERE [Guid] = 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0001' OR FirstName = N'ZZ_PRUEBA_QREVENT' )
        + ( SELECT COUNT(*) FROM dbo.PersonAlias WHERE [Guid] IN ( 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0002', 'C0FFEE00-51D5-4E57-A001-5E5E5E5E0003' ) )
        + ( SELECT COUNT(*) FROM dbo.[Schedule] WHERE [Name] LIKE N'ZZ[_]PRUEBA[_]QREVENT%' OR [Guid] LIKE 'C0FFEE00-51D5-4E57-A001-5E5E5E5E00%' )
        + ( SELECT COUNT(*) FROM dbo.[Category] WHERE [Name] LIKE N'ZZ[_]PRUEBA[_]QREVENT%' )
        + ( SELECT COUNT(*) FROM dbo.SundayServiceSlot WHERE CampusId = 990001 )
        + ( SELECT COUNT(*) FROM dbo.SundayServiceReservation WHERE ReservationCode LIKE 'ZZQRT%' )
        + ( SELECT COUNT(*) FROM dbo.SundayServiceReservation r WHERE NOT EXISTS ( SELECT 1 FROM dbo.SundayServiceSlot s WHERE s.Id = r.SlotId ) )
        + ( SELECT COUNT(*) FROM dbo.SundayServiceHold h WHERE NOT EXISTS ( SELECT 1 FROM dbo.SundayServiceSlot s WHERE s.Id = h.SlotId ) );
    SET @Ok = CASE WHEN @Quedan = 0 THEN 1 ELSE 0 END;
    SET @Det = CAST( @Quedan AS NVARCHAR(10) ) + N' filas de prueba siguen en la BD';
    EXEC #qr_Check N'90 Limpieza: no queda ninguna fila de prueba', @Ok, @Det;

    EXEC #qr_TomarHuella @Momento = 'despues';
    SELECT @Antes = Huella FROM #qr_Huella WHERE Momento = 'antes';
    SELECT @Despues = Huella FROM #qr_Huella WHERE Momento = 'despues';
    SET @Ok = CASE WHEN @Antes = @Despues THEN 1 ELSE 0 END;
    SET @Det = N'antes «' + ISNULL( @Antes, N'NULL' ) + N'», después «' + ISNULL( @Despues, N'NULL' ) + N'» (si alguien reservó en la app durante la prueba, volver a correrla)';
    EXEC #qr_Check N'90 Limpieza: reservas, cupos y holds reales quedaron idénticos (huella de las tablas)', @Ok, @Det;

    SET @Ok = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    EXEC #qr_Check N'90 No quedó ninguna transacción abierta', @Ok;

    PRINT N'         (limpieza: ' + CAST( @Borradas AS NVARCHAR(10) ) + N' filas de prueba borradas)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Err9 NVARCHAR(2000) = N'Error ' + CAST( ERROR_NUMBER() AS NVARCHAR(10) ) + N', línea ' + CAST( ERROR_LINE() AS NVARCHAR(10) ) + N': ' + ERROR_MESSAGE()
        + N' — REVISAR A MANO: buscar «ZZ_PRUEBA_QREVENT» en Person y Schedule, y cupos con CampusId 990001.';
    EXEC #qr_Check N'90 Limpieza: excepción', 0, @Err9;
END CATCH;
GO

/* ---- Resumen ----------------------------------------------------------------- */
DECLARE @Pasa INT = ( SELECT COUNT(*) FROM #qr_Res WHERE Ok = 1 );
DECLARE @Falla INT = ( SELECT COUNT(*) FROM #qr_Res WHERE Ok = 0 );

PRINT N'';
PRINT N'================================================================================';
PRINT N'  TOTAL: ' + CAST( @Pasa + @Falla AS NVARCHAR(10) ) + N' verificaciones — PASA ' + CAST( @Pasa AS NVARCHAR(10) ) + N' — FALLA ' + CAST( @Falla AS NVARCHAR(10) );
PRINT N'  ' + CASE WHEN @Falla = 0 AND @Pasa > 0 THEN N'RESULTADO: PASA' ELSE N'RESULTADO: FALLA' END;
PRINT N'================================================================================';

IF @Falla > 0
BEGIN
    SELECT Orden, Caso, Detalle FROM #qr_Res WHERE Ok = 0 ORDER BY Orden;
    RAISERROR( N'La prueba de reservas especiales tiene %d verificaciones en FALLA.', 16, 1, @Falla );
END;
GO

SET NOEXEC OFF;
GO
