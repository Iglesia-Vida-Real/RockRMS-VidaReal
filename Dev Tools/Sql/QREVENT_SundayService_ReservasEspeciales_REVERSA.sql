/*
================================================================================
  QREVENT · Sunday Service — REVERSA PARCIAL de las reservas especiales (2026-12-03)
================================================================================

  Para qué: si después de desplegar QREVENT_SundayService_ReservasEspeciales.sql las reservas fallan, vuelve a la
  regla de antes (UNA sola reserva activa por persona) SIN restaurar la BD y SIN borrar ni cambiar datos.

  Qué hace: vuelve a instalar sp_SundayServiceReservationConfirm tal como está en
  QREVENT_SundayService_PersonAlias_Step1.sql (la versión que corría en prod antes del cambio). Nada más.

  Qué NO hace (a propósito):
    · No quita las columnas AppVisibleFromDate / SpecialDate ni el índice nuevo. Con SpecialDate NULL en las
      reservas nuevas, el índice exige lo mismo que el viejo. No volver al índice viejo: las reservas pasadas
      siguen con Status = 1 (son los «No vinieron» de las métricas) y el CREATE fallaría.
    · No toca ninguna reserva, cupo ni hold.

  Después de correrlo: REINICIAR el sitio (reciclar el app pool). El DLL vuelve a preguntar al arrancar: al ver el SP
  viejo (SchemaCheck de SundayServiceCapacityAdmin exige «@SpecialDate» en el SP), la app deja de ofrecer «Reservar
  otro servicio», trata todo como un solo grupo y la fecha «Aparece en la app desde» deja de usarse (6 días antes,
  como siempre). Para volver a activar las reservas especiales: correr de nuevo ReservasEspeciales.sql y reiniciar.

  IDEMPOTENTE. Segundos. Correr fuera de horario de reservas:
    sqlcmd -S <servidor> -E -d <BD> -I -b -f 65001 -i QREVENT_SundayService_ReservasEspeciales_REVERSA.sql
  En prod: Dev Tools/Upgrade/Invoke-SqlDesdeWeb.ps1 -Archivo .\QREVENT_SundayService_ReservasEspeciales_REVERSA.sql
================================================================================
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;

IF OBJECT_ID( N'dbo.SundayServiceReservation', N'U' ) IS NULL
    OR OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm', N'P' ) IS NULL
BEGIN
    RAISERROR( N'ABORTADO: faltan la tabla de reservas o el SP de confirmar en esta BD.', 16, 1 );
    SET NOEXEC ON;
END;
GO

/* ==== Texto copiado sin cambios de QREVENT_SundayService_PersonAlias_Step1.sql (líneas 403-665) ==== */
/* ----------------------------------------------------------------------------
   sp_SundayServiceReservationConfirm
   Cambios: @PersonAliasId opcional; resolver identidad; hold por conjunto de
   alias; paso 6 cancela TODAS las activas del conjunto (no TOP 1) y recalcula
   cada slot viejo; INSERT escribe ambas columnas.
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

    DECLARE @ReservationCode VARCHAR(10) = UPPER( LEFT( REPLACE( CONVERT( VARCHAR(36), NEWID() ), '-', '' ), 8 ) );

    /* Todas las reservas activas previas de la persona (cualquiera de sus alias) */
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

        /* 6) Reservas activas previas del usuario — TODAS las de cualquier alias.
              Tras un merge la persona puede tener dos; cancelar solo una dejaría
              dos cupos ocupados para una persona. */
        INSERT INTO @OldRes ( Id, SlotId )
        SELECT r.Id, r.SlotId
        FROM dbo.SundayServiceReservation r WITH ( UPDLOCK, HOLDLOCK, ROWLOCK )
        WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
            AND r.Status = 1;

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
            ModifiedDateTime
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
            @Now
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
    SpViejo = CASE WHEN OBJECT_DEFINITION( OBJECT_ID( N'dbo.sp_SundayServiceReservationConfirm' ) ) LIKE N'%@SpecialDate%' THEN 0 ELSE 1 END,
    ReservasActivas = ( SELECT COUNT(*) FROM dbo.SundayServiceReservation WHERE Status = 1 );
-- Esperado: SpViejo = 1. ReservasActivas solo informa (no cambia). Luego reiniciar el sitio.
