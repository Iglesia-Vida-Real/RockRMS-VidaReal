using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Data.SqlClient;
using System.Globalization;
using System.Linq;
using System.Threading.Tasks;

using Rock;
using Rock.RealTime;
using Rock.Attribute;
using Rock.Blocks;
using Rock.Data;
using Rock.Model;
using Rock.Transactions;
using Rock.ViewModels.Utility;
using Rock.Web.Cache;

namespace Rock.Blocks.QREVENT
{
    /// <summary>
    /// Bloque de Obsidian para el registro de servicios dominicales.
    /// Permite a los usuarios reservar lugares en servicios con un sistema de hold temporal
    /// y confirmación de reserva mediante código QR.
    /// </summary>
    [DisplayName( "Sunday Service Registration" )]
    [Category( "Custom" )]
    [Description( "Registro de servicios dominicales con hold temporal y confirmación de reserva (QR)." )]

    [WorkflowTypeField(
        "Confirmation Workflow",
        Key = AttributeKey.ConfirmationWorkflow,
        Description = "Workflow opcional que se lanza al confirmar una reserva. Recibe los atributos: Persona (Person), CodigoReserva (Text), ReservationId (Integer), EsReemplazo (Boolean).",
        AllowMultiple = false,
        IsRequired = false,
        Order = 0 )]

    [CustomDropdownListField(
        "Qué servicios muestra",
        Key = AttributeKey.ReservationMode,
        Description = "Todos = domingos y servicios especiales en esta página (como hasta el 2026-12-09). Solo domingos = la semana normal y los especiales que caen en sábado o domingo. Solo servicios especiales = los especiales de lunes a viernes (Navidad, Año Nuevo). Cada página muestra, cancela y da el QR solo de sus propias reservas.",
        ListSource = ReservationModes.All + "^Todos," + ReservationModes.Sunday + "^Solo domingos," + ReservationModes.Special + "^Solo servicios especiales",
        IsRequired = false,
        DefaultValue = ReservationModes.All,
        Order = 1 )]

    public class SundayServiceRegistration : RockBlockType
    {
        #region Properties

        /// <summary>
        /// Código de cultura para formateo de fechas en español de Guatemala.
        /// </summary>
        private static readonly CultureInfo SpanishCulture = new CultureInfo( "es-GT" );

        /// <summary>
        /// Cantidad máxima de reservas permitidas por persona.
        /// </summary>
        private const int MaxQuantityPerReservation = 8;

        /// <summary>
        /// Minutos de hold permitidos desde servidor.
        /// </summary>
        private const int DefaultHoldMinutes = 2;

        /// <summary>
        /// Tope server-side para evitar holds demasiado largos por requests manuales.
        /// </summary>
        private const int MaxHoldMinutes = 3;

        // Corte de la reserva: el horario deja de poder reservarse C minutos despues de su
        // hora de inicio. Hasta 2026-11-20 era fijo ( 80 = 1 h 20 min ); desde entonces es
        // POR CUPO ( columna SundayServiceSlot.CheckInClosesMinutesAfter, NULL = 80 ) y es el
        // MISMO valor con el que el escaner cierra la puerta: asi nunca se emite una reserva
        // cuyo QR la puerta vaya a rechazar. Valores y deteccion de la columna en
        // SundayServiceCapacityAdmin ( DefaultDoorClosesMinutesAfter / DoorClosesSqlExpression ).

        /// <summary>
        /// Minutos que la tarjeta «¡Bienvenido!» permanece visible despues del check-in.
        /// El servidor no devuelve check-ins mas viejos que esto (cubre recargas) y la
        /// pagina la oculta sola al vencer si quedo abierta. Una sola fuente:
        /// <see cref="SundayServiceTopic.WelcomeVisibleMinutes"/>.
        /// </summary>
        private const int WelcomeVisibleMinutes = SundayServiceTopic.WelcomeVisibleMinutes;

        private string _reservationMode;

        /// <summary>
        /// Qué servicios reserva esta instancia del bloque (atributo «Qué servicios muestra»). Vacío o
        /// desconocido = <see cref="ReservationModes.All"/>, el comportamiento de antes del 2026-12-09.
        /// Sin el script de reservas especiales (BD de dev vieja o reversa) todo es un solo grupo de reemplazo y una
        /// página de un solo tipo dejaría a la persona sin salida (o reemplazaría la reserva de la otra página):
        /// entonces se comporta como Todos.
        /// </summary>
        private string ReservationMode
        {
            get
            {
                if ( _reservationMode == null )
                {
                    var mode = ReservationModes.Normalize( GetAttributeValue( AttributeKey.ReservationMode ) );

                    if ( mode != ReservationModes.All )
                    {
                        using ( var rockContext = new RockContext() )
                        {
                            if ( !SundayServiceCapacityAdmin.SpecialReservationsColumnsExist( rockContext ) )
                            {
                                mode = ReservationModes.All;
                            }
                        }
                    }

                    _reservationMode = mode;
                }

                return _reservationMode;
            }
        }

        #endregion

        #region Initialization

        /// <summary>
        /// Obtiene la configuración inicial del bloque para el cliente Obsidian.
        /// Incluye información del usuario, campus disponibles y reserva activa si existe.
        /// </summary>
        /// <returns>
        /// Un <see cref="InitBag"/> con el estado inicial del bloque.
        /// </returns>
        public override object GetObsidianBlockInitialization()
        {
            var currentPerson = RequestContext?.CurrentPerson;

            // Si el usuario no está autenticado, retornar estado de no logueado
            if ( currentPerson == null )
            {
                return new InitBag
                {
                    notLogged = true,
                    statusHtml = "",
                    campuses = new List<CampusOptionBag>(),
                    activeReservations = new List<ActiveReservationBag>(),
                    reservationMode = ReservationMode
                };
            }

            using ( var rockContext = new RockContext() )
            {
                var campuses = GetCampusOptionsWithAvailability( RockDateTime.Today );
                var state = GetReservationState( rockContext, currentPerson.Id );

                return new InitBag
                {
                    todayCheckIn = GetTodayCheckInInternal( rockContext, currentPerson ),
                    notLogged = false,
                    statusHtml = "",
                    campuses = campuses,
                    activeReservations = state.activeReservations,
                    canReserveAnother = state.canReserveAnother,
                    separateSpecialReservations = state.separateSpecialReservations,
                    reservationMode = ReservationMode
                };
            }
        }

        #endregion

        #region Block Actions

        /// <summary>
        /// Obtiene los slots que la app ofrece hoy en el campus: los de los próximos días (ventana
        /// de omisión) y los servicios especiales cuya fecha «Visible en la app desde» ya llegó.
        /// </summary>
        /// <param name="bag">Datos de la solicitud con el ID del campus.</param>
        /// <returns>
        /// Lista de días con sus respectivos slots disponibles.
        /// Códigos de resultado:
        /// - 200 OK: Operación exitosa con los slots.
        /// - 400 Bad Request: Parámetros inválidos o usuario no autenticado.
        /// </returns>
        [BlockAction( "GetWeekSlots" )]
        public BlockActionResult GetWeekSlots( GetWeekSlotsRequestBag bag )
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            if ( bag == null || bag.campusId <= 0 )
            {
                return ActionBadRequest( "Campus inválido." );
            }

            using ( var rockContext = new RockContext() )
            {
                var rows = GetWeekSlotsRows( rockContext, bag.campusId, RockDateTime.Today );

                // Mapear filas de BD a objetos SlotBag calculando disponibilidad
                var mapped = rows.Select( r =>
                {
                    var available = r.Capacity - r.ReservedCount - r.HoldCount;
                    if ( available < 0 )
                    {
                        available = 0;
                    }

                    return new SlotBag
                    {
                        slotId = r.SlotId,
                        campusId = r.CampusId,
                        occurrenceDate = r.OccurrenceDate.ToString( "yyyy-MM-dd" ),
                        scheduleId = r.ScheduleId,
                        scheduleName = r.ScheduleName ?? ( r.ScheduleId.HasValue ? ( "Schedule " + r.ScheduleId.Value ) : "Horario" ),
                        capacity = r.Capacity,
                        reservedCount = r.ReservedCount,
                        holdCount = r.HoldCount,
                        available = available,
                        isAvailable = available > 0,
                        isSpecial = r.IsSpecial
                    };
                } ).ToList();

                // Agrupar slots por fecha y formatear para el cliente
                var days = mapped
                    .GroupBy( x => x.occurrenceDate )
                    .OrderBy( g => g.Key )
                    .Select( g =>
                    {
                        DateTime d;
                        DateTime.TryParse( g.Key, out d );

                        return new DaySlotsBag
                        {
                            occurrenceDate = g.Key,
                            occurrenceDateText = d != DateTime.MinValue
                                ? d.ToString( "dddd, dd MMM yyyy", SpanishCulture )
                                : g.Key,
                            slots = g
                                .OrderByDescending( x => x.isAvailable )
                                .ThenBy( x => x.scheduleName )
                                .ToList()
                        };
                    } )
                    .ToList();

                return ActionOk( new GetWeekSlotsResponseBag
                {
                    days = days
                } );
            }
        }

        /// <summary>
        /// Crea o actualiza un hold temporal para un slot específico.
        /// El hold reserva temporalmente los lugares mientras el usuario confirma.
        /// </summary>
        /// <param name="bag">Datos de la solicitud incluyendo campus, fecha, horario y cantidad.</param>
        /// <returns>
        /// Resultado del hold con token de confirmación.
        /// Códigos de resultado:
        /// - 1: Éxito, hold creado/actualizado.
        /// - 0: No hay suficiente capacidad.
        /// - -1: Slot no encontrado.
        /// - -4: El horario ya cerró (pasó más de 1 h 20 min de su hora de inicio).
        /// - -6: El horario es de la otra página (domingos / servicios especiales, ver ReservationModes).
        /// - -5: Ya tiene check-in dentro de la ventana de bienvenida; no puede reservar todavía.
        /// - -99: Error inesperado.
        /// </returns>
        [BlockAction( "HoldUpsert" )]
        public BlockActionResult HoldUpsert( HoldUpsertRequestBag bag )
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            if ( bag == null || bag.campusId <= 0 || bag.scheduleId <= 0 || bag.occurrenceDate.IsNullOrWhiteSpace() )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            // Validar y limitar la cantidad de reservas
            var qty = bag.quantity;
            if ( qty < 1 )
            {
                qty = 1;
            }

            if ( qty > MaxQuantityPerReservation )
            {
                qty = MaxQuantityPerReservation;
            }

            // Parsear la fecha de ocurrencia
            DateTime date;
            if ( !DateTime.TryParse( bag.occurrenceDate, out date ) )
            {
                return ActionBadRequest( "Fecha inválida." );
            }

            var occ = date.Date;
            var holdMinutes = bag.holdMinutes > 0
                ? Math.Min( bag.holdMinutes, MaxHoldMinutes )
                : DefaultHoldMinutes;

            using ( var rockContext = new RockContext() )
            {
                // Acaba de entrar al servicio: durante la ventana de bienvenida no
                // aparta lugares de otro horario.
                if ( HasRecentCheckIn( rockContext, currentPerson.Id ) )
                {
                    return ActionOk( new HoldUpsertResponseBag
                    {
                        resultCode = -5,
                        holdToken = "",
                        availableAfter = 0,
                        holdSeconds = holdMinutes * 60
                    } );
                }

                // El horario pudo cerrar mientras la pantalla estaba abierta.
                if ( IsScheduleClosedForOccurrence( rockContext, bag.campusId, bag.scheduleId, occ ) )
                {
                    return ActionOk( new HoldUpsertResponseBag
                    {
                        resultCode = -4,
                        holdToken = "",
                        availableAfter = 0,
                        holdSeconds = holdMinutes * 60
                    } );
                }

                // Servicio de la otra página (domingos / especiales): esta página no lo reserva.
                if ( IsSlotFromOtherPage( rockContext, bag.campusId, bag.scheduleId, occ ) )
                {
                    return ActionOk( new HoldUpsertResponseBag
                    {
                        resultCode = -6,
                        holdToken = "",
                        availableAfter = 0,
                        holdSeconds = holdMinutes * 60
                    } );
                }

                var pCampus = new SqlParameter( "@CampusId", bag.campusId );
                var pOcc = new SqlParameter( "@OccurrenceDate", occ );
                var pSchedule = new SqlParameter( "@ScheduleId", bag.scheduleId );
                // Identidad por PersonAliasId: sobrevive al merge de personas.
                // PersonId se sigue pasando para que el SP escriba ambas columnas
                // mientras dure la transicion (Step1 -> Step2).
                var pPerson = new SqlParameter( "@PersonId", currentPerson.Id );
                var pPersonAlias = new SqlParameter( "@PersonAliasId", ( object ) currentPerson.PrimaryAliasId ?? DBNull.Value );
                var pQty = new SqlParameter( "@Quantity", qty );
                var pHoldMin = new SqlParameter( "@HoldMinutes", holdMinutes );

                var sql = @"
EXEC dbo.sp_SundayServiceHoldUpsert
    @CampusId = @CampusId,
    @OccurrenceDate = @OccurrenceDate,
    @ScheduleId = @ScheduleId,
    @PersonId = @PersonId,
    @Quantity = @Quantity,
    @HoldMinutes = @HoldMinutes,
    @PersonAliasId = @PersonAliasId";

                var row = rockContext.Database
                    .SqlQuery<HoldUpsertResultRow>( sql, pCampus, pOcc, pSchedule, pPerson, pQty, pHoldMin, pPersonAlias )
                    .FirstOrDefault();

                if ( row == null )
                {
                    return ActionOk( new HoldUpsertResponseBag
                    {
                        resultCode = -99,
                        holdToken = "",
                        availableAfter = 0,
                        holdSeconds = holdMinutes * 60
                    } );
                }

                return ActionOk( new HoldUpsertResponseBag
                {
                    resultCode = row.ResultCode,
                    holdToken = row.HoldToken.HasValue ? row.HoldToken.Value.ToString() : "",
                    availableAfter = row.AvailableAfter,
                    holdSeconds = holdMinutes * 60
                } );
            }
        }

        /// <summary>
        /// Confirma una reserva a partir de un hold temporal previo.
        /// Convierte el hold en una reserva permanente con código QR.
        /// </summary>
        /// <param name="bag">Datos de la solicitud con el token del hold.</param>
        /// <returns>
        /// Resultado de la confirmación con código de reserva.
        /// Códigos de resultado:
        /// - 1: Éxito, reserva confirmada.
        /// - 0: Hold expirado o inválido.
        /// - -1: Hold no encontrado.
        /// - -2 / -3: Ya existe una reserva activa en el mismo grupo (normal o la misma fecha especial)
        ///   o no se pudo reemplazar la existente. Las de otros grupos no se tocan.
        /// - -4: El horario ya cerró (pasó más de 1 h 20 min de su hora de inicio).
        /// - -6: El horario es de la otra página (domingos / servicios especiales, ver ReservationModes).
        /// - -5: Ya tiene check-in dentro de la ventana de bienvenida; no puede reservar todavía.
        /// - -99: Error inesperado.
        /// </returns>
        [BlockAction( "ConfirmReservation" )]
        public BlockActionResult ConfirmReservation( ConfirmReservationRequestBag bag )
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            if ( bag == null || bag.holdToken.IsNullOrWhiteSpace() )
            {
                return ActionBadRequest( "HoldToken requerido." );
            }

            // Validar el formato del token GUID
            Guid holdGuid;
            if ( !Guid.TryParse( bag.holdToken, out holdGuid ) )
            {
                return ActionBadRequest( "HoldToken inválido." );
            }

            using ( var rockContext = new RockContext() )
            {
                // Segunda barrera: el hold pudo crearse antes del check-in, o venir de
                // un cliente que ignora el -5 de HoldUpsert.
                if ( HasRecentCheckIn( rockContext, currentPerson.Id ) )
                {
                    return ActionOk( new ConfirmReservationResponseBag
                    {
                        resultCode = -5,
                        reservationId = 0,
                        reservationCode = ""
                    } );
                }

                // El horario pudo cerrar entre el hold y la confirmacion.
                if ( IsHoldSlotClosedForReservation( rockContext, holdGuid ) )
                {
                    return ActionOk( new ConfirmReservationResponseBag
                    {
                        resultCode = -4,
                        reservationId = 0,
                        reservationCode = ""
                    } );
                }

                // Servicio de la otra página (domingos / especiales), p. ej. un hold apartado en la otra página.
                if ( IsHoldSlotFromOtherPage( rockContext, holdGuid ) )
                {
                    return ActionOk( new ConfirmReservationResponseBag
                    {
                        resultCode = -6,
                        reservationId = 0,
                        reservationCode = ""
                    } );
                }

                // «Reservar otro servicio» (esReemplazo = false) nunca reemplaza. El SP cambia la reserva del mismo
                // grupo, así que se revisa aquí con la regla de la pantalla (otro dispositivo, lista desactualizada).
                // En la 860 («Solo domingos») una sola reserva del fin de semana: «Reservar otro servicio» no agrega
                // una segunda de esta página (ver GetReservationState).
                if ( !bag.esReemplazo
                    && ( HoldReplacesActiveReservation( rockContext, holdGuid, currentPerson.Id )
                        || HasSundayPageReservation( GetActiveReservationsInternal( rockContext, currentPerson.Id ) ) ) )
                {
                    return ActionOk( new ConfirmReservationResponseBag
                    {
                        resultCode = -3,
                        reservationId = 0,
                        reservationCode = ""
                    } );
                }

                var pPerson = new SqlParameter( "@PersonId", currentPerson.Id );
                var pPersonAlias = new SqlParameter( "@PersonAliasId", ( object ) currentPerson.PrimaryAliasId ?? DBNull.Value );
                var pHold = new SqlParameter( "@HoldToken", holdGuid );
                var pForce = new SqlParameter( "@ForceReplaceExisting", bag.forceReplaceExisting ? 1 : 0 );

                var sql = @"
EXEC dbo.sp_SundayServiceReservationConfirm
    @PersonId = @PersonId,
    @HoldToken = @HoldToken,
    @ForceReplaceExisting = @ForceReplaceExisting,
    @PersonAliasId = @PersonAliasId";

                var row = rockContext.Database
                    .SqlQuery<ReservationConfirmResultRow>( sql, pPerson, pHold, pForce, pPersonAlias )
                    .FirstOrDefault();

                if ( row == null )
                {
                    return ActionOk( new ConfirmReservationResponseBag
                    {
                        resultCode = -99,
                        reservationId = 0,
                        reservationCode = ""
                    } );
                }

                if ( row.ResultCode == 1 )
                {
                    var personAliasGuid = currentPerson.PrimaryAliasId.HasValue
                        ? new PersonAliasService( rockContext ).Get( currentPerson.PrimaryAliasId.Value )?.Guid
                        : ( Guid? ) null;

                    var details = GetReservationDetails( rockContext, row.ReservationId ?? 0 );

                    EnqueueConfirmationWorkflow(
                        currentPerson.Id,
                        currentPerson.PrimaryAliasId,
                        personAliasGuid,
                        row.ReservationCode ?? "",
                        row.ReservationId ?? 0,
                        bag.esReemplazo,
                        details );
                }

                return ActionOk( new ConfirmReservationResponseBag
                {
                    resultCode = row.ResultCode,
                    reservationId = row.ReservationId ?? 0,
                    reservationCode = row.ReservationCode ?? ""
                } );
            }
        }

        /// <summary>
        /// Cancela una reserva activa del usuario actual.
        /// </summary>
        /// <param name="bag">Datos de la solicitud con el ID de la reserva a cancelar.</param>
        /// <returns>
        /// Resultado de la cancelación.
        /// Códigos de resultado:
        /// - 1: Éxito, reserva cancelada.
        /// - 0: La reserva ya no estaba activa.
        /// - -2: La reserva no existe o no pertenece al usuario actual.
        /// - -99: Error inesperado.
        /// </returns>
        [BlockAction( "CancelReservation" )]
        public BlockActionResult CancelReservation( CancelReservationRequestBag bag )
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            if ( bag == null || bag.reservationId <= 0 )
            {
                return ActionBadRequest( "ReservationId inválido." );
            }

            using ( var rockContext = new RockContext() )
            {
                // Cada reserva se cancela en su propia página (la otra no la muestra).
                if ( IsReservationFromOtherPage( rockContext, bag.reservationId ) )
                {
                    return ActionOk( new CancelReservationResponseBag { resultCode = -6 } );
                }

                var pReservationId = new SqlParameter( "@ReservationId", bag.reservationId );
                var pPersonId = new SqlParameter( "@PersonId", currentPerson.Id );
                var pPersonAlias = new SqlParameter( "@PersonAliasId", ( object ) currentPerson.PrimaryAliasId ?? DBNull.Value );

                var sql = @"
EXEC dbo.sp_SundayServiceReservationCancel
    @ReservationId = @ReservationId,
    @PersonId = @PersonId,
    @PersonAliasId = @PersonAliasId";

                var row = rockContext.Database.SqlQuery<CancelReservationResultRow>( sql, pReservationId, pPersonId, pPersonAlias ).FirstOrDefault();

                if ( row == null )
                {
                    return ActionOk( new CancelReservationResponseBag { resultCode = -99 } );
                }

                return ActionOk( new CancelReservationResponseBag { resultCode = row.ResultCode } );
            }
        }

        /// <summary>
        /// Une la conexión RealTime del cliente a los canales de SUS reservas activas de hoy (la normal
        /// y, si hoy hay servicio especial, la especial), para que reciba el aviso de check-in en vivo.
        /// La persona no elige canal: se resuelve aquí, por conjunto de alias (inmune al merge), y solo
        /// con reservas suyas. Patrón de CheckInKiosk.SubscribeToRealTime.
        /// </summary>
        [BlockAction( "SubscribeToReservation" )]
        public async Task<BlockActionResult> SubscribeToReservation( SubscribeToReservationRequestBag bag )
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            if ( bag == null || string.IsNullOrWhiteSpace( bag.connectionId ) )
            {
                return ActionBadRequest( "Conexión inválida." );
            }

            List<string> reservationCodes;
            using ( var rockContext = new RockContext() )
            {
                // Solo las de hoy: es el único día en que la puerta puede escanearlas. Y solo las de esta página:
                // el «¡Bienvenido!» de Navidad no sale en la 860 ni el del domingo en la de especiales.
                var mode = ReservationMode;
                reservationCodes = rockContext.Database.SqlQuery<ReservationCodeRow>( @"
SELECT r.ReservationCode, sl.OccurrenceDate, " + ReservationIsSpecialSqlExpression( rockContext ) + @" AS IsSpecial
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = r.SlotId
WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
  AND r.Status = 1
  AND sl.OccurrenceDate = @Today",
                    new SqlParameter( "@PersonId", currentPerson.Id ),
                    new SqlParameter( "@Today", RockDateTime.Today ),
                    new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) )
                    .ToList()
                    .Where( r => ReservationModes.Includes( mode, r.IsSpecial, r.OccurrenceDate ) )
                    .Select( r => r.ReservationCode )
                    .Where( code => !string.IsNullOrWhiteSpace( code ) )
                    .ToList();
            }

            if ( reservationCodes.Count == 0 )
            {
                return ActionOk( new SubscribeToReservationResponseBag { subscribed = false, reservationCodes = reservationCodes } );
            }

            var channels = RealTimeHelper.GetTopicContext<ISundayServiceClient>().Channels;
            foreach ( var code in reservationCodes )
            {
                await channels.AddToChannelAsync( bag.connectionId, SundayServiceTopic.GetReservationChannel( code ) );
            }

            return ActionOk( new SubscribeToReservationResponseBag { subscribed = true, reservationCodes = reservationCodes } );
        }

        /// <summary>
        /// Si la persona ya hizo check-in HOY, devuelve los datos para mostrar
        /// «¡Bienvenido!» aunque haya cerrado y vuelto a abrir la app. Complementa al
        /// aviso RealTime, que solo llega si la página estaba abierta en ese momento.
        /// No altera GetActiveReservation (que sigue siendo Status = 1): así una
        /// reserva ya ingresada no bloquea reservar el próximo servicio.
        /// </summary>
        [BlockAction( "GetTodayCheckIn" )]
        public BlockActionResult GetTodayCheckIn()
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            using ( var rockContext = new RockContext() )
            {
                return ActionOk( new { todayCheckIn = GetTodayCheckInInternal( rockContext, currentPerson ) } );
            }
        }

        /// <summary>
        /// Indica si la persona recibió check-in dentro de la ventana de bienvenida
        /// (<see cref="WelcomeVisibleMinutes"/>). Mientras dure no puede apartar ni
        /// confirmar otra reserva: ya entró al servicio y una reserva nueva en ese
        /// momento solo resta cupo del siguiente horario.
        ///
        /// Mismo criterio que <see cref="GetTodayCheckInInternal"/> — Status 3
        /// (ingresada), slot de hoy y check-in reciente — pero como EXISTS, para no
        /// traer filas ni depender de que el cliente tenga la tarjeta en pantalla.
        /// </summary>
        private bool HasRecentCheckIn( RockContext rockContext, int personId )
        {
            var sql = @"
SELECT CASE WHEN EXISTS (
    SELECT 1
    FROM dbo.SundayServiceReservation r
    INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = r.SlotId
    WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
      AND r.Status = 3
      AND sl.OccurrenceDate = @Today
      AND r.CheckedInDateTime >= @Since
) THEN 1 ELSE 0 END";

            var now = RockDateTime.Now;

            return rockContext.Database.SqlQuery<int>(
                sql,
                new SqlParameter( "@PersonId", personId ),
                new SqlParameter( "@Today", RockDateTime.Today ),
                new SqlParameter( "@Since", now.AddMinutes( -WelcomeVisibleMinutes ) ) ).FirstOrDefault() == 1;
        }

        private TodayCheckInBag GetTodayCheckInInternal( RockContext rockContext, Person currentPerson )
        {
            // Sin TOP 1: el filtro de página (abajo) se aplica antes de elegir la más reciente.
            var sql = @"
SELECT
    r.ReservationCode,
    CAST(r.Quantity AS INT) AS Quantity,
    r.CheckedInDateTime,
    sch.[Name] AS ScheduleName,
    sl.OccurrenceDate,
    " + ReservationIsSpecialSqlExpression( rockContext ) + @" AS IsSpecial
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = r.SlotId
LEFT JOIN dbo.[Schedule] sch ON sch.Id = sl.ScheduleId
WHERE r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
  AND r.Status = 3
  AND sl.OccurrenceDate = @Today
  AND r.CheckedInDateTime >= @Since
ORDER BY r.CheckedInDateTime DESC";

            var now = RockDateTime.Now;
            var mode = ReservationMode;
            var row = rockContext.Database.SqlQuery<TodayCheckInRow>(
                sql,
                new SqlParameter( "@PersonId", currentPerson.Id ),
                new SqlParameter( "@Today", RockDateTime.Today ),
                new SqlParameter( "@Since", now.AddMinutes( -WelcomeVisibleMinutes ) ),
                new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) )
                .ToList()
                // «¡Bienvenido!» solo en la página de esa reserva (ver GetActiveReservationsInternal).
                .FirstOrDefault( r => ReservationModes.Includes( mode, r.IsSpecial, r.OccurrenceDate ) );

            if ( row == null )
            {
                return null;
            }

            return new TodayCheckInBag
            {
                reservationCode = row.ReservationCode,
                name = currentPerson.FullName,
                scheduleName = row.ScheduleName ?? "",
                quantity = row.Quantity,
                checkedInAtIso = row.CheckedInDateTime?.ToString( "yyyy-MM-ddTHH:mm:ss" ),
                // Segundos que le quedan de vida a la tarjeta, calculados con el reloj del
                // servidor para no depender del reloj del telefono.
                visibleForSeconds = row.CheckedInDateTime.HasValue
                    ? Math.Max( 0, WelcomeVisibleMinutes * 60 - ( int ) ( now - row.CheckedInDateTime.Value ).TotalSeconds )
                    : WelcomeVisibleMinutes * 60
            };
        }

        /// <summary>
        /// Reservas activas del usuario actual y si puede reservar otro servicio (ver <see cref="GetReservationState"/>).
        /// </summary>
        [BlockAction( "GetActiveReservation" )]
        public BlockActionResult GetActiveReservation()
        {
            var currentPerson = RequestContext?.CurrentPerson;
            if ( currentPerson == null )
            {
                return ActionBadRequest( "No autenticado." );
            }

            using ( var rockContext = new RockContext() )
            {
                return ActionOk( GetReservationState( rockContext, currentPerson.Id ) );
            }
        }

        #endregion

        #region Internal Query Methods

        /// <summary>
        /// Obtiene las filas de slots que la app ofrece hoy en un campus (ver
        /// <see cref="SundayServiceCapacityAdmin.OfferedInAppSqlCondition"/>), sin los que ya cerraron y solo los
        /// que reserva esta página (<see cref="ReservationModes.Includes"/>).
        /// </summary>
        /// <param name="rockContext">Contexto de base de datos Rock.</param>
        /// <param name="campusId">ID del campus a consultar; null = todos.</param>
        /// <param name="today">Fecha de hoy.</param>
        /// <returns>Lista de filas de slots con información de capacidad y disponibilidad.</returns>
        private List<SlotRow> GetWeekSlotsRows( RockContext rockContext, int? campusId, DateTime today )
        {
            var sql = @"
SELECT
    s.Id AS SlotId,
    s.CampusId,
    s.OccurrenceDate,
    s.ScheduleId,
    sch.[Name] AS ScheduleName,
    sch.iCalendarContent,
    " + SundayServiceCapacityAdmin.DoorClosesSqlExpression( rockContext, "s" ) + @" AS DoorClosesMinutes,
    s.Capacity,
    s.ReservedCount,
    s.HoldCount,
    " + SundayServiceCapacityAdmin.IsSpecialSqlExpression( "s" ) + @" AS IsSpecial
FROM dbo.SundayServiceSlot s
LEFT JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
WHERE
    s.IsActive = 1
    -- Visible ( ShowInApp ) y ya en su ventana: la de omisión o la fecha propia del servicio especial.
    AND " + SundayServiceCapacityAdmin.OfferedInAppSqlCondition( rockContext, "s", "@Today" ) + @"
    AND ( @CampusId IS NULL OR s.CampusId = @CampusId )
    AND s.OccurrenceDate >= @Today
ORDER BY
    s.OccurrenceDate,
    ISNULL(s.ScheduleId, 999999)";

            var pCampus = new SqlParameter( "@CampusId", ( object ) campusId ?? DBNull.Value );
            var pToday = new SqlParameter( "@Today", today.Date );
            var pSpecial = new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) );

            var now = RockDateTime.Now;

            var mode = ReservationMode;

            return rockContext.Database.SqlQuery<SlotRow>( sql, pCampus, pToday, pSpecial )
                .ToList()
                .Where( r => !IsSlotClosedForReservation( r.OccurrenceDate, r.ICalendarContent, r.DoorClosesMinutes, now ) )
                // Solo los servicios de esta página (domingos o especiales); en modo Todos, todos.
                .Where( r => ReservationModes.Includes( mode, r.IsSpecial, r.OccurrenceDate ) )
                .ToList();
        }

        /// <summary>
        /// Reservas activas de la persona y si puede reservar otro servicio SIN reemplazar ninguna: hay algún
        /// cupo ofrecido hoy, abierto y con lugar, en un grupo de reemplazo donde no tiene reserva (otra fecha
        /// especial, o el servicio normal si solo tiene una especial). Sin el script de reservas especiales
        /// todo es un solo grupo, como antes.
        /// </summary>
        private GetActiveReservationResponseBag GetReservationState( RockContext rockContext, int personId )
        {
            var active = GetActiveReservationsInternal( rockContext, personId );
            var separate = SundayServiceCapacityAdmin.SpecialReservationsColumnsExist( rockContext );
            var canReserveAnother = false;

            // Sin reservas, el flujo normal ya ofrece todos los servicios. En la 860 («Solo domingos») cada persona
            // tiene una sola reserva del fin de semana (pedido de Fredy Ramirez, 2026-12-09): con una de esta página
            // no se ofrece otra, ni siquiera un especial de sábado o domingo (que en la BD es otro grupo); para
            // cambiar está «Cambiar horario».
            if ( separate && active.Count > 0 && !HasSundayPageReservation( active ) )
            {
                var takenGroups = new HashSet<string>( active.Select( a => ReplaceGroupKey( separate, a.isSpecial, a.occurrenceDate ) ) );

                canReserveAnother = GetWeekSlotsRows( rockContext, null, RockDateTime.Today )
                    .Any( s => s.Capacity - s.ReservedCount - s.HoldCount > 0
                        && !takenGroups.Contains( ReplaceGroupKey( separate, s.IsSpecial, s.OccurrenceDate.ToString( "yyyy-MM-dd" ) ) ) );
            }

            return new GetActiveReservationResponseBag
            {
                activeReservations = active,
                canReserveAnother = canReserveAnother,
                separateSpecialReservations = separate
            };
        }

        /// <summary>
        /// En modo «Solo domingos»: ¿la persona ya tiene una reserva activa de esta página (normal o especial de
        /// sábado o domingo)? Siempre false en los otros modos.
        /// </summary>
        private bool HasSundayPageReservation( List<ActiveReservationBag> active )
        {
            // GetActiveReservationsInternal ya trae solo las de esta página.
            return ReservationMode == ReservationModes.Sunday && active.Count > 0;
        }

        /// <summary>
        /// Grupo de reemplazo, la misma regla que <c>sp_SundayServiceReservationConfirm</c> y que <c>groupKey</c> de la
        /// pantalla: los servicios normales comparten uno ("") y cada fecha de servicio especial tiene el suyo
        /// (yyyy-MM-dd). Sin el script (<paramref name="separate"/> = false) todo es un solo grupo, como antes.
        /// </summary>
        private static string ReplaceGroupKey( bool separate, bool isSpecial, string occurrenceDate )
        {
            return separate && isSpecial ? occurrenceDate : "";
        }

        /// <summary>
        /// ¿Confirmar ese hold reemplazaría una reserva vigente (no cerrada) de la persona en el mismo grupo? Las
        /// pasadas no cuentan: siguen con Status = 1 y el SP las cierra igual. Hold inexistente = false (de eso
        /// ya responde el SP).
        /// </summary>
        private bool HoldReplacesActiveReservation( RockContext rockContext, Guid holdToken, int personId )
        {
            var target = rockContext.Database.SqlQuery<HoldGroupRow>( @"
SELECT sl.OccurrenceDate, " + SundayServiceCapacityAdmin.IsSpecialSqlExpression( "sl" ) + @" AS IsSpecial
FROM dbo.SundayServiceHold h
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = h.SlotId
WHERE h.HoldToken = @HoldToken",
                new SqlParameter( "@HoldToken", holdToken ),
                new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) ).FirstOrDefault();

            if ( target == null )
            {
                return false;
            }

            var separate = SundayServiceCapacityAdmin.SpecialReservationsColumnsExist( rockContext );
            var group = ReplaceGroupKey( separate, target.IsSpecial, target.OccurrenceDate.ToString( "yyyy-MM-dd" ) );

            return GetActiveReservationsInternal( rockContext, personId )
                .Any( r => ReplaceGroupKey( separate, r.isSpecial, r.occurrenceDate ) == group );
        }

        /// <summary>
        /// ¿El cupo (sede + fecha + horario) es de un servicio que esta página no reserva (ver
        /// <see cref="ReservationModes.Includes"/>)? La lista ya no lo ofrece; esto cubre una pantalla abierta desde
        /// antes de cambiar el modo o una llamada armada a mano. Cupo inexistente = false (de eso responde el SP).
        /// </summary>
        private bool IsSlotFromOtherPage( RockContext rockContext, int campusId, int scheduleId, DateTime occurrenceDate )
        {
            var mode = ReservationMode;
            if ( mode == ReservationModes.All )
            {
                return false;
            }

            var row = rockContext.Database.SqlQuery<HoldGroupRow>( @"
SELECT TOP 1 sl.OccurrenceDate, " + SundayServiceCapacityAdmin.IsSpecialSqlExpression( "sl" ) + @" AS IsSpecial
FROM dbo.SundayServiceSlot sl
WHERE sl.CampusId = @CampusId
  AND sl.OccurrenceDate = @OccurrenceDate
  AND sl.ScheduleId = @ScheduleId",
                new SqlParameter( "@CampusId", campusId ),
                new SqlParameter( "@OccurrenceDate", occurrenceDate.Date ),
                new SqlParameter( "@ScheduleId", scheduleId ),
                new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) ).FirstOrDefault();

            return row != null && !ReservationModes.Includes( mode, row.IsSpecial, row.OccurrenceDate );
        }

        /// <summary>
        /// ¿El cupo del hold es de un servicio que esta página no reserva? Misma regla que
        /// <see cref="IsSlotFromOtherPage"/>, al confirmar. Hold inexistente = false (de eso responde el SP).
        /// </summary>
        private bool IsHoldSlotFromOtherPage( RockContext rockContext, Guid holdToken )
        {
            var mode = ReservationMode;
            if ( mode == ReservationModes.All )
            {
                return false;
            }

            var row = rockContext.Database.SqlQuery<HoldGroupRow>( @"
SELECT sl.OccurrenceDate, " + SundayServiceCapacityAdmin.IsSpecialSqlExpression( "sl" ) + @" AS IsSpecial
FROM dbo.SundayServiceHold h
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = h.SlotId
WHERE h.HoldToken = @HoldToken",
                new SqlParameter( "@HoldToken", holdToken ),
                new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) ).FirstOrDefault();

            return row != null && !ReservationModes.Includes( mode, row.IsSpecial, row.OccurrenceDate );
        }

        /// <summary>
        /// Reservas activas de una persona: la del servicio normal y una por cada fecha de servicio especial
        /// (QREVENT_SundayService_ReservasEspeciales.sql). Sin los servicios que ya cerraron: las reservas
        /// pasadas siguen con Status = 1 en la BD. Ordenadas por fecha.
        /// </summary>
        /// <param name="rockContext">Contexto de base de datos Rock.</param>
        /// <param name="personId">ID de la persona a consultar.</param>
        private List<ActiveReservationBag> GetActiveReservationsInternal( RockContext rockContext, int personId )
        {
            var sql = @"
SELECT
    r.Id AS ReservationId,
    r.ReservationCode,
    CAST(r.Quantity AS INT) AS Quantity,
    CAST(r.Status AS INT) AS Status,
    sl.CampusId,
    c.[Name] AS CampusName,
    sl.OccurrenceDate,
    sl.ScheduleId,
    sch.[Name] AS ScheduleName,
    sch.iCalendarContent,
    " + SundayServiceCapacityAdmin.DoorClosesSqlExpression( rockContext, "sl" ) + @" AS DoorClosesMinutes,
    -- Con el script, el grupo de una reserva es el que guardó el SP al confirmarla (SpecialDate), el mismo
    -- que usa al reemplazar: así no cambia si después alguien mueve el horario de categoría.
    " + ReservationIsSpecialSqlExpression( rockContext ) + @" AS IsSpecial
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = r.SlotId
LEFT JOIN dbo.Campus c ON c.Id = sl.CampusId
LEFT JOIN dbo.[Schedule] sch ON sch.Id = sl.ScheduleId
WHERE
    -- Por conjunto de alias, no por PersonId: tras un merge, la reserva hecha
    -- con el registro absorbido sigue apareciendo (su alias apunta al
    -- superviviente). Con PersonId directo la persona dejaba de ver su reserva.
    r.PersonAliasId IN ( SELECT pa.Id FROM dbo.PersonAlias pa WHERE pa.PersonId = @PersonId )
    AND r.Status = 1
ORDER BY
    sl.OccurrenceDate,
    r.CreatedDateTime";

            var now = RockDateTime.Now;
            var spanish = new CultureInfo( "es-ES" );
            var mode = ReservationMode;

            return rockContext.Database.SqlQuery<ActiveReservationRow>(
                    sql,
                    new SqlParameter( "@PersonId", personId ),
                    new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) )
                .ToList()
                .Where( r => !IsSlotClosedForReservation( r.OccurrenceDate, r.ICalendarContent, r.DoorClosesMinutes, now ) )
                // Cada página ve solo sus reservas (decisión de Fredy Ramirez, 2026-12-09): la 860 no muestra el QR de
                // Navidad ni la de especiales el del domingo. Los grupos de reemplazo nunca cruzan de página, así que
                // las reglas de reemplazo no cambian. En modo Todos, todas.
                .Where( r => ReservationModes.Includes( mode, r.IsSpecial, r.OccurrenceDate ) )
                .Select( row => new ActiveReservationBag
                {
                    reservationId = row.ReservationId,
                    reservationCode = row.ReservationCode ?? "",
                    quantity = row.Quantity,
                    status = row.Status,

                    campusId = row.CampusId,
                    campusName = row.CampusName ?? "Campus",
                    occurrenceDate = row.OccurrenceDate.ToString( "yyyy-MM-dd" ),
                    // Formatear fecha en español para mostrar al usuario
                    occurrenceDateText = row.OccurrenceDate.ToString( "dddd, dd MMM yyyy", spanish ),
                    scheduleId = row.ScheduleId,
                    scheduleName = row.ScheduleName ?? ( row.ScheduleId.HasValue ? ( "Schedule " + row.ScheduleId.Value ) : "Horario" ),
                    isSpecial = row.IsSpecial
                } )
                .ToList();
        }

        /// <summary>
        /// Expresión SQL (bit) de si la reserva <c>r</c> es de un servicio especial: con el script, su
        /// <c>SpecialDate</c> (el grupo que guardó el SP al confirmarla); sin él, la categoría del horario del cupo
        /// <c>sl</c> (necesita el parámetro <c>@SpecialGuid</c>). Misma regla en todas las consultas de reservas.
        /// </summary>
        private static string ReservationIsSpecialSqlExpression( RockContext rockContext )
        {
            return SundayServiceCapacityAdmin.SpecialReservationsColumnsExist( rockContext )
                ? "CAST( CASE WHEN r.SpecialDate IS NULL THEN 0 ELSE 1 END AS bit )"
                : SundayServiceCapacityAdmin.IsSpecialSqlExpression( "sl" );
        }

        /// <summary>
        /// ¿La reserva es de un servicio que esta página no reserva (la otra página)? Reserva inexistente = false (de
        /// eso responde el SP). Siempre false en modo Todos.
        /// </summary>
        private bool IsReservationFromOtherPage( RockContext rockContext, int reservationId )
        {
            var mode = ReservationMode;
            if ( mode == ReservationModes.All )
            {
                return false;
            }

            var row = rockContext.Database.SqlQuery<HoldGroupRow>( @"
SELECT sl.OccurrenceDate, " + ReservationIsSpecialSqlExpression( rockContext ) + @" AS IsSpecial
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = r.SlotId
WHERE r.Id = @ReservationId",
                new SqlParameter( "@ReservationId", reservationId ),
                new SqlParameter( "@SpecialGuid", new Guid( SundayServiceCapacityAdmin.SpecialServiceCategoryGuid ) ) ).FirstOrDefault();

            return row != null && !ReservationModes.Includes( mode, row.IsSpecial, row.OccurrenceDate );
        }

        #endregion

        #region Helper Methods

        /// <summary>
        /// Determina si un slot ya cerró para reservar.
        /// El corte es la hora de inicio del servicio ( DTSTART del schedule ) mas
        /// <paramref name="closesMinutesAfterStart"/> minutos: el cierre del cupo, el mismo
        /// con el que la puerta deja de aceptar QR ( 80 si el cupo no tiene valor propio ).
        ///
        /// Deliberadamente ya no se usa el DTEND del iCal: el DTEND lo define cada
        /// Schedule por separado ( el de las 11:00 dura 2 h y los demas 1.5 h ), asi que
        /// el cierre salia desparejo y el horario de las 11:00 seguia apareciendo
        /// reservable hasta las 13:00. Con un offset sobre el inicio, todos los
        /// horarios cierran con la misma regla.
        /// </summary>
        private static bool IsSlotClosedForReservation( DateTime occurrenceDate, string iCalendarContent, int closesMinutesAfterStart, DateTime now )
        {
            var startTime = ExtractStartTimeFromICal( iCalendarContent );
            if ( !startTime.HasValue )
            {
                // Sin hora legible no hay con que comparar: se deja abierto para no ocultar
                // slots cuyo schedule no tenga iCalendarContent.
                return false;
            }

            var closesAt = occurrenceDate.Date
                .Add( startTime.Value )
                .AddMinutes( closesMinutesAfterStart );

            return closesAt <= now;
        }

        private static TimeSpan? ExtractStartTimeFromICal( string iCal )
        {
            return ExtractICalProperty( iCal, "DTSTART:" );
        }

        /// <summary>
        /// Revalida el corte horario contra la BD al momento de apartar el lugar.
        /// El listado se filtra al cargarlo, pero la pantalla puede quedar abierta y
        /// llegar aqui con un horario que ya cerró.
        /// </summary>
        private static bool IsScheduleClosedForOccurrence( RockContext rockContext, int campusId, int scheduleId, DateTime occurrenceDate )
        {
            if ( scheduleId <= 0 )
            {
                return false;
            }

            // El cierre ahora es por cupo: se lee del slot ( sede + fecha + horario ). Si no
            // existe el slot, de ese caso ya responde el SP; aqui se usa el cierre de omision.
            var row = rockContext.Database.SqlQuery<SlotTimeRow>( @"
SELECT TOP 1
    sl.OccurrenceDate,
    sch.iCalendarContent AS ICalendarContent,
    " + SundayServiceCapacityAdmin.DoorClosesSqlExpression( rockContext, "sl" ) + @" AS DoorClosesMinutes,
    CAST( CASE WHEN " + SundayServiceCapacityAdmin.OfferedInAppSqlCondition( rockContext, "sl", "@Today" ) + @" THEN 1 ELSE 0 END AS bit ) AS OfferedInApp
FROM dbo.SundayServiceSlot sl
INNER JOIN dbo.[Schedule] sch ON sch.Id = sl.ScheduleId
WHERE sl.CampusId = @CampusId
  AND sl.OccurrenceDate = @OccurrenceDate
  AND sl.ScheduleId = @ScheduleId",
                new SqlParameter( "@CampusId", campusId ),
                new SqlParameter( "@OccurrenceDate", occurrenceDate.Date ),
                new SqlParameter( "@ScheduleId", scheduleId ),
                new SqlParameter( "@Today", RockDateTime.Today ) ).FirstOrDefault();

            if ( row != null )
            {
                // Oculto de la app o todavia fuera de su ventana = cerrado para reservas nuevas
                // ( la pantalla pudo quedar abierta ).
                return !row.OfferedInApp || IsSlotClosedForReservation( occurrenceDate, row.ICalendarContent, row.DoorClosesMinutes, RockDateTime.Now );
            }

            var iCal = rockContext.Database
                .SqlQuery<string>( "SELECT sch.iCalendarContent FROM dbo.[Schedule] sch WHERE sch.Id = @ScheduleId", new SqlParameter( "@ScheduleId", scheduleId ) )
                .FirstOrDefault();

            return IsSlotClosedForReservation( occurrenceDate, iCal, SundayServiceCapacityAdmin.DefaultDoorClosesMinutesAfter, RockDateTime.Now );
        }

        /// <summary>
        /// Revalida el corte horario del slot al que apunta un hold, al confirmar.
        /// Devuelve false si el hold no existe: de ese caso ya responde el stored procedure.
        /// </summary>
        private static bool IsHoldSlotClosedForReservation( RockContext rockContext, Guid holdToken )
        {
            var sql = @"
SELECT
    sl.OccurrenceDate,
    sch.iCalendarContent AS ICalendarContent,
    " + SundayServiceCapacityAdmin.DoorClosesSqlExpression( rockContext, "sl" ) + @" AS DoorClosesMinutes,
    CAST( CASE WHEN " + SundayServiceCapacityAdmin.OfferedInAppSqlCondition( rockContext, "sl", "@Today" ) + @" THEN 1 ELSE 0 END AS bit ) AS OfferedInApp
FROM dbo.SundayServiceHold h
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = h.SlotId
LEFT JOIN dbo.[Schedule] sch ON sch.Id = sl.ScheduleId
WHERE h.HoldToken = @HoldToken";

            var pHold = new SqlParameter( "@HoldToken", holdToken );
            var pToday = new SqlParameter( "@Today", RockDateTime.Today );

            var row = rockContext.Database.SqlQuery<SlotTimeRow>( sql, pHold, pToday ).FirstOrDefault();
            if ( row == null )
            {
                return false;
            }

            // Oculto de la app entre el hold y la confirmacion = cerrado para reservas nuevas.
            return !row.OfferedInApp || IsSlotClosedForReservation( row.OccurrenceDate, row.ICalendarContent, row.DoorClosesMinutes, RockDateTime.Now );
        }

        private static TimeSpan? ExtractICalProperty( string iCal, string property )
        {
            if ( string.IsNullOrWhiteSpace( iCal ) )
            {
                return null;
            }

            var idx = iCal.IndexOf( property, StringComparison.OrdinalIgnoreCase );
            if ( idx < 0 )
            {
                return null;
            }

            idx += property.Length;
            var end = iCal.IndexOfAny( new[] { '\r', '\n' }, idx );
            var dtValue = end >= 0 ? iCal.Substring( idx, end - idx ) : iCal.Substring( idx );
            dtValue = dtValue.Trim();

            if ( dtValue.Length < 15 || !dtValue.Contains( "T" ) )
            {
                return null;
            }

            var timePart = dtValue.Substring( dtValue.IndexOf( 'T' ) + 1 );
            if ( timePart.Length < 4 )
            {
                return null;
            }

            int hour;
            int minute;
            var second = 0;

            if ( !int.TryParse( timePart.Substring( 0, 2 ), out hour ) ||
                 !int.TryParse( timePart.Substring( 2, 2 ), out minute ) )
            {
                return null;
            }

            if ( timePart.Length >= 6 )
            {
                int.TryParse( timePart.Substring( 4, 2 ), out second );
            }

            return new TimeSpan( hour, minute, second );
        }

        private static ReservationDetailRow GetReservationDetails( RockContext rockContext, int reservationId )
        {
            if ( reservationId <= 0 ) return null;

            var sql = @"
SELECT
    ( SELECT TOP 1 cp.[Name] FROM dbo.Campus cp WHERE cp.Id = sl.CampusId ) AS CampusName,
    sch.[Name] AS ScheduleName,
    sl.OccurrenceDate,
    CAST(r.Quantity AS INT) AS Quantity
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot sl  ON sl.Id  = r.SlotId
LEFT  JOIN dbo.[Schedule] sch        ON sch.Id = sl.ScheduleId
WHERE r.Id = @ReservationId";

            var p = new SqlParameter( "@ReservationId", reservationId );
            return rockContext.Database.SqlQuery<ReservationDetailRow>( sql, p ).FirstOrDefault();
        }

        /// <summary>
        /// Encola el workflow de confirmación de reserva en la cola de transacciones de Rock.
        /// No bloqueante: si el workflow no está configurado o falla, no afecta la respuesta.
        /// </summary>
        private void EnqueueConfirmationWorkflow(
            int personId,
            int? personAliasId,
            Guid? personAliasGuid,
            string reservationCode,
            int reservationId,
            bool esReemplazo,
            ReservationDetailRow details )
        {
            var workflowTypeGuid = GetAttributeValue( AttributeKey.ConfirmationWorkflow ).AsGuidOrNull();
            if ( !workflowTypeGuid.HasValue ) return;

            var workflowType = WorkflowTypeCache.Get( workflowTypeGuid.Value );
            if ( workflowType == null || !( workflowType.IsActive ?? true ) ) return;

            try
            {
                var transaction = new LaunchWorkflowTransaction<Person>( workflowType.Guid, personId )
                {
                    InitiatorPersonAliasId = personAliasId
                };

                if ( personAliasGuid.HasValue )
                {
                    transaction.WorkflowAttributeValues["Persona"] = personAliasGuid.Value.ToString();
                }

                transaction.WorkflowAttributeValues["CodigoReserva"] = reservationCode;
                transaction.WorkflowAttributeValues["ReservationId"] = reservationId.ToString();
                transaction.WorkflowAttributeValues["EsReemplazo"] = esReemplazo ? "True" : "False";

                if ( details != null )
                {
                    transaction.WorkflowAttributeValues["Campus"] = details.CampusName ?? "";
                    transaction.WorkflowAttributeValues["Horario"] = details.ScheduleName ?? "";
                    transaction.WorkflowAttributeValues["Fecha"] = details.OccurrenceDate.ToString( "dddd, dd MMM yyyy", SpanishCulture );
                    transaction.WorkflowAttributeValues["Cantidad"] = details.Quantity.ToString();
                }

                transaction.Enqueue();
            }
            catch ( Exception ex )
            {
                ExceptionLogService.LogException( ex );
            }
        }

        /// <summary>
        /// Obtiene la lista de campus que tienen algún slot con lugares que la app ofrece hoy
        /// (misma regla que <see cref="GetWeekSlotsRows"/>; fuera del modo Todos, solo los servicios de esta página).
        /// </summary>
        /// <param name="today">Fecha de hoy.</param>
        /// <returns>
        /// Lista de campus formateada para dropdown, incluyendo una opción vacía inicial.
        /// </returns>
        private List<CampusOptionBag> GetCampusOptionsWithAvailability( DateTime today )
        {
            using ( var rockContext = new RockContext() )
            {
                // AttributeId 8543 = Imagen del Campus
                var sql = @"
SELECT
    c.Id,
    c.[Name],
    av.Value AS AttributeValue
FROM dbo.Campus c
LEFT JOIN dbo.AttributeValue av ON av.EntityId = c.Id AND av.AttributeId = 8543
WHERE
    ISNULL(c.IsActive, 1) = 1
    AND EXISTS (
        SELECT 1
        FROM dbo.SundayServiceSlot s
        WHERE s.IsActive = 1
          AND s.CampusId = c.Id
          AND s.OccurrenceDate >= @Today
          AND " + SundayServiceCapacityAdmin.OfferedInAppSqlCondition( rockContext, "s", "@Today" ) + @"
          AND (s.Capacity - s.ReservedCount - s.HoldCount) > 0
    )
ORDER BY
    c.[Order], c.[Name]";

                var pToday = new SqlParameter( "@Today", today.Date );

                // Clase interna para mapear resultado SQL
                var rows = rockContext.Database.SqlQuery<CampusRowWithAttr>( sql, pToday ).ToList();

                // Página de solo domingos o solo especiales: quedan las sedes con algún servicio de esta página
                // que todavía se pueda reservar (la misma lista que verá en el paso de horarios). En modo Todos
                // no se filtra: la lista es la de siempre.
                if ( ReservationMode != ReservationModes.All )
                {
                    var campusesWithSlots = new HashSet<int>( GetWeekSlotsRows( rockContext, null, today )
                        .Where( s => s.Capacity - s.ReservedCount - s.HoldCount > 0 )
                        .Select( s => s.CampusId ) );

                    rows = rows.Where( r => campusesWithSlots.Contains( r.Id ) ).ToList();
                }

                // Crear lista
                var list = new List<CampusOptionBag>();

                foreach ( var r in rows )
                {
                    string imgUrl = null;
                    if ( !string.IsNullOrWhiteSpace( r.AttributeValue ) )
                    {
                        // Asumimos que es un GUID de archivo
                        if ( Guid.TryParse( r.AttributeValue, out Guid g ) )
                        {
                            imgUrl = $"/GetImage.ashx?guid={g}";
                        }
                    }

                    list.Add( new CampusOptionBag
                    {
                        text = !string.IsNullOrWhiteSpace( r.Name ) ? r.Name : ( "Campus " + r.Id ),
                        value = r.Id.ToString(),
                        imageUrl = imgUrl
                    } );
                }

                return list;
            }
        }

        private class CampusRowWithAttr
        {
            public int Id { get; set; }
            public string Name { get; set; }
            public string AttributeValue { get; set; }
        }

        #endregion

        #region Data Transfer Objects (DTOs) - Public

        /// <summary>
        /// DTO para la inicialización del bloque en el cliente.
        /// </summary>
        public class InitBag
        {
            /// <summary>
            /// Indica si el usuario no está autenticado.
            /// </summary>
            public bool notLogged { get; set; }

            /// <summary>
            /// HTML de estado para mostrar mensajes al usuario.
            /// </summary>
            public string statusHtml { get; set; }

            /// <summary>
            /// Check-in de hoy, si ya ocurrió (para mostrar «Bienvenido» al reabrir). Null si no.
            /// </summary>
            public TodayCheckInBag todayCheckIn { get; set; }

            /// <summary>
            /// Lista de campus disponibles para selección.
            /// </summary>
            public List<CampusOptionBag> campuses { get; set; }

            /// <summary>
            /// Reservas activas del usuario: la del servicio normal y una por cada fecha especial (ordenadas por fecha).
            /// </summary>
            public List<ActiveReservationBag> activeReservations { get; set; }

            /// <summary>
            /// Hay otro servicio que puede reservar sin reemplazar ninguna de sus reservas (ver GetReservationState).
            /// </summary>
            public bool canReserveAnother { get; set; }

            /// <summary>
            /// true = ya corre QREVENT_SundayService_ReservasEspeciales.sql: la reserva normal y las de cada fecha
            /// especial se reemplazan por separado. false = una sola reserva activa, como antes.
            /// </summary>
            public bool separateSpecialReservations { get; set; }

            /// <summary>
            /// Qué servicios reserva esta página: <see cref="ReservationModes.All"/>, <see cref="ReservationModes.Sunday"/>
            /// o <see cref="ReservationModes.Special"/> (atributo «Qué servicios muestra»).
            /// </summary>
            public string reservationMode { get; set; }
        }

        /// <summary>
        /// DTO para opciones de campus con imagen.
        /// </summary>
        public class CampusOptionBag
        {
            /// <summary>
            /// ID del campus (Value).
            /// </summary>
            public string value { get; set; }

            /// <summary>
            /// Nombre del campus (Text).
            /// </summary>
            public string text { get; set; }

            /// <summary>
            /// URL de la imagen del campus.
            /// </summary>
            public string imageUrl { get; set; }
        }

        /// <summary>
        /// DTO que representa un slot de servicio con su disponibilidad.
        /// </summary>
        public class SlotBag
        {
            /// <summary>
            /// ID único del slot.
            /// </summary>
            public int slotId { get; set; }

            /// <summary>
            /// ID del campus al que pertenece el slot.
            /// </summary>
            public int campusId { get; set; }

            /// <summary>
            /// Fecha de ocurrencia en formato yyyy-MM-dd.
            /// </summary>
            public string occurrenceDate { get; set; }

            /// <summary>
            /// ID del horario/schedule asociado.
            /// </summary>
            public int? scheduleId { get; set; }

            /// <summary>
            /// Nombre del horario para mostrar al usuario.
            /// </summary>
            public string scheduleName { get; set; }

            /// <summary>
            /// Capacidad total del slot.
            /// </summary>
            public int capacity { get; set; }

            /// <summary>
            /// Cantidad de reservas confirmadas.
            /// </summary>
            public int reservedCount { get; set; }

            /// <summary>
            /// Cantidad de holds temporales activos.
            /// </summary>
            public int holdCount { get; set; }

            /// <summary>
            /// Lugares disponibles (capacity - reserved - holds).
            /// </summary>
            public int available { get; set; }

            /// <summary>
            /// Indica si hay disponibilidad (available > 0).
            /// </summary>
            public bool isAvailable { get; set; }

            /// <summary>
            /// Servicio especial (categoría «Servicios especiales (Reservas)»): su grupo de reemplazo es su fecha.
            /// </summary>
            public bool isSpecial { get; set; }
        }

        /// <summary>
        /// DTO que agrupa los slots de un día específico.
        /// </summary>
        public class DaySlotsBag
        {
            /// <summary>
            /// Fecha de ocurrencia en formato yyyy-MM-dd.
            /// </summary>
            public string occurrenceDate { get; set; }

            /// <summary>
            /// Fecha formateada para mostrar al usuario (ej: "sábado, 08 feb 2026").
            /// </summary>
            public string occurrenceDateText { get; set; }

            /// <summary>
            /// Lista de slots disponibles para este día.
            /// </summary>
            public List<SlotBag> slots { get; set; }
        }

        /// <summary>
        /// DTO de solicitud para obtener slots de la semana.
        /// </summary>
        public class GetWeekSlotsRequestBag
        {
            /// <summary>
            /// ID del campus a consultar.
            /// </summary>
            public int campusId { get; set; }
        }

        /// <summary>
        /// DTO de respuesta con los slots de la semana agrupados por día.
        /// </summary>
        public class GetWeekSlotsResponseBag
        {
            /// <summary>
            /// Lista de días con sus respectivos slots.
            /// </summary>
            public List<DaySlotsBag> days { get; set; }
        }

        /// <summary>
        /// DTO de solicitud para crear o actualizar un hold temporal.
        /// </summary>
        public class HoldUpsertRequestBag
        {
            /// <summary>
            /// ID del campus del slot.
            /// </summary>
            public int campusId { get; set; }

            /// <summary>
            /// Fecha de ocurrencia en formato yyyy-MM-dd.
            /// </summary>
            public string occurrenceDate { get; set; }

            /// <summary>
            /// ID del horario/schedule del slot.
            /// </summary>
            public int scheduleId { get; set; }

            /// <summary>
            /// Cantidad de lugares a reservar.
            /// </summary>
            public int quantity { get; set; }

            /// <summary>
            /// Minutos de duración del hold antes de expirar.
            /// </summary>
            public int holdMinutes { get; set; }
        }

        /// <summary>
        /// DTO de respuesta al crear/actualizar un hold.
        /// </summary>
        public class HoldUpsertResponseBag
        {
            /// <summary>
            /// Código de resultado (1=éxito, 0=sin capacidad, -1=no encontrado, -99=error).
            /// </summary>
            public int resultCode { get; set; }

            /// <summary>
            /// Token GUID del hold para usar en confirmación.
            /// </summary>
            public string holdToken { get; set; }

            /// <summary>
            /// Lugares disponibles después de crear el hold.
            /// </summary>
            public int availableAfter { get; set; }

            /// <summary>
            /// Duración del hold en segundos. El cliente cuenta desde su propio reloj
            /// para evitar problemas de zona horaria entre servidor y dispositivo.
            /// </summary>
            public int holdSeconds { get; set; }
        }

        /// <summary>
        /// DTO de solicitud para confirmar una reserva.
        /// </summary>
        public class ConfirmReservationRequestBag
        {
            /// <summary>
            /// Token GUID del hold a confirmar.
            /// </summary>
            public string holdToken { get; set; }

            /// <summary>
            /// Si es true, reemplaza la reserva activa existente.
            /// </summary>
            public bool forceReplaceExisting { get; set; }

            /// <summary>
            /// Indica si la confirmación es un cambio de horario sobre una reserva previa.
            /// </summary>
            public bool esReemplazo { get; set; }
        }

        /// <summary>
        /// DTO de respuesta al confirmar una reserva.
        /// </summary>
        public class ConfirmReservationResponseBag
        {
            /// <summary>
            /// Código de resultado (1=éxito, 0=expirado, -1=no encontrado, -2=ya existe, -99=error).
            /// </summary>
            public int resultCode { get; set; }

            /// <summary>
            /// ID de la reserva creada.
            /// </summary>
            public int reservationId { get; set; }

            /// <summary>
            /// Código alfanumérico de la reserva para el QR.
            /// </summary>
            public string reservationCode { get; set; }
        }

        /// <summary>
        /// DTO que representa una reserva activa del usuario.
        /// </summary>
        public class ActiveReservationBag
        {
            /// <summary>
            /// ID de la reserva.
            /// </summary>
            public int reservationId { get; set; }

            /// <summary>
            /// Código alfanumérico de la reserva.
            /// </summary>
            public string reservationCode { get; set; }

            /// <summary>
            /// Cantidad de lugares reservados.
            /// </summary>
            public int quantity { get; set; }

            /// <summary>
            /// Estado de la reserva (1=activa).
            /// </summary>
            public int status { get; set; }

            /// <summary>
            /// ID del campus de la reserva.
            /// </summary>
            public int campusId { get; set; }

            /// <summary>
            /// Nombre del campus.
            /// </summary>
            public string campusName { get; set; }

            /// <summary>
            /// Fecha de ocurrencia en formato yyyy-MM-dd.
            /// </summary>
            public string occurrenceDate { get; set; }

            /// <summary>
            /// Fecha formateada para mostrar al usuario.
            /// </summary>
            public string occurrenceDateText { get; set; }

            /// <summary>
            /// ID del horario/schedule.
            /// </summary>
            public int? scheduleId { get; set; }

            /// <summary>
            /// Nombre del horario.
            /// </summary>
            public string scheduleName { get; set; }

            /// <summary>
            /// Reserva de un servicio especial: convive con la del servicio normal (grupo = su fecha).
            /// </summary>
            public bool isSpecial { get; set; }
        }

        /// <summary>
        /// DTO de solicitud para cancelar una reserva.
        /// </summary>
        public class CancelReservationRequestBag
        {
            /// <summary>
            /// ID de la reserva a cancelar.
            /// </summary>
            public int reservationId { get; set; }
        }

        /// <summary>
        /// DTO de respuesta al cancelar una reserva.
        /// </summary>
        public class CancelReservationResponseBag
        {
            /// <summary>
            /// Código de resultado (1=ok, 0=no se pudo, -1=no existe, -2=no pertenece al usuario).
            /// </summary>
            public int resultCode { get; set; }
        }

        /// <summary>
        /// DTO de respuesta al obtener la reserva activa.
        /// </summary>
        public class SubscribeToReservationRequestBag
        {
            public string connectionId { get; set; }
        }

        public class SubscribeToReservationResponseBag
        {
            public bool subscribed { get; set; }
            public List<string> reservationCodes { get; set; }
        }

        public class TodayCheckInBag
        {
            public string reservationCode { get; set; }
            public string name { get; set; }
            public string scheduleName { get; set; }
            public int quantity { get; set; }
            public string checkedInAtIso { get; set; }
            public int visibleForSeconds { get; set; }
        }

        private class TodayCheckInRow
        {
            public string ReservationCode { get; set; }
            public int Quantity { get; set; }
            public DateTime? CheckedInDateTime { get; set; }
            public string ScheduleName { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public bool IsSpecial { get; set; }
        }

        /// <summary>
        /// Fila de <see cref="SubscribeToReservation"/>: código de una reserva de hoy y su tipo, para dejar solo las
        /// de esta página.
        /// </summary>
        private class ReservationCodeRow
        {
            public string ReservationCode { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public bool IsSpecial { get; set; }
        }

        public class GetActiveReservationResponseBag
        {
            /// <summary>
            /// Reservas activas del usuario (ver InitBag.activeReservations).
            /// </summary>
            public List<ActiveReservationBag> activeReservations { get; set; }

            public bool canReserveAnother { get; set; }

            public bool separateSpecialReservations { get; set; }
        }

        #endregion

        #region Data Transfer Objects (DTOs) - Internal

        /// <summary>
        /// DTO interno para mapear resultados de sp_SundayServiceHoldUpsert.
        /// </summary>
        private class HoldUpsertResultRow
        {
            public int ResultCode { get; set; }
            public Guid? HoldToken { get; set; }
            public int AvailableAfter { get; set; }
            public string ErrorMessage { get; set; }
        }

        /// <summary>
        /// DTO interno para mapear resultados de sp_SundayServiceReservationConfirm.
        /// </summary>
        private class ReservationConfirmResultRow
        {
            public int ResultCode { get; set; }
            public int? ReservationId { get; set; }
            public string ReservationCode { get; set; }
            public string ErrorMessage { get; set; }
        }

        /// <summary>
        /// DTO interno para mapear resultados de sp_SundayServiceReservationCancel.
        /// </summary>
        private class CancelReservationResultRow
        {
            public int ResultCode { get; set; }
            public string ErrorMessage { get; set; }
        }

        /// <summary>
        /// DTO interno para mapear filas de slots desde la base de datos.
        /// </summary>
        private class SlotRow
        {
            public int SlotId { get; set; }
            public int CampusId { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public int? ScheduleId { get; set; }
            public string ScheduleName { get; set; }
            public string ICalendarContent { get; set; }
            public int Capacity { get; set; }
            public int ReservedCount { get; set; }
            public int HoldCount { get; set; }
            public int DoorClosesMinutes { get; set; }
            public bool IsSpecial { get; set; }
        }

        /// <summary>
        /// Fila de <see cref="HoldReplacesActiveReservation"/>: fecha y tipo del cupo de un hold.
        /// </summary>
        private class HoldGroupRow
        {
            public DateTime OccurrenceDate { get; set; }
            public bool IsSpecial { get; set; }
        }

        /// <summary>
        /// DTO interno para resolver la hora de un slot ( via hold ) al revalidar el corte.
        /// </summary>
        private class SlotTimeRow
        {
            public DateTime OccurrenceDate { get; set; }
            public string ICalendarContent { get; set; }
            public int DoorClosesMinutes { get; set; }

            /// <summary>Visible y dentro de su ventana hoy (<see cref="SundayServiceCapacityAdmin.OfferedInAppSqlCondition"/>).</summary>
            public bool OfferedInApp { get; set; }
        }

        /// <summary>
        /// DTO interno para mapear filas de reservaciones activas desde la base de datos.
        /// </summary>
        private class ActiveReservationRow
        {
            public int ReservationId { get; set; }
            public string ReservationCode { get; set; }
            public int Quantity { get; set; }
            public int Status { get; set; }
            public int CampusId { get; set; }
            public string CampusName { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public int? ScheduleId { get; set; }
            public string ScheduleName { get; set; }
            public string ICalendarContent { get; set; }
            public int DoorClosesMinutes { get; set; }
            public bool IsSpecial { get; set; }
        }

        /// <summary>
        /// DTO interno para mapear filas de campus desde la base de datos.
        /// </summary>
        private class CampusRowLite
        {
            public int Id { get; set; }
            public string Name { get; set; }
        }

        private class ReservationDetailRow
        {
            public string CampusName { get; set; }
            public string ScheduleName { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public int Quantity { get; set; }
        }

        #endregion

        #region Attribute Keys

        private static class AttributeKey
        {
            public const string ConfirmationWorkflow = "ConfirmationWorkflow";
            public const string ReservationMode = "ReservationMode";
        }

        #endregion

        #region Reservation Modes

        /// <summary>
        /// Valores del atributo «Qué servicios muestra» y la regla de qué página reserva cada cupo (2026-12-09,
        /// decisión de Fredy Ramirez): la 860 se queda con los domingos y una página nueva con los servicios
        /// especiales. Un especial que cae en <b>sábado o domingo</b> es un «domingo distinto» (un solo servicio u
        /// otro horario) y se sigue reservando con los domingos; los de lunes a viernes (Navidad, Año Nuevo) van a
        /// la página de especiales. La administración (862) y la puerta (863) no cambian.
        /// </summary>
        public static class ReservationModes
        {
            /// <summary>Domingos y especiales en la misma página (lo de antes; valor por omisión).</summary>
            public const string All = "All";

            /// <summary>La semana normal y los especiales de sábado o domingo.</summary>
            public const string Sunday = "Sunday";

            /// <summary>Solo los especiales de lunes a viernes.</summary>
            public const string Special = "Special";

            /// <summary>
            /// Valor del atributo a uno de los tres modos; vacío o desconocido = <see cref="All"/> (así el bloque
            /// se comporta igual que antes mientras nadie configure el atributo).
            /// </summary>
            public static string Normalize( string value )
            {
                var v = ( value ?? "" ).Trim();

                if ( string.Equals( v, Sunday, StringComparison.OrdinalIgnoreCase ) )
                {
                    return Sunday;
                }

                if ( string.Equals( v, Special, StringComparison.OrdinalIgnoreCase ) )
                {
                    return Special;
                }

                return All;
            }

            /// <summary>
            /// ¿El cupo (o la reserva) se reserva en la página de servicios especiales? Solo los especiales de lunes
            /// a viernes. <paramref name="isSpecial"/> es la categoría del horario (cupos) o <c>SpecialDate</c>
            /// (reservas): las dos coinciden, el SP de confirmar usa la misma regla.
            /// </summary>
            public static bool IsForSpecialPage( bool isSpecial, DateTime occurrenceDate )
            {
                var day = occurrenceDate.DayOfWeek;
                return isSpecial && day != DayOfWeek.Saturday && day != DayOfWeek.Sunday;
            }

            /// <summary>
            /// ¿Una página en el modo <paramref name="mode"/> ofrece (y deja reservar) ese cupo?
            /// </summary>
            public static bool Includes( string mode, bool isSpecial, DateTime occurrenceDate )
            {
                switch ( Normalize( mode ) )
                {
                    case Sunday:
                        return !IsForSpecialPage( isSpecial, occurrenceDate );

                    case Special:
                        return IsForSpecialPage( isSpecial, occurrenceDate );

                    default:
                        return true;
                }
            }
        }

        #endregion
    }
}
