/*
================================================================================
  QREVENT · Sunday Service — reservas de servicios especiales (2026-12-02)
================================================================================

  Dos cambios pedidos por Fredy Ramirez (2026-12-02):

  1. Una persona conserva su reserva del servicio NORMAL y además puede tener una
     reserva por cada FECHA de servicio especial (p. ej. una del domingo 20-dic y
     otra del jueves 24-dic). Cambiar de hora dentro del mismo grupo reemplaza:
     normal por normal, o 24-dic 13:00 por 24-dic 17:00.
       · dbo.SundayServiceReservation.SpecialDate (DATE NULL): fecha del servicio
         especial de la reserva; NULL = servicio normal. La llena el SP de confirmar.
       · Índice único UX_SundayServiceReservation_ActivePersonAliasGroup
         (PersonAliasId, SpecialDate) WHERE Status = 1. Reemplaza a
         UX_SundayServiceReservation_ActivePersonAlias (PersonAliasId). SQL Server
         trata los NULL como iguales en un índice único: una sola normal activa.
       · sp_SundayServiceReservationConfirm: el paso 6 solo cancela las activas del
         MISMO grupo que el cupo destino. Lo demás queda igual que la versión vigente
         (QREVENT_SundayService_PersonAlias_Step1.sql).

  2. dbo.SundayServiceSlot.AppVisibleFromDate (DATE NULL): fecha desde la que la app
     de reservas muestra un servicio ESPECIAL («Aparece en la app desde» en
     Configuración Domingos). NULL = ventana normal (6 días antes).

  Un servicio es «especial» si su Schedule está en la categoría
  «Servicios especiales (Reservas)», Guid 8D391E10-1D7E-40CD-BF57-05F4D63FA89F
  (SundayServiceCapacityAdmin.SpecialServiceCategoryGuid en el código).

  IDEMPOTENTE: se puede correr varias veces; la segunda no cambia nada.
  Toma segundos. Correrlo FUERA de horario de reservas (cambia el SP de confirmar).

  ORDEN DE DESPLIEGUE
    El DLL nuevo funciona CON y SIN este script (detecta las dos columnas): sin él,
    una sola reserva activa como siempre y la fecha «Aparece en la app desde»
    deshabilitada. Lo recomendado igual es: 1) este SQL, 2) DLL + bundles.

  Correr con:
    sqlcmd -S <servidor> -E -d <BD> -I -b -f 65001 -i QREVENT_SundayService_ReservasEspeciales.sql
  (-I = QUOTED_IDENTIFIER ON, las tablas tienen índices filtrados; -b = detenerse ante un error.)
  En prod, sin acceso a la VM SQL: Dev Tools/Upgrade/Invoke-SqlDesdeWeb.ps1. Si el paso del índice falla,
  un candado antes del SP impide instalarlo (no depende de -b).

  OJO: QREVENT_SundayService_PersonAlias_Step1.sql, _Hardening.sql y _StoredProcedures_DB.sql
  también crean sp_SundayServiceReservationConfirm. Correr cualquiera de ellos DESPUÉS de este
  script vuelve al SP viejo (reemplaza todas las reservas y guarda SpecialDate NULL): volver a
  correr este script a continuación.

  REVERTIR (solo si hiciera falta), SIN tocar datos:
    1. Volver al Rock.Blocks.dll y a los bundles anteriores (el código nuevo con el SP viejo
       ofrecería «Reservar otro servicio» y el SP reemplazaría igual la reserva del domingo).
    2. Volver a crear el SP con QREVENT_SundayService_PersonAlias_Step1.sql (solo la parte de
       sp_SundayServiceReservationConfirm). Desde ahí, cada reserva nueva vuelve a reemplazar
       todas las activas de la persona.
    3. Dejar las columnas y el índice nuevo: el código viejo no los usa y, con SpecialDate NULL
       en las reservas nuevas, el índice exige lo mismo que el anterior. NO volver al índice
       viejo: las reservas pasadas siguen con Status = 1 (son los «No vinieron» de las métricas),
       así que habría personas con dos y el CREATE fallaría; cerrarlas cambiaría las métricas.
================================================================================
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;

IF OBJECT_ID( N'dbo.SundayServiceSlot', N'U' ) IS NULL
    OR OBJECT_ID( N'dbo.SundayServiceReservation', N'U' ) IS NULL
    OR OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm', N'P' ) IS NULL
BEGIN
    RAISERROR( N'ABORTADO: faltan tablas o el SP de confirmar de QREVENT en esta BD.', 16, 1 );
    SET NOEXEC ON;
END;
GO

/* ---- 1) Columnas -------------------------------------------------------- */
SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRANSACTION;

IF COL_LENGTH( N'dbo.SundayServiceSlot', N'AppVisibleFromDate' ) IS NULL
BEGIN
    ALTER TABLE dbo.SundayServiceSlot ADD AppVisibleFromDate DATE NULL;
    PRINT N'Columna SundayServiceSlot.AppVisibleFromDate agregada.';
END
ELSE
    PRINT N'Columna SundayServiceSlot.AppVisibleFromDate ya existía.';

IF COL_LENGTH( N'dbo.SundayServiceReservation', N'SpecialDate' ) IS NULL
BEGIN
    ALTER TABLE dbo.SundayServiceReservation ADD SpecialDate DATE NULL;
    PRINT N'Columna SundayServiceReservation.SpecialDate agregada.';
END
ELSE
    PRINT N'Columna SundayServiceReservation.SpecialDate ya existía.';

COMMIT TRANSACTION;
GO

/* ---- 2) Reservas que ya existen en servicios especiales + índice ---------- */
-- Lote aparte: en el lote del ALTER ADD las columnas todavía no existen para el compilador.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;

BEGIN TRANSACTION;

DECLARE @Marcadas INT;

UPDATE r
SET r.SpecialDate = s.OccurrenceDate
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId
INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
WHERE cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F'
    AND r.SpecialDate IS NULL;

SET @Marcadas = @@ROWCOUNT;
PRINT N'Reservas de servicios especiales marcadas con su fecha: ' + CAST( @Marcadas AS NVARCHAR(10) ) + N'.';

-- El índice nuevo es menos estricto que el viejo: se crea primero y luego se quita el viejo.
IF NOT EXISTS ( SELECT 1 FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAliasGroup'
                    AND object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) )
BEGIN
    CREATE UNIQUE NONCLUSTERED INDEX UX_SundayServiceReservation_ActivePersonAliasGroup
        ON dbo.SundayServiceReservation ( PersonAliasId, SpecialDate )
        WHERE Status = 1;
    PRINT N'Índice UX_SundayServiceReservation_ActivePersonAliasGroup creado.';
END
ELSE
    PRINT N'Índice UX_SundayServiceReservation_ActivePersonAliasGroup ya existía.';

IF EXISTS ( SELECT 1 FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAlias'
                AND object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) )
BEGIN
    DROP INDEX UX_SundayServiceReservation_ActivePersonAlias ON dbo.SundayServiceReservation;
    PRINT N'Índice viejo UX_SundayServiceReservation_ActivePersonAlias quitado.';
END
ELSE
    PRINT N'Índice viejo UX_SundayServiceReservation_ActivePersonAlias ya no estaba.';

COMMIT TRANSACTION;
GO

/* Candado: si el paso 2 falló, NO se instala el SP nuevo (con el índice viejo, reservar un especial
   teniendo la normal chocaría con -99). SET NOEXEC ON salta todo lo que sigue. */
IF NOT EXISTS ( SELECT 1 FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAliasGroup'
                    AND object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) )
    OR EXISTS ( SELECT 1 FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAlias'
                    AND object_id = OBJECT_ID( N'dbo.SundayServiceReservation' ) )
BEGIN
    RAISERROR( N'ABORTADO: el índice de reservas no quedó cambiado (paso 2). El SP de confirmar NO se modificó.', 16, 1 );
    SET NOEXEC ON;
END;
GO

/* ---- 3) SP de confirmar: reemplaza solo dentro del mismo grupo ------------ */
/* ----------------------------------------------------------------------------
   sp_SundayServiceReservationConfirm
   Cambios: @PersonAliasId opcional; resolver identidad; hold por conjunto de
   alias; paso 6 cancela TODAS las activas del conjunto (no TOP 1) y recalcula
   cada slot viejo; INSERT escribe ambas columnas.
   2026-12-02: grupos de reemplazo. Normal (SpecialDate NULL) o fecha especial:
   el paso 6 solo cancela las activas del MISMO grupo que el cupo destino y el
   INSERT guarda SpecialDate.
   Orden de locks: Slot -> Hold -> Reservation (sin cambio).
---------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_SundayServiceReservationConfirm
    @PersonId               INT = NULL,
    @HoldToken              UNIQUEIDENTIFIER,
    @ForceReplaceExisting   BIT = 1,
    @PersonAliasId          INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    /* Resolver identidad */
    IF ( @PersonAliasId IS NOT NULL )
        SELECT @PersonId = pa.PersonId FROM dbo.PersonAlias pa WHERE pa.Id = @PersonAliasId;
    ELSE IF ( @PersonId IS NOT NULL )
        SELECT @PersonAliasId = p.PrimaryAliasId FROM dbo.Person p WHERE p.Id = @PersonId;

    IF ( @PersonId IS NULL OR @PersonAliasId IS NULL )
    BEGIN
        SELECT
            ResultCode = -98,
            ReservationId = CAST( NULL AS INT ),
            ReservationCode = CAST( NULL AS VARCHAR(10) );
        RETURN;
    END;

    DECLARE @Now DATETIME = GETDATE();

    DECLARE @HoldId INT;
    DECLARE @SlotId INT;
    DECLARE @Qty INT;

    DECLARE @Capacity INT;
    DECLARE @ReservedCount INT;
    DECLARE @HoldCount INT;
    DECLARE @Available INT;

    DECLARE @NewReservationId INT;

    /* Grupo de reemplazo del cupo destino: NULL = normal; fecha = servicio especial */
    DECLARE @SpecialDate DATE;

    DECLARE @ReservationCode VARCHAR(10) = UPPER( LEFT( REPLACE( CONVERT( VARCHAR(36), NEWID() ), '-', '' ), 8 ) );

    /* Reservas activas previas de la persona en el mismo grupo (cualquiera de sus alias) */
    DECLARE @OldRes TABLE ( Id INT PRIMARY KEY, SlotId INT NOT NULL );

    BEGIN TRY
        BEGIN TRANSACTION;

        /* 1) Localizar el hold SIN lock, solo para conocer el SlotId */
        SELECT TOP ( 1 )
            @SlotId = h.SlotId
        FROM dbo.SundayServiceHold h
        WHERE h.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
            AND h.HoldToken = @HoldToken
            AND h.ExpiresDateTime > @Now;

        IF ( @SlotId IS NULL )
        BEGIN
            ROLLBACK TRANSACTION;
            SELECT
                ResultCode = -1,
                ReservationId = CAST( NULL AS INT ),
                ReservationCode = CAST( NULL AS VARCHAR(10) );
            RETURN;
        END;

        /* 2) Lock del slot destino PRIMERO (mismo orden que HoldUpsert) */
        SELECT TOP ( 1 )
            @Capacity = s.Capacity,
            @ReservedCount = s.ReservedCount
        FROM dbo.SundayServiceSlot s WITH ( UPDLOCK, HOLDLOCK, ROWLOCK )
        WHERE s.Id = @SlotId
            AND s.IsActive = 1;

        IF ( @Capacity IS NULL )
        BEGIN
            ROLLBACK TRANSACTION;
            SELECT
                ResultCode = -2,
                ReservationId = CAST( NULL AS INT ),
                ReservationCode = CAST( NULL AS VARCHAR(10) );
            RETURN;
        END;

        /* 2b) Grupo del cupo destino (el slot ya está bloqueado) */
        SELECT @SpecialDate = s.OccurrenceDate
        FROM dbo.SundayServiceSlot s
        INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
        INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
        WHERE s.Id = @SlotId
            AND cat.[Guid] = '8D391E10-1D7E-40CD-BF57-05F4D63FA89F';

        /* 3) Revalidar el hold bajo lock (pudo expirar o cambiar entre 1 y 2) */
        SELECT TOP ( 1 )
            @HoldId = h.Id,
            @Qty = h.Quantity
        FROM dbo.SundayServiceHold h WITH ( UPDLOCK, HOLDLOCK, ROWLOCK )
        WHERE h.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
            AND h.HoldToken = @HoldToken
            AND h.SlotId = @SlotId
            AND h.ExpiresDateTime > @Now;

        IF ( @HoldId IS NULL )
        BEGIN
            ROLLBACK TRANSACTION;
            SELECT
                ResultCode = -1,
                ReservationId = CAST( NULL AS INT ),
                ReservationCode = CAST( NULL AS VARCHAR(10) );
            RETURN;
        END;

        /* 4) Limpiar holds expirados del slot destino */
        DELETE h
        FROM dbo.SundayServiceHold h
        WHERE h.SlotId = @SlotId
            AND h.ExpiresDateTime <= @Now;

        /* 5) Disponibilidad (sin contar el propio hold del usuario) */
        SELECT
            @HoldCount = ISNULL( SUM( h.Quantity ), 0 )
        FROM dbo.SundayServiceHold h
        WHERE h.SlotId = @SlotId
            AND h.ExpiresDateTime > @Now;

        SET @Available = @Capacity - @ReservedCount - ( @HoldCount - @Qty );

        IF ( @Qty > @Available )
        BEGIN
            UPDATE s
            SET
                s.HoldCount = @HoldCount,
                s.ModifiedDateTime = @Now
            FROM dbo.SundayServiceSlot s
            WHERE s.Id = @SlotId;

            COMMIT TRANSACTION;

            SELECT
                ResultCode = 0,
                ReservationId = CAST( NULL AS INT ),
                ReservationCode = CAST( NULL AS VARCHAR(10) );
            RETURN;
        END;

        /* 6) Reservas activas previas del usuario en el MISMO grupo, de cualquier
              alias. Tras un merge la persona puede tener dos; cancelar solo una
              dejaría dos cupos ocupados para una persona. La reserva de otro grupo
              (normal frente a especial, u otra fecha especial) no se toca. */
        INSERT INTO @OldRes ( Id, SlotId )
        SELECT r.Id, r.SlotId
        FROM dbo.SundayServiceReservation r WITH ( UPDLOCK, HOLDLOCK, ROWLOCK )
        WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
            AND r.Status = 1
            AND ( r.SpecialDate = @SpecialDate OR ( r.SpecialDate IS NULL AND @SpecialDate IS NULL ) );

        IF ( EXISTS ( SELECT 1 FROM @OldRes ) AND @ForceReplaceExisting = 0 )
        BEGIN
            ROLLBACK TRANSACTION;
            SELECT
                ResultCode = -3,
                ReservationId = CAST( NULL AS INT ),
                ReservationCode = CAST( NULL AS VARCHAR(10) );
            RETURN;
        END;

        IF EXISTS ( SELECT 1 FROM @OldRes )
        BEGIN
            UPDATE r
            SET
                r.Status = 2,
                r.ModifiedDateTime = @Now
            FROM dbo.SundayServiceReservation r
            JOIN @OldRes o ON o.Id = r.Id;

            /* Recalcular cada slot viejo distinto del destino (el destino se
               recalcula en el paso 9). Misma fórmula de siempre: Status IN (1,3). */
            UPDATE s
            SET
                s.ReservedCount = ISNULL( x.Real, 0 ),
                s.ModifiedDateTime = @Now
            FROM dbo.SundayServiceSlot s
            JOIN ( SELECT DISTINCT SlotId FROM @OldRes WHERE SlotId <> @SlotId ) o ON o.SlotId = s.Id
            OUTER APPLY (
                SELECT SUM( r.Quantity ) AS Real
                FROM dbo.SundayServiceReservation r
                WHERE r.SlotId = s.Id
                    AND r.Status IN ( 1, 3 )
            ) x;
        END;

        /* 7) Insertar reserva nueva */
        INSERT INTO dbo.SundayServiceReservation
        (
            SlotId,
            PersonId,
            PersonAliasId,
            Quantity,
            ReservationCode,
            Status,
            CheckedInDateTime,
            CheckedInByPersonAliasId,
            CreatedDateTime,
            ModifiedDateTime,
            SpecialDate
        )
        VALUES
        (
            @SlotId,
            @PersonId,
            @PersonAliasId,
            @Qty,
            @ReservationCode,
            1,
            NULL,
            NULL,
            @Now,
            @Now,
            @SpecialDate
        );

        SET @NewReservationId = SCOPE_IDENTITY();

        /* 8) Consumir el hold */
        DELETE h
        FROM dbo.SundayServiceHold h
        WHERE h.Id = @HoldId;

        /* 9) Recalcular contadores del slot destino */
        SELECT
            @ReservedCount = ISNULL( SUM( r.Quantity ), 0 )
        FROM dbo.SundayServiceReservation r
        WHERE r.SlotId = @SlotId
            AND r.Status IN ( 1, 3 );

        SELECT
            @HoldCount = ISNULL( SUM( h.Quantity ), 0 )
        FROM dbo.SundayServiceHold h
        WHERE h.SlotId = @SlotId
            AND h.ExpiresDateTime > @Now;

        UPDATE s
        SET
            s.ReservedCount = @ReservedCount,
            s.HoldCount = @HoldCount,
            s.ModifiedDateTime = @Now
        FROM dbo.SundayServiceSlot s
        WHERE s.Id = @SlotId;

        COMMIT TRANSACTION;

        SELECT
            ResultCode = 1,
            ReservationId = @NewReservationId,
            ReservationCode = @ReservationCode;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;

        SELECT
            ResultCode = -99,
            ReservationId = CAST( NULL AS INT ),
            ReservationCode = CAST( NULL AS VARCHAR(10) ),
            ErrorMessage = ERROR_MESSAGE();
    END CATCH;
END;
GO

/* ---- Verificación --------------------------------------------------------- */
SET NOCOUNT ON;
SELECT
    ColumnaAparece      = CASE WHEN COL_LENGTH( N'dbo.SundayServiceSlot', N'AppVisibleFromDate' ) IS NULL THEN 0 ELSE 1 END,
    ColumnaFechaEspecial = CASE WHEN COL_LENGTH( N'dbo.SundayServiceReservation', N'SpecialDate' ) IS NULL THEN 0 ELSE 1 END,
    IndiceNuevo         = ( SELECT COUNT(*) FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAliasGroup' ),
    IndiceViejo         = ( SELECT COUNT(*) FROM sys.indexes WHERE name = N'UX_SundayServiceReservation_ActivePersonAlias' ),
    SpConGrupos         = CASE WHEN OBJECT_DEFINITION( OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm' ) ) LIKE N'%@SpecialDate%' THEN 1 ELSE 0 END;
-- Esperado: 1, 1, 1, 0, 1.
