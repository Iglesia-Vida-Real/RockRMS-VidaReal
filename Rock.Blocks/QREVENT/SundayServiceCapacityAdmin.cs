using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Data.Entity;
using System.Data.SqlClient;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;

using Rock;
using Rock.Attribute;
using Rock.Blocks;
using Rock.Data;
using Rock.Model;
using Rock.Security;
using Rock.Web.Cache;

namespace Rock.Blocks.QREVENT
{
    /// <summary>
    /// Administración de disponibilidad (slots) de servicios dominicales.
    /// Permite aplicar una plantilla de horarios × fechas por campus,
    /// y ajustar capacidad o estado de slots individuales.
    /// </summary>
    [DisplayName( "Sunday Service Capacity Admin" )]
    [Category( "Custom" )]
    [Description( "Administra la disponibilidad de los servicios dominicales: genera slots por plantilla y ajusta capacidad o estado individual." )]

    [TextField(
        "Allowed Schedule Ids",
        Description = "Horarios (ScheduleIds separados por coma, ej: 7,9,11,13,18) de las sedes que todavía no guardaron su plantilla con «Editar plantilla». Una sede con plantilla guardada no usa esta lista.",
        IsRequired = true,
        DefaultValue = "",
        Order = 0,
        Key = AttributeKey.AllowedScheduleIds )]

    [IntegerField(
        "Default Campus Id",
        Description = "CampusId preseleccionado al abrir el bloque (opcional).",
        IsRequired = false,
        DefaultIntegerValue = 0,
        Order = 1,
        Key = AttributeKey.DefaultCampusId )]

    [Rock.SystemGuid.EntityTypeGuid( "1cc4e20b-f949-47ae-89bc-4529b30e7a7f" )]
    [Rock.SystemGuid.BlockTypeGuid( "54953569-5e80-40ac-90b1-d43d20a2c34d" )]
    public class SundayServiceCapacityAdmin : RockBlockType
    {
        private static readonly CultureInfo SpanishCulture = new CultureInfo( "es-GT" );

        #region Servicios especiales

        /// <summary>
        /// Categoría de Schedule donde viven los servicios especiales (Nochebuena, un domingo con
        /// horario distinto, etc.) creados desde este bloque. El escáner de la puerta
        /// (<see cref="ReservationScanner"/>) acepta los slots de esta categoría aunque su
        /// ScheduleId no esté en su atributo «Allowed Schedule Ids»: así un servicio especial no
        /// obliga a tocar la configuración de bloques. La categoría se crea sola la primera vez.
        /// </summary>
        public const string SpecialServiceCategoryGuid = "8d391e10-1d7e-40cd-bf57-05f4d63fa89f";

        private const string SpecialServiceCategoryName = "Servicios especiales (Reservas)";

        /// <summary>
        /// Duración (DTEND) de los Schedule que crea este bloque (especiales y horarios nuevos de la
        /// plantilla). Solo informativa: los cortes usan el inicio.
        /// </summary>
        private const int NewScheduleDurationMinutes = 90;

        /// <summary>Hasta cuántos días adelante se crea un especial y cuánto antes de su fecha puede aparecer en la app.</summary>
        private const int MaxSpecialServiceDaysAhead = 400;

        #endregion

        #region Ventana de la puerta (compartida con ReservationScanner)

        /// <summary>
        /// Minutos antes del inicio en que la puerta empieza a aceptar los QR de un cupo cuando el
        /// cupo no tiene valor propio (columna <c>CheckInOpensMinutesBefore</c> en NULL). Es la
        /// decisión del ministerio del 2026-09-05; cambiarla aquí cambia todos los cupos sin valor.
        /// </summary>
        public const int DefaultDoorOpensMinutesBefore = 15;

        /// <summary>Máximo que acepta la pantalla (la BD admite hasta 240).</summary>
        public const int MaxDoorOpensMinutesBefore = 180;

        /// <summary>
        /// Minutos después del inicio en que la puerta deja de aceptar QR Y la app deja de aceptar
        /// reservas, cuando el cupo no tiene valor propio (columna <c>CheckInClosesMinutesAfter</c> en
        /// NULL). Puerta y reserva cierran juntas: no se emite ningún QR que la puerta vaya a rechazar.
        /// No hay check-out.
        /// </summary>
        public const int DefaultDoorClosesMinutesAfter = 80;

        /// <summary>Rango que acepta la pantalla para el cierre (la BD admite 0 a 720).</summary>
        public const int MinDoorClosesMinutesAfter = 15;
        public const int MaxDoorClosesMinutesAfter = 360;

        /// <summary>
        /// ¿Ya se corrió un script de <c>Dev Tools/Sql</c>? Sin sus columnas el módulo funciona como antes
        /// del script y la pantalla avisa. Un "sí" se recuerda para siempre; un "no" se vuelve a preguntar
        /// cada minuto (así, correr el script no exige reiniciar el sitio).
        /// </summary>
        private sealed class SchemaCheck
        {
            private readonly string _sql;
            private readonly object _lock = new object();
            private bool _exists;
            private DateTime _checkedUtc = DateTime.MinValue;

            /// <param name="columns">«Tabla.Columna» (esquema dbo) que deben existir todas. Constantes del código, nunca datos del usuario.</param>
            public SchemaCheck( params string[] columns )
                : this( columns, null )
            {
            }

            /// <param name="columns">«Tabla.Columna» (esquema dbo) que deben existir todas.</param>
            /// <param name="extraCondition">Condición SQL adicional que también debe cumplirse (constante del código).</param>
            public SchemaCheck( string[] columns, string extraCondition )
            {
                var conditions = columns.Select( c =>
                {
                    var parts = c.Split( '.' );
                    return $"COL_LENGTH( 'dbo.{parts[0]}', '{parts[1]}' ) IS NOT NULL";
                } ).ToList();

                if ( !string.IsNullOrEmpty( extraCondition ) )
                {
                    conditions.Add( extraCondition );
                }

                _sql = "SELECT CASE WHEN " + string.Join( " AND ", conditions ) + " THEN 1 ELSE 0 END";
            }

            public bool Exists( RockContext rockContext )
            {
                lock ( _lock )
                {
                    if ( _exists || ( DateTime.UtcNow - _checkedUtc ).TotalSeconds < 60 )
                    {
                        return _exists;
                    }
                }

                var exists = rockContext.Database.SqlQuery<int>( _sql ).FirstOrDefault() == 1;

                lock ( _lock )
                {
                    _exists = exists;
                    _checkedUtc = DateTime.UtcNow;
                }

                return exists;
            }
        }

        /// <summary><c>QREVENT_SundayService_SlotSettings.sql</c>: puerta y visibilidad por cupo.</summary>
        private static readonly SchemaCheck SlotSettingsSchema = new SchemaCheck(
            "SundayServiceSlot.CheckInOpensMinutesBefore", "SundayServiceSlot.CheckInClosesMinutesAfter", "SundayServiceSlot.ShowInApp" );

        /// <summary>
        /// <c>QREVENT_SundayService_ReservasEspeciales.sql</c>: «Aparece en la app desde» y reservas por grupo. También
        /// exige el SP de confirmar nuevo: con las columnas pero el SP viejo (alguien volvió a correr Step1, Hardening
        /// o StoredProcedures_DB) la pantalla ofrecería «Reservar otro servicio» y el SP cancelaría la del domingo.
        /// </summary>
        private static readonly SchemaCheck SpecialReservationsSchema = new SchemaCheck(
            new[] { "SundayServiceSlot.AppVisibleFromDate", "SundayServiceReservation.SpecialDate" },
            "OBJECT_DEFINITION( OBJECT_ID( 'dbo.sp_SundayServiceReservationConfirm' ) ) LIKE '%@SpecialDate%'" );

        /// <summary>¿Ya se corrió <c>QREVENT_SundayService_SlotSettings.sql</c> (las TRES columnas)?</summary>
        public static bool SlotSettingsColumnsExist( RockContext rockContext )
        {
            return SlotSettingsSchema.Exists( rockContext );
        }

        /// <summary>
        /// ¿Ya se corrió <c>QREVENT_SundayService_ReservasEspeciales.sql</c>? Sin él: una sola reserva activa por
        /// persona (el SP viejo reemplaza cualquiera) y sin «Aparece en la app desde».
        /// </summary>
        public static bool SpecialReservationsColumnsExist( RockContext rockContext )
        {
            return SpecialReservationsSchema.Exists( rockContext );
        }

        /// <summary>
        /// Expresión SQL con los minutos de apertura del cupo cuyo alias es <paramref name="slotAlias"/>
        /// (valor propio o el de omisión). Sin la columna, el valor de omisión fijo.
        /// </summary>
        public static string DoorOpensSqlExpression( RockContext rockContext, string slotAlias )
        {
            return SlotSettingsColumnsExist( rockContext )
                ? $"ISNULL( {slotAlias}.CheckInOpensMinutesBefore, {DefaultDoorOpensMinutesBefore} )"
                : DefaultDoorOpensMinutesBefore.ToString( CultureInfo.InvariantCulture );
        }

        /// <summary>
        /// Expresión SQL con los minutos de cierre (puerta y reserva) del cupo cuyo alias es
        /// <paramref name="slotAlias"/>. Sin la columna, el valor de omisión fijo.
        /// </summary>
        public static string DoorClosesSqlExpression( RockContext rockContext, string slotAlias )
        {
            return SlotSettingsColumnsExist( rockContext )
                ? $"ISNULL( {slotAlias}.CheckInClosesMinutesAfter, {DefaultDoorClosesMinutesAfter} )"
                : DefaultDoorClosesMinutesAfter.ToString( CultureInfo.InvariantCulture );
        }

        /// <summary>
        /// Expresión SQL (bit) de si el cupo se muestra en la app de reservas. Sin la columna, siempre 1.
        /// Oculto = no aparece ni se puede reservar; las reservas que ya existen siguen valiendo en la puerta.
        /// </summary>
        public static string ShowInAppSqlExpression( RockContext rockContext, string slotAlias )
        {
            return SlotSettingsColumnsExist( rockContext )
                ? $"CAST( ISNULL( {slotAlias}.ShowInApp, 1 ) AS bit )"
                : "CAST( 1 AS bit )";
        }

        private const string DoorScriptMissingMessage =
            "Para cambiar el horario de la puerta o la visibilidad en la app falta preparar la base de datos (TI: script QREVENT_SundayService_SlotSettings.sql). "
            + "Mientras tanto todos los servicios se muestran en la app y la puerta abre 15 min antes y cierra 1 h 20 min después del inicio.";

        private const string SpecialReservationsScriptMissingMessage =
            "Para elegir desde cuándo aparece un servicio especial en la app falta preparar la base de datos (TI: script QREVENT_SundayService_ReservasEspeciales.sql). "
            + "Mientras tanto aparece 6 días antes, como los demás.";

        /// <summary>null si la ventana es válida; si no, el mensaje para el usuario. Valores null = no se cambian.</summary>
        private static string ValidateDoorWindow( int? opensMinutes, int? closesMinutes )
        {
            if ( opensMinutes.HasValue && ( opensMinutes.Value < 0 || opensMinutes.Value > MaxDoorOpensMinutesBefore ) )
            {
                return $"La puerta puede abrir desde la hora de inicio hasta {MaxDoorOpensMinutesBefore / 60} horas antes.";
            }

            if ( closesMinutes.HasValue && ( closesMinutes.Value < MinDoorClosesMinutesAfter || closesMinutes.Value > MaxDoorClosesMinutesAfter ) )
            {
                return $"La puerta puede cerrar entre {MinDoorClosesMinutesAfter} minutos y {MaxDoorClosesMinutesAfter / 60} horas después del inicio.";
            }

            return null;
        }

        /// <summary>Expresión SQL (bit): ¿el cupo tiene apertura o cierre propios (no los de omisión)?</summary>
        private static string DoorCustomSqlExpression( RockContext rockContext, string slotAlias )
        {
            return SlotSettingsColumnsExist( rockContext )
                ? $"CAST( CASE WHEN {slotAlias}.CheckInOpensMinutesBefore IS NULL AND {slotAlias}.CheckInClosesMinutesAfter IS NULL THEN 0 ELSE 1 END AS bit )"
                : "CAST( 0 AS bit )";
        }

        #endregion

        #region Ventana de la app de reservas (compartida con SundayServiceRegistration)

        /// <summary>
        /// Días que la app de reservas muestra por omisión: hoy y los 6 siguientes. Así un cupo aparece
        /// <c>DefaultAppWindowDays - 1</c> días antes de su fecha (un domingo, desde el lunes).
        /// </summary>
        public const int DefaultAppWindowDays = 7;

        /// <summary>Primer día en que la app muestra un cupo sin fecha propia.</summary>
        public static DateTime DefaultVisibleFrom( DateTime occurrenceDate )
        {
            return occurrenceDate.Date.AddDays( 1 - DefaultAppWindowDays );
        }

        /// <summary>
        /// Condición SQL: el cupo cuyo alias es <paramref name="slotAlias"/> se ofrece en la app de reservas
        /// el día <paramref name="todayParameter"/> (nombre de un parámetro con la fecha de hoy): está visible
        /// («Mostrar en la app») y ya llegó su fecha de aparición, la propia del servicio especial o, sin ella,
        /// la de <see cref="DefaultVisibleFrom"/>. No revisa que la fecha no haya pasado ni el corte por hora:
        /// eso lo hace quien la usa.
        /// </summary>
        public static string OfferedInAppSqlCondition( RockContext rockContext, string slotAlias, string todayParameter )
        {
            return $"( {ShowInAppSqlExpression( rockContext, slotAlias )} = 1"
                + $" AND COALESCE( {VisibleFromSqlExpression( rockContext, slotAlias )}, DATEADD( DAY, {1 - DefaultAppWindowDays}, {slotAlias}.OccurrenceDate ) ) <= {todayParameter} )";
        }

        /// <summary>
        /// Expresión SQL (date o NULL) con la fecha «Aparece en la app desde» propia del cupo cuyo alias es
        /// <paramref name="slotAlias"/> (columna <c>AppVisibleFromDate</c>). NULL = ventana de omisión, también
        /// mientras no se corra <c>QREVENT_SundayService_ReservasEspeciales.sql</c>.
        /// </summary>
        private static string VisibleFromSqlExpression( RockContext rockContext, string slotAlias )
        {
            return SpecialReservationsColumnsExist( rockContext )
                ? $"{slotAlias}.AppVisibleFromDate"
                : "CAST( NULL AS date )";
        }

        /// <summary>
        /// Expresión SQL (bit): el cupo cuyo alias es <paramref name="slotAlias"/> es de un servicio especial
        /// (su Schedule está en la categoría <see cref="SpecialServiceCategoryGuid"/>). Usa una subconsulta, así
        /// no depende de los JOIN de quien la usa; la consulta debe pasar el parámetro <c>@SpecialGuid</c>.
        /// Misma regla que el SP de confirmar (grupo de reemplazo).
        /// </summary>
        public static string IsSpecialSqlExpression( string slotAlias )
        {
            return $@"CAST( CASE WHEN EXISTS (
        SELECT 1 FROM dbo.[Schedule] xsch INNER JOIN dbo.[Category] xcat ON xcat.Id = xsch.CategoryId
        WHERE xsch.Id = {slotAlias}.ScheduleId AND xcat.[Guid] = @SpecialGuid ) THEN 1 ELSE 0 END AS bit )";
        }

        /// <summary>
        /// Lee la fecha «Visible en la app desde» que manda la pantalla (yyyy-MM-dd; vacío = ventana de omisión).
        /// Una fecha igual a la de omisión se trata como vacía, para que siga a la regla si algún día cambia.
        /// </summary>
        private static bool TryParseVisibleFrom( string value, DateTime occurrenceDate, out DateTime? visibleFrom, out string error )
        {
            visibleFrom = null;
            error = null;

            if ( string.IsNullOrWhiteSpace( value ) )
            {
                return true;
            }

            if ( !DateTime.TryParseExact( value, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date ) )
            {
                error = "La fecha desde la que se ve en la app no es válida.";
                return false;
            }

            if ( date > occurrenceDate.Date )
            {
                error = "El servicio debe aparecer en la app a más tardar el mismo día del servicio.";
                return false;
            }

            // También descarta años mal tecleados (p. ej. 0202), que dejarían el servicio visible desde siempre.
            if ( date < occurrenceDate.Date.AddDays( -MaxSpecialServiceDaysAhead ) )
            {
                error = $"La fecha desde la que se ve en la app no puede ser más de {MaxSpecialServiceDaysAhead} días antes del servicio.";
                return false;
            }

            visibleFrom = date == DefaultVisibleFrom( occurrenceDate ) ? ( DateTime? ) null : date;
            return true;
        }

        #endregion

        #region Attribute Keys

        private static class AttributeKey
        {
            public const string AllowedScheduleIds = "AllowedScheduleIds";
            public const string DefaultCampusId = "DefaultCampusId";
        }

        #endregion

        #region Initialization

        public override object GetObsidianBlockInitialization()
        {
            if ( !IsAdminAuthorized() )
            {
                return new InitBag
                {
                    notAuthorized = true,
                    campuses = new List<OptionBag>()
                };
            }

            using ( var rockContext = new RockContext() )
            {
                var campuses = new CampusService( rockContext )
                    .Queryable()
                    .Where( c => c.IsActive ?? true )
                    .OrderBy( c => c.Order ).ThenBy( c => c.Name )
                    .Select( c => new { c.Id, c.Name } )
                    .ToList()
                    .Select( c => new OptionBag { value = c.Id, text = c.Name } )
                    .ToList();

                return new InitBag
                {
                    notAuthorized = false,
                    campuses = campuses,
                    defaultCampusId = GetAttributeValue( AttributeKey.DefaultCampusId ).AsInteger(),
                    startDate = RockDateTime.Today.ToString( "yyyy-MM-dd" ),
                    endDate = RockDateTime.Today.AddMonths( 3 ).ToString( "yyyy-MM-dd" ),
                    doorColumnReady = SlotSettingsColumnsExist( rockContext ),
                    specialReservationsReady = SpecialReservationsColumnsExist( rockContext ),
                    defaultDoorOpensMinutes = DefaultDoorOpensMinutesBefore,
                    maxDoorOpensMinutes = MaxDoorOpensMinutesBefore,
                    doorClosesMinutes = DefaultDoorClosesMinutesAfter,
                    minDoorClosesMinutes = MinDoorClosesMinutesAfter,
                    maxDoorClosesMinutes = MaxDoorClosesMinutesAfter,
                    registrationWindowDays = DefaultAppWindowDays,
                    todayIso = RockDateTime.Today.ToString( "yyyy-MM-dd" )
                };
            }
        }

        #endregion

        #region Block Actions

        /// <summary>
        /// Devuelve los slots del campus en el rango, agrupados por fecha.
        /// </summary>
        [BlockAction( "GetSlots" )]
        public BlockActionResult GetSlots( GetSlotsRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( bag == null || bag.campusId <= 0 )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            if ( !TryParseRange( bag.startDate, bag.endDate, out var start, out var end, out var rangeError ) )
            {
                return ActionBadRequest( rangeError );
            }

            using ( var rockContext = new RockContext() )
            {
                var sql = @"
SELECT
    s.Id AS SlotId,
    s.OccurrenceDate,
    s.ScheduleId,
    sch.[Name] AS ScheduleName,
    s.Capacity,
    s.ReservedCount,
    s.HoldCount,
    s.IsActive,
    -- Personas ya ingresadas (Status 3). Es un subconjunto de ReservedCount,
    -- que cuenta Status IN (1,3); se muestra como 'X de Y ingresaron'.
    ISNULL( (
        SELECT SUM( r.Quantity )
        FROM dbo.SundayServiceReservation r
        WHERE r.SlotId = s.Id AND r.Status = 3
    ), 0 ) AS CheckedInCount,
    CAST( CASE WHEN cat.[Guid] = @SpecialGuid THEN 1 ELSE 0 END AS bit ) AS IsSpecial,
    sch.iCalendarContent AS ICalendarContent,
    " + DoorOpensSqlExpression( rockContext, "s" ) + @" AS DoorOpensMinutes,
    " + DoorClosesSqlExpression( rockContext, "s" ) + @" AS DoorClosesMinutes,
    " + DoorCustomSqlExpression( rockContext, "s" ) + @" AS DoorIsCustom,
    " + ShowInAppSqlExpression( rockContext, "s" ) + @" AS ShowInApp,
    " + VisibleFromSqlExpression( rockContext, "s" ) + @" AS VisibleFrom
FROM dbo.SundayServiceSlot s
LEFT JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
LEFT JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
WHERE s.CampusId = @CampusId
  AND s.OccurrenceDate >= @StartDate
  AND s.OccurrenceDate <= @EndDate
ORDER BY s.OccurrenceDate, sch.[Name]";

                var rows = rockContext.Database.SqlQuery<SlotListRow>(
                    sql,
                    new SqlParameter( "@CampusId", bag.campusId ),
                    new SqlParameter( "@StartDate", start ),
                    new SqlParameter( "@EndDate", end ),
                    new SqlParameter( "@SpecialGuid", new Guid( SpecialServiceCategoryGuid ) )
                ).ToList();

                var days = rows
                    .GroupBy( r => r.OccurrenceDate.Date )
                    .OrderBy( g => g.Key )
                    .Select( g => new DaySlotsBag
                    {
                        occurrenceDate = g.Key.ToString( "yyyy-MM-dd" ),
                        occurrenceDateText = g.Key.ToString( "dddd, dd MMM yyyy", SpanishCulture ),
                        slots = g.Select( r => ToSlotBag<SlotBag>( r ) ).ToList()
                    } )
                    .ToList();

                return ActionOk( new GetSlotsResponseBag { days = days } );
            }
        }

        /// <summary>
        /// Aplica la plantilla: crea/actualiza slots para cada fecha × horario del rango.
        /// </summary>
        [BlockAction( "Generate" )]
        public BlockActionResult Generate( GenerateRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( bag == null || bag.campusId <= 0 )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            if ( !TryParseRange( bag.startDate, bag.endDate, out var start, out var end, out var rangeError ) )
            {
                return ActionBadRequest( rangeError );
            }

            // Solo horarios de la plantilla de la sede, cada uno con SU día (ver ResolveTemplateDay).
            var templateDays = GetTemplateItems( bag.campusId, out _ ).ToDictionary( i => i.scheduleId, i => i.dayOfWeek );
            var items = ( bag.items ?? new List<GenerateItemBag>() )
                .Where( i => i != null && templateDays.ContainsKey( i.scheduleId ) && i.capacity >= 0 )
                .GroupBy( i => i.scheduleId )
                .ToDictionary( g => g.Key, g => g.First().capacity );

            // Horarios de la plantilla marcados «no visible en la app» (por omisión todos visibles).
            var hiddenScheduleIds = new HashSet<int>( ( bag.items ?? new List<GenerateItemBag>() )
                .Where( i => i != null && i.showInApp == false )
                .Select( i => i.scheduleId ) );

            if ( items.Count == 0 )
            {
                return ActionBadRequest( "Selecciona al menos un horario permitido." );
            }

            var warnings = new List<string>();
            int inserted = 0, updated = 0, reactivated = 0, deactivated = 0, skippedLowCapacity = 0, skippedSpecialDay = 0;

            using ( var rockContext = new RockContext() )
            {
                // 1) Fechas deseadas por horario según su día (uno solo por horario)
                var scheduleIds = items.Keys.ToList();
                var schedules = new ScheduleService( rockContext )
                    .Queryable()
                    .Where( s => scheduleIds.Contains( s.Id ) )
                    .Select( s => new { s.Id, s.Name, s.iCalendarContent } )
                    .ToList();

                var desired = new Dictionary<string, int>(); // "yyyy-MM-dd|scheduleId" -> capacity

                foreach ( var kv in items )
                {
                    var sch = schedules.FirstOrDefault( s => s.Id == kv.Key );
                    if ( sch == null )
                    {
                        warnings.Add( $"El horario {kv.Key} no existe; se omitió." );
                        continue;
                    }

                    var day = ResolveTemplateDay( templateDays[kv.Key], GetICalDays( sch.iCalendarContent ) );

                    if ( day < 0 )
                    {
                        warnings.Add( $"'{sch.Name}' no tiene día en Rock; se omitió." );
                        continue;
                    }

                    foreach ( var date in GetDaysInclusive( start, end, ( DayOfWeek ) day ) )
                    {
                        desired[date.ToString( "yyyy-MM-dd" ) + "|" + kv.Key] = kv.Value;
                    }
                }

                // 2) Slots existentes del rango
                var existing = rockContext.Database.SqlQuery<SlotRow>( @"
SELECT Id AS SlotId, OccurrenceDate, ScheduleId, '' AS ScheduleName, Capacity, ReservedCount, HoldCount, IsActive
FROM dbo.SundayServiceSlot
WHERE CampusId = @CampusId AND OccurrenceDate >= @StartDate AND OccurrenceDate <= @EndDate",
                    new SqlParameter( "@CampusId", bag.campusId ),
                    new SqlParameter( "@StartDate", start ),
                    new SqlParameter( "@EndDate", end )
                ).ToList();

                var existingByKey = existing.ToDictionary(
                    r => r.OccurrenceDate.ToString( "yyyy-MM-dd" ) + "|" + r.ScheduleId,
                    r => r );

                // Servicios especiales del rango. Los días que tienen uno activo se administran a
                // mano desde la lista: la plantilla no crea ni reactiva horarios normales ese día
                // (alguien los desactivó a propósito para dejar solo el especial), y «desactivar los
                // que no estén en la plantilla» nunca apaga un especial.
                var rangeSlots = LoadSlotTimes( rockContext, bag.campusId, start, end );
                var specialSlotIds = new HashSet<int>( rangeSlots.Where( r => r.IsSpecial ).Select( r => r.SlotId ) );
                var datesWithActiveSpecial = new HashSet<DateTime>( rangeSlots
                    .Where( r => r.IsSpecial && r.IsActive )
                    .Select( r => r.OccurrenceDate.Date ) );
                var warnedSpecialDates = new HashSet<DateTime>();

                // Visibilidad en la app: solo si ya se corrió el script de ajustes por cupo.
                var settingsColumns = SlotSettingsColumnsExist( rockContext );
                if ( hiddenScheduleIds.Count > 0 && !settingsColumns )
                {
                    warnings.Add( "No se pudo ocultar de la app: falta preparar la base de datos (script QREVENT_SundayService_SlotSettings.sql). Los horarios quedaron visibles." );
                }

                // 3) Upsert dentro de una sola transacción
                rockContext.WrapTransaction( () =>
                {
                    foreach ( var kv in desired )
                    {
                        var parts = kv.Key.Split( '|' );
                        var date = DateTime.ParseExact( parts[0], "yyyy-MM-dd", CultureInfo.InvariantCulture );
                        var scheduleId = parts[1].AsInteger();
                        var newCapacity = kv.Value;

                        existingByKey.TryGetValue( kv.Key, out var current );
                        var wouldActivate = current == null || !current.IsActive;

                        if ( wouldActivate && datesWithActiveSpecial.Contains( date.Date ) )
                        {
                            skippedSpecialDay++;
                            if ( warnedSpecialDates.Add( date.Date ) )
                            {
                                warnings.Add( $"{parts[0]}: tiene un servicio especial; ese día no se crearon ni reactivaron horarios normales (se administra desde la lista de abajo)." );
                            }

                            continue;
                        }

                        if ( existingByKey.TryGetValue( kv.Key, out var ex ) )
                        {
                            var minNeeded = ex.ReservedCount + ex.HoldCount;

                            if ( bag.overwriteCapacity && newCapacity < minNeeded )
                            {
                                skippedLowCapacity++;
                                warnings.Add( $"{parts[0]}: no se bajó la capacidad a {newCapacity} porque ya hay {minNeeded} lugares tomados (reservas + holds)." );
                                continue;
                            }

                            if ( bag.overwriteCapacity && ex.Capacity != newCapacity )
                            {
                                rockContext.Database.ExecuteSqlCommand(
                                    "UPDATE dbo.SundayServiceSlot SET Capacity = @Capacity, IsActive = 1, ModifiedDateTime = GETDATE() WHERE Id = @Id",
                                    new SqlParameter( "@Capacity", newCapacity ),
                                    new SqlParameter( "@Id", ex.SlotId ) );
                                updated++;
                            }
                            else if ( !ex.IsActive )
                            {
                                rockContext.Database.ExecuteSqlCommand(
                                    "UPDATE dbo.SundayServiceSlot SET IsActive = 1, ModifiedDateTime = GETDATE() WHERE Id = @Id",
                                    new SqlParameter( "@Id", ex.SlotId ) );
                                reactivated++;
                            }

                        }
                        else
                        {
                            rockContext.Database.ExecuteSqlCommand( @"
INSERT INTO dbo.SundayServiceSlot ( CampusId, OccurrenceDate, ScheduleId, Capacity, ReservedCount, HoldCount, IsActive, CreatedDateTime, ModifiedDateTime" + ( settingsColumns && hiddenScheduleIds.Contains( scheduleId ) ? ", ShowInApp" : "" ) + @" )
VALUES ( @CampusId, @OccurrenceDate, @ScheduleId, @Capacity, 0, 0, 1, GETDATE(), GETDATE()" + ( settingsColumns && hiddenScheduleIds.Contains( scheduleId ) ? ", 0" : "" ) + @" )",
                                new SqlParameter( "@CampusId", bag.campusId ),
                                new SqlParameter( "@OccurrenceDate", date ),
                                new SqlParameter( "@ScheduleId", scheduleId ),
                                new SqlParameter( "@Capacity", newCapacity ) );
                            inserted++;
                        }
                    }

                    // 4) Desactivar slots del rango que no están en la plantilla
                    if ( bag.deactivateOthers )
                    {
                        foreach ( var ex in existing )
                        {
                            var key = ex.OccurrenceDate.ToString( "yyyy-MM-dd" ) + "|" + ex.ScheduleId;
                            if ( desired.ContainsKey( key ) || !ex.IsActive || specialSlotIds.Contains( ex.SlotId ) )
                            {
                                continue;
                            }

                            if ( ex.ReservedCount == 0 && ex.HoldCount == 0 )
                            {
                                rockContext.Database.ExecuteSqlCommand(
                                    "UPDATE dbo.SundayServiceSlot SET IsActive = 0, ModifiedDateTime = GETDATE() WHERE Id = @Id",
                                    new SqlParameter( "@Id", ex.SlotId ) );
                                deactivated++;
                            }
                            else
                            {
                                warnings.Add( $"{ex.OccurrenceDate:yyyy-MM-dd}: no se desactivó un horario fuera de plantilla porque tiene {ex.ReservedCount} reservados y {ex.HoldCount} holds." );
                            }
                        }
                    }
                } );
            }

            return ActionOk( new GenerateResponseBag
            {
                inserted = inserted,
                updated = updated,
                reactivated = reactivated,
                deactivated = deactivated,
                skippedLowCapacity = skippedLowCapacity,
                skippedSpecialDay = skippedSpecialDay,
                warnings = warnings
            } );
        }

        /// <summary>
        /// Plantilla de horarios de la sede (la guardada o, si la sede nunca guardó, la del atributo del
        /// bloque) y los horarios de Rock que se le pueden agregar.
        /// </summary>
        [BlockAction( "GetTemplate" )]
        public BlockActionResult GetTemplate( int campusId )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( campusId <= 0 )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            using ( var rockContext = new RockContext() )
            {
                return ActionOk( BuildTemplateBag( rockContext, campusId ) );
            }
        }

        /// <summary>
        /// Guarda la plantilla de horarios de la sede (<see cref="SundayServiceTemplateStore"/>). Un ítem
        /// sin <c>scheduleId</c> pide un horario nuevo (día + hora): se reutiliza el horario activo de
        /// «Service Times» de ese mismo día y hora o, si no hay, se crea uno. Nunca modifica ni borra
        /// horarios de Rock (también los usa el check-in), ni toca cupos o reservas: quitar un horario de
        /// la plantilla solo hace que «Aplicar plantilla» deje de crearle fechas.
        /// </summary>
        [BlockAction( "SaveTemplate" )]
        public BlockActionResult SaveTemplate( SaveTemplateRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            var campus = bag == null ? null : CampusCache.Get( bag.campusId );
            if ( campus == null || campus.IsActive == false )
            {
                return ActionBadRequest( "Selecciona una sede válida." );
            }

            var itemsError = ValidateTemplateItems( bag.items );
            if ( itemsError != null )
            {
                return ActionBadRequest( itemsError );
            }

            using ( var rockContext = new RockContext() )
            {
                var serviceTimesId = CategoryCache.GetId( new Guid( Rock.SystemGuid.Category.SCHEDULE_SERVICE_TIMES ) ) ?? 0;
                var specialId = CategoryCache.GetId( new Guid( SpecialServiceCategoryGuid ) );
                var currentDays = GetTemplateItems( bag.campusId, out _ ).ToDictionary( i => i.scheduleId, i => i.dayOfWeek );
                var schedules = LoadTemplateSchedules( rockContext, bag.items.Select( i => i.scheduleId ).ToList(), serviceTimesId );
                var usedIds = new HashSet<int>( bag.items.Select( i => i.scheduleId ) );
                var now = RockDateTime.Now;

                // Cada ítem con su hora (para ordenar) y, si hay que crearlo, su Schedule nuevo.
                var entries = new List<(SundayServiceTemplateStore.TemplateItem Item, string Time, Schedule New)>();

                foreach ( var i in bag.items )
                {
                    // showInApp queda en true: la visibilidad se maneja con la casilla del modo normal, como antes del 2026-12-03.
                    var item = new SundayServiceTemplateStore.TemplateItem
                    {
                        scheduleId = i.scheduleId,
                        dayOfWeek = i.dayOfWeek,
                        capacity = i.capacity
                    };

                    if ( i.scheduleId > 0 )
                    {
                        var schedule = schedules.FirstOrDefault( s => s.Id == i.scheduleId );
                        if ( schedule == null )
                        {
                            return ActionBadRequest( "Uno de los horarios ya no existe en Rock. Pulsa «Cancelar» y vuelve a abrir la plantilla." );
                        }

                        if ( specialId.HasValue && schedule.CategoryId == specialId )
                        {
                            return ActionBadRequest( $"«{schedule.Name}» es un servicio especial: no va en la plantilla semanal." );
                        }

                        // Lo que ya está en la plantilla se conserva; lo que entra debe ser de los horarios que la pantalla ofrece.
                        var isInTemplate = currentDays.TryGetValue( i.scheduleId, out var savedDay );
                        if ( !isInTemplate && !IsAddable( schedule, serviceTimesId ) )
                        {
                            return ActionBadRequest( $"«{schedule.Name}» no se puede agregar: en Rock ya no es un horario semanal activo. Pulsa «Cancelar» y vuelve a abrir la plantilla." );
                        }

                        // El día no lo elige la pantalla: es el ya guardado o, si el horario es nuevo en la plantilla, su primer día en Rock.
                        if ( i.dayOfWeek != ResolveTemplateDay( isInTemplate ? savedDay : -1, GetICalDays( schedule.iCalendarContent ) ) )
                        {
                            return ActionBadRequest( $"El día de «{schedule.Name}» cambió. Pulsa «Cancelar» y vuelve a abrir la plantilla." );
                        }

                        entries.Add( (item, FormatICalTime( schedule.iCalendarContent ), null) );
                        continue;
                    }

                    TryParseTime( i.time, out var time ); // Ya validada en ValidateTemplateItems.

                    var reuse = schedules
                        .Where( s => IsAddable( s, serviceTimesId )
                            && ( int ) GetICalDays( s.iCalendarContent )[0] == i.dayOfWeek
                            && ExtractICalTime( s.iCalendarContent, "DTSTART:" ) == time )
                        .OrderBy( s => s.Id )
                        .FirstOrDefault();

                    if ( reuse == null )
                    {
                        entries.Add( (item, i.time, new Schedule
                        {
                            Name = BuildTemplateScheduleName( i.dayOfWeek, time ),
                            Description = "Horario de reservas creado desde Configuración Domingos (plantilla) el "
                                + now.ToString( "dd/MM/yyyy HH:mm", CultureInfo.InvariantCulture ) + ".",
                            CategoryId = serviceTimesId,
                            IsActive = true,
                            iCalendarContent = BuildWeeklyICal( i.dayOfWeek, time, now )
                        }) );
                    }
                    else if ( usedIds.Add( reuse.Id ) )
                    {
                        item.scheduleId = reuse.Id;
                        entries.Add( (item, i.time, null) );
                    }
                    else
                    {
                        return ActionBadRequest( $"«{reuse.Name}» ya está en la plantilla." );
                    }
                }

                var toCreate = entries.Where( e => e.New != null ).ToList();
                if ( toCreate.Count > 0 && serviceTimesId == 0 )
                {
                    return ActionBadRequest( "No se puede crear el horario: en Rock falta la categoría de horarios «Service Times». Avisa a TI." );
                }

                var stamp = SundayServiceTemplateStore.Save( bag.campusId, bag.stamp, RequestContext.CurrentPerson.PrimaryAliasId, () =>
                {
                    if ( toCreate.Count > 0 )
                    {
                        // Los horarios nuevos se crean todos o ninguno. La plantilla se escribe después, por
                        // otra conexión (System Setting): si eso fallara, los horarios quedarían creados y el
                        // siguiente «Guardar» los reutiliza por día y hora, sin duplicarlos.
                        rockContext.WrapTransaction( () =>
                        {
                            new ScheduleService( rockContext ).AddRange( toCreate.Select( e => e.New ) );
                            rockContext.SaveChanges();
                        } );

                        toCreate.ForEach( e => e.Item.scheduleId = e.New.Id );
                    }

                    return entries
                        .OrderBy( e => WeekOrder( e.Item.dayOfWeek ) )
                        .ThenBy( e => e.Time )
                        .Select( e => e.Item )
                        .ToList();
                } );

                if ( stamp == null )
                {
                    return ActionConflict( "Otra persona guardó la plantilla de esta sede mientras la editabas. Pulsa «Cancelar» para ver la versión nueva y vuelve a hacer tus cambios." );
                }

                var result = BuildTemplateBag( rockContext, bag.campusId );
                result.message = "Plantilla guardada."
                    + ( toCreate.Count > 0 ? " Horario creado en Rock: " + string.Join( ", ", toCreate.Select( e => "«" + e.New.Name + "»" ) ) + "." : "" );

                return ActionOk( result );
            }
        }

        /// <summary>
        /// Ajusta un slot individual: capacidad, estado activo y/o ventana de la puerta
        /// (<c>doorOpensMinutes</c> / <c>doorClosesMinutes</c>, o <c>resetDoorToDefault</c> para volver
        /// a los valores de omisión). Un valor igual al de omisión se guarda como NULL. En un servicio
        /// especial, también la fecha desde la que se ve en la app (<c>visibleFrom</c>).
        /// </summary>
        [BlockAction( "UpdateSlot" )]
        public BlockActionResult UpdateSlot( UpdateSlotRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            var changesDoor = bag != null && ( bag.doorOpensMinutes.HasValue || bag.doorClosesMinutes.HasValue || bag.resetDoorToDefault );
            var changesSettings = changesDoor || ( bag != null && bag.showInApp.HasValue );
            var changesVisibleFrom = bag != null && bag.visibleFrom != null;

            if ( bag == null || bag.slotId <= 0 || ( !bag.capacity.HasValue && !bag.isActive.HasValue && !changesSettings && !changesVisibleFrom ) )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            var doorError = ValidateDoorWindow( bag.doorOpensMinutes, bag.doorClosesMinutes );
            if ( doorError != null )
            {
                return ActionBadRequest( doorError );
            }

            using ( var rockContext = new RockContext() )
            {
                var row = rockContext.Database.SqlQuery<SlotRow>( @"
SELECT Id AS SlotId, OccurrenceDate, ScheduleId, '' AS ScheduleName, Capacity, ReservedCount, HoldCount, IsActive
FROM dbo.SundayServiceSlot WHERE Id = @Id",
                    new SqlParameter( "@Id", bag.slotId ) ).FirstOrDefault();

                if ( row == null )
                {
                    return ActionOk( new UpdateSlotResponseBag { resultCode = -1, message = "El slot ya no existe." } );
                }

                var taken = row.ReservedCount + row.HoldCount;

                if ( bag.capacity.HasValue && bag.capacity.Value < taken )
                {
                    return ActionOk( new UpdateSlotResponseBag
                    {
                        resultCode = 0,
                        message = $"No puedes bajar la capacidad a {bag.capacity.Value}: ya hay {taken} lugares tomados (reservas + holds)."
                    } );
                }

                if ( bag.isActive.HasValue && !bag.isActive.Value && taken > 0 )
                {
                    return ActionOk( new UpdateSlotResponseBag
                    {
                        resultCode = 0,
                        message = $"No puedes desactivar este horario: tiene {row.ReservedCount} reservados y {row.HoldCount} holds."
                    } );
                }

                // «Aparece en la app desde»: columna del cupo, solo para servicios especiales.
                DateTime? visibleFrom = null;
                if ( changesVisibleFrom )
                {
                    if ( !SpecialReservationsColumnsExist( rockContext ) )
                    {
                        return ActionOk( new UpdateSlotResponseBag { resultCode = 0, message = SpecialReservationsScriptMissingMessage } );
                    }

                    var categoryId = CategoryCache.GetId( new Guid( SpecialServiceCategoryGuid ) );
                    var scheduleCategoryId = new ScheduleService( rockContext ).Queryable()
                        .Where( s => s.Id == row.ScheduleId )
                        .Select( s => s.CategoryId )
                        .FirstOrDefault();

                    if ( !categoryId.HasValue || scheduleCategoryId != categoryId )
                    {
                        return ActionBadRequest( "Solo los servicios especiales tienen fecha propia para aparecer en la app." );
                    }

                    if ( !TryParseVisibleFrom( bag.visibleFrom, row.OccurrenceDate, out visibleFrom, out var visibleFromError ) )
                    {
                        return ActionBadRequest( visibleFromError );
                    }
                }

                // Ya no se bloquea reactivar por «choque» de ventanas: desde 2026-11-20 el escáner
                // valida cada QR contra la ventana de SU propio cupo, así que dos ventanas que se
                // cruzan ya no rechazan reservas válidas. La pantalla solo lo muestra.

                if ( changesSettings && !SlotSettingsColumnsExist( rockContext ) )
                {
                    return ActionOk( new UpdateSlotResponseBag
                    {
                        resultCode = 0,
                        message = DoorScriptMissingMessage
                    } );
                }

                // Columnas de la ventana: reset = las dos a NULL; si no, solo las que vienen (un valor
                // igual al de omisión se guarda NULL para que siga al valor de omisión si algún día cambia).
                var doorSet = "";
                object doorOpensValue = DBNull.Value;
                object doorClosesValue = DBNull.Value;

                if ( bag.resetDoorToDefault )
                {
                    doorSet = ", CheckInOpensMinutesBefore = NULL, CheckInClosesMinutesAfter = NULL";
                }
                else
                {
                    if ( bag.doorOpensMinutes.HasValue )
                    {
                        doorSet += ", CheckInOpensMinutesBefore = @DoorOpens";
                        doorOpensValue = bag.doorOpensMinutes.Value == DefaultDoorOpensMinutesBefore ? ( object ) DBNull.Value : bag.doorOpensMinutes.Value;
                    }

                    if ( bag.doorClosesMinutes.HasValue )
                    {
                        doorSet += ", CheckInClosesMinutesAfter = @DoorCloses";
                        doorClosesValue = bag.doorClosesMinutes.Value == DefaultDoorClosesMinutesAfter ? ( object ) DBNull.Value : bag.doorClosesMinutes.Value;
                    }
                }

                // Visible = NULL (valor de siempre); oculto = 0.
                if ( bag.showInApp.HasValue )
                {
                    doorSet += ", ShowInApp = " + ( bag.showInApp.Value ? "NULL" : "0" );
                }

                // NULL = ventana de omisión.
                if ( changesVisibleFrom )
                {
                    doorSet += ", AppVisibleFromDate = @VisibleFrom";
                }

                rockContext.Database.ExecuteSqlCommand( @"
UPDATE dbo.SundayServiceSlot
SET Capacity = ISNULL( @Capacity, Capacity ),
    IsActive = ISNULL( @IsActive, IsActive ),
    ModifiedDateTime = GETDATE()" + doorSet + @"
WHERE Id = @Id",
                    new SqlParameter( "@Capacity", ( object ) bag.capacity ?? DBNull.Value ),
                    new SqlParameter( "@IsActive", ( object ) bag.isActive ?? DBNull.Value ),
                    new SqlParameter( "@DoorOpens", doorOpensValue ),
                    new SqlParameter( "@DoorCloses", doorClosesValue ),
                    new SqlParameter( "@VisibleFrom", ( object ) visibleFrom ?? DBNull.Value ),
                    new SqlParameter( "@Id", bag.slotId ) );

                return ActionOk( new UpdateSlotResponseBag { resultCode = 1, message = "Guardado." } );
            }
        }

        /// <summary>
        /// Muestra u oculta en la app de reservas TODAS las fechas de un horario dentro del rango (de hoy en
        /// adelante). Es la casilla «Visible en la app» de la plantilla: se aplica al instante, sin «Aplicar
        /// plantilla». Ocultar no toca la puerta: quien ya reservó entra igual.
        /// </summary>
        [BlockAction( "SetScheduleVisibility" )]
        public BlockActionResult SetScheduleVisibility( SetScheduleVisibilityRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( bag == null || bag.campusId <= 0 || bag.scheduleId <= 0 )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            if ( !TryParseRange( bag.startDate, bag.endDate, out var start, out var end, out var rangeError ) )
            {
                return ActionBadRequest( rangeError );
            }

            if ( !GetTemplateItems( bag.campusId, out _ ).Any( i => i.scheduleId == bag.scheduleId ) )
            {
                return ActionBadRequest( "Ese horario no está en la plantilla de la sede." );
            }

            // Las fechas pasadas no se tocan.
            var from = start < RockDateTime.Today ? RockDateTime.Today : start;
            if ( from > end )
            {
                return ActionOk( new SetScheduleVisibilityResponseBag { resultCode = 1, changed = 0, message = "No hay fechas de hoy en adelante en ese rango." } );
            }

            using ( var rockContext = new RockContext() )
            {
                if ( !SlotSettingsColumnsExist( rockContext ) )
                {
                    return ActionOk( new SetScheduleVisibilityResponseBag { resultCode = 0, message = DoorScriptMissingMessage } );
                }

                var changed = rockContext.Database.ExecuteSqlCommand(
                    "UPDATE dbo.SundayServiceSlot SET ShowInApp = " + ( bag.showInApp ? "NULL" : "0" ) + ", ModifiedDateTime = GETDATE() "
                    + "WHERE CampusId = @CampusId AND ScheduleId = @ScheduleId AND OccurrenceDate >= @From AND OccurrenceDate <= @To "
                    + "AND ISNULL( ShowInApp, 1 ) <> " + ( bag.showInApp ? "1" : "0" ),
                    new SqlParameter( "@CampusId", bag.campusId ),
                    new SqlParameter( "@ScheduleId", bag.scheduleId ),
                    new SqlParameter( "@From", from.Date ),
                    new SqlParameter( "@To", end.Date ) );

                var rangeText = from.ToString( "d MMM", SpanishCulture ).Replace( ".", "" ) + " al " + end.ToString( "d MMM", SpanishCulture ).Replace( ".", "" );
                var message = changed == 0
                    ? "No había nada que cambiar en ese rango."
                    : ( bag.showInApp ? "Visible en la app: " : "Oculto en la app: " ) + changed + ( changed == 1 ? " fecha" : " fechas" ) + " (del " + rangeText + ").";

                return ActionOk( new SetScheduleVisibilityResponseBag { resultCode = 1, changed = changed, message = message } );
            }
        }

        /// <summary>
        /// Servicios especiales del campus desde hoy (activos e inactivos), para verlos todos en la
        /// tarjeta «Servicio especial» sin mover el rango de fechas de la lista.
        /// </summary>
        [BlockAction( "GetUpcomingSpecialServices" )]
        public BlockActionResult GetUpcomingSpecialServices( GetSlotsRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( bag == null || bag.campusId <= 0 )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            using ( var rockContext = new RockContext() )
            {
                // Mismas columnas que GetSlots: SlotListRow exige todas (ver su comentario).
                var rows = rockContext.Database.SqlQuery<SlotListRow>( @"
SELECT TOP 100
    s.Id AS SlotId,
    s.OccurrenceDate,
    s.ScheduleId,
    sch.[Name] AS ScheduleName,
    s.Capacity,
    s.ReservedCount,
    s.HoldCount,
    s.IsActive,
    ISNULL( (
        SELECT SUM( r.Quantity )
        FROM dbo.SundayServiceReservation r
        WHERE r.SlotId = s.Id AND r.Status = 3
    ), 0 ) AS CheckedInCount,
    CAST( 1 AS bit ) AS IsSpecial,
    sch.iCalendarContent AS ICalendarContent,
    " + DoorOpensSqlExpression( rockContext, "s" ) + @" AS DoorOpensMinutes,
    " + DoorClosesSqlExpression( rockContext, "s" ) + @" AS DoorClosesMinutes,
    " + DoorCustomSqlExpression( rockContext, "s" ) + @" AS DoorIsCustom,
    " + ShowInAppSqlExpression( rockContext, "s" ) + @" AS ShowInApp,
    " + VisibleFromSqlExpression( rockContext, "s" ) + @" AS VisibleFrom
FROM dbo.SundayServiceSlot s
INNER JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
INNER JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
WHERE s.CampusId = @CampusId
  AND s.OccurrenceDate >= @Today
  AND cat.[Guid] = @SpecialGuid
ORDER BY s.OccurrenceDate, s.Id",
                    new SqlParameter( "@CampusId", bag.campusId ),
                    new SqlParameter( "@Today", RockDateTime.Today ),
                    new SqlParameter( "@SpecialGuid", new Guid( SpecialServiceCategoryGuid ) )
                ).ToList();

                var items = rows
                    .Select( r =>
                    {
                        var item = ToSlotBag<UpcomingSpecialBag>( r );
                        item.occurrenceDateText = r.OccurrenceDate.ToString( "ddd d MMM yyyy", SpanishCulture ).Replace( ".", "" );
                        return item;
                    } )
                    .OrderBy( x => x.occurrenceDate )
                    .ThenBy( x => x.timeText )
                    .ToList();

                return ActionOk( items );
            }
        }

        /// <summary>
        /// Crea un servicio especial (Nochebuena, un domingo con horario distinto, etc.) para
        /// una fecha y hora concretas, sin tocar la configuración de los bloques: crea el
        /// Schedule de una sola fecha en la categoría <see cref="SpecialServiceCategoryGuid"/>
        /// y su slot con la capacidad indicada. La app de reservas lo muestra desde <c>visibleFrom</c>
        /// o, sin ella, en su ventana normal (<see cref="DefaultVisibleFrom"/>); el escáner lo acepta
        /// por la categoría.
        /// </summary>
        [BlockAction( "CreateSpecialService" )]
        public BlockActionResult CreateSpecialService( CreateSpecialServiceRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( bag == null || bag.campusId <= 0 || CampusCache.Get( bag.campusId ) == null )
            {
                return ActionBadRequest( "Selecciona una sede válida." );
            }

            if ( !DateTime.TryParseExact( bag.date ?? "", "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date ) )
            {
                return ActionBadRequest( "Indica la fecha del servicio." );
            }

            if ( !TryParseTime( bag.time, out var time ) )
            {
                return ActionBadRequest( "Indica la hora de inicio del servicio." );
            }

            if ( bag.capacity <= 0 || bag.capacity > 100000 )
            {
                return ActionBadRequest( "La capacidad debe ser mayor que cero." );
            }

            var doorOpens = bag.doorOpensMinutes ?? DefaultDoorOpensMinutesBefore;
            var doorCloses = bag.doorClosesMinutes ?? DefaultDoorClosesMinutesAfter;
            var doorError = ValidateDoorWindow( doorOpens, doorCloses );
            if ( doorError != null )
            {
                return ActionBadRequest( doorError );
            }

            var label = ( bag.name ?? "" ).Trim();
            if ( Regex.IsMatch( label, @"\d{1,2}\s*:\s*\d{2}" ) )
            {
                // La app de reservas ordena los horarios por la hora que aparece en el nombre;
                // una hora escrita a mano que no coincida con la real los desordenaría.
                return ActionBadRequest( "Quita la hora del nombre: se agrega sola con la hora indicada." );
            }

            if ( label.Length == 0 )
            {
                label = "Servicio especial";
            }

            var name = label + " " + DateTime.Today.Add( time ).ToString( "H:mm", CultureInfo.InvariantCulture ) + " h";
            if ( name.Length > 50 )
            {
                return ActionBadRequest( "El nombre es demasiado largo: máximo 40 caracteres." );
            }

            var now = RockDateTime.Now;
            var startDateTime = date.Date.Add( time );

            if ( startDateTime.AddMinutes( doorCloses ) <= now )
            {
                return ActionBadRequest( "Esa fecha y hora ya pasaron (la puerta ya habría cerrado)." );
            }

            if ( date.Date > now.Date.AddDays( MaxSpecialServiceDaysAhead ) )
            {
                return ActionBadRequest( $"La fecha está demasiado lejos (máximo {MaxSpecialServiceDaysAhead} días)." );
            }

            if ( !TryParseVisibleFrom( bag.visibleFrom, date, out var visibleFrom, out var visibleFromError ) )
            {
                return ActionBadRequest( visibleFromError );
            }

            using ( var rockContext = new RockContext() )
            {
                // Sin las columnas solo se admiten los valores de omisión (no hay dónde guardar otros).
                var doorColumn = SlotSettingsColumnsExist( rockContext );
                var hidden = bag.showInApp == false;
                var customDoor = doorOpens != DefaultDoorOpensMinutesBefore || doorCloses != DefaultDoorClosesMinutesAfter || hidden;
                if ( !doorColumn && customDoor )
                {
                    return ActionOk( new CreateSpecialServiceResponseBag
                    {
                        resultCode = 0,
                        message = DoorScriptMissingMessage
                    } );
                }

                if ( visibleFrom.HasValue && !SpecialReservationsColumnsExist( rockContext ) )
                {
                    return ActionOk( new CreateSpecialServiceResponseBag
                    {
                        resultCode = 0,
                        message = SpecialReservationsScriptMissingMessage
                    } );
                }

                // Valor propio solo si difiere del de omisión (si no, NULL): así un cambio futuro del
                // valor de omisión también alcanza a los especiales creados «con lo normal».
                var storeDoor = doorColumn && customDoor;
                object doorOpensValue = doorOpens == DefaultDoorOpensMinutesBefore ? ( object ) DBNull.Value : doorOpens;
                object doorClosesValue = doorCloses == DefaultDoorClosesMinutesAfter ? ( object ) DBNull.Value : doorCloses;

                rockContext.WrapTransaction( () =>
                {
                    var category = GetOrCreateSpecialCategory( rockContext );

                    var schedule = new Schedule
                    {
                        Name = name,
                        Description = "Servicio especial de reservas creado desde Configuración Domingos el "
                            + now.ToString( "dd/MM/yyyy HH:mm", CultureInfo.InvariantCulture )
                            + ( RequestContext?.CurrentPerson != null ? " por " + RequestContext.CurrentPerson.FullName : "" ) + ".",
                        CategoryId = category.Id,
                        IsActive = true,
                        iCalendarContent = BuildICal( startDateTime, NewScheduleDurationMinutes, now )
                    };

                    new ScheduleService( rockContext ).Add( schedule );
                    rockContext.SaveChanges();

                    rockContext.Database.ExecuteSqlCommand( @"
INSERT INTO dbo.SundayServiceSlot ( CampusId, OccurrenceDate, ScheduleId, Capacity, ReservedCount, HoldCount, IsActive, CreatedDateTime, ModifiedDateTime"
    + ( storeDoor ? ", CheckInOpensMinutesBefore, CheckInClosesMinutesAfter, ShowInApp" : "" )
    + ( visibleFrom.HasValue ? ", AppVisibleFromDate" : "" ) + @" )
VALUES ( @CampusId, @OccurrenceDate, @ScheduleId, @Capacity, 0, 0, 1, GETDATE(), GETDATE()"
    + ( storeDoor ? ", @DoorOpens, @DoorCloses, @ShowInApp" : "" )
    + ( visibleFrom.HasValue ? ", @VisibleFrom" : "" ) + @" )",
                        new SqlParameter( "@CampusId", bag.campusId ),
                        new SqlParameter( "@OccurrenceDate", date.Date ),
                        new SqlParameter( "@ScheduleId", schedule.Id ),
                        new SqlParameter( "@Capacity", bag.capacity ),
                        new SqlParameter( "@DoorOpens", doorOpensValue ),
                        new SqlParameter( "@DoorCloses", doorClosesValue ),
                        new SqlParameter( "@ShowInApp", hidden ? ( object ) false : DBNull.Value ),
                        new SqlParameter( "@VisibleFrom", ( object ) visibleFrom ?? DBNull.Value ) );
                } );

                return ActionOk( new CreateSpecialServiceResponseBag
                {
                    resultCode = 1,
                    message = $"Listo: «{name}» el {date.ToString( "dddd d 'de' MMMM", SpanishCulture )}.",
                    scheduleName = name,
                    occurrenceDate = date.ToString( "yyyy-MM-dd" )
                } );
            }
        }

        /// <summary>
        /// Métricas semanales para la pestaña de dashboard: por semana y, dentro de
        /// cada semana, por horario. Reservados / Ingresaron / No vinieron / Pendientes,
        /// siempre en PERSONAS (SUM(Quantity)), para que sea comparable con
        /// ReservedCount.
        ///
        /// Reglas:
        ///  - Reservados  = Status IN (1,3)  (misma fórmula que ReservedCount).
        ///  - Ingresaron  = Status = 3.
        ///  - Un slot es "pasado" si su fecha es anterior a hoy. Solo entonces la
        ///    diferencia Reservados − Ingresaron se reporta como "No vinieron"; para
        ///    hoy y el futuro esa diferencia es "Pendientes" (todavía pueden llegar).
        ///  - Semana = lunes a domingo; se etiqueta por el domingo, que es el día de
        ///    servicio.
        /// No toca esquema ni SPs: se calcula sobre las tablas existentes.
        /// </summary>
        [BlockAction( "GetWeeklyMetrics" )]
        public BlockActionResult GetWeeklyMetrics( GetSlotsRequestBag bag )
        {
            if ( !IsAdminAuthorized() )
            {
                return ActionForbidden( "No autorizado." );
            }

            if ( bag == null || bag.campusId <= 0 )
            {
                return ActionBadRequest( "Parámetros inválidos." );
            }

            if ( !TryParseRange( bag.startDate, bag.endDate, out var start, out var end, out var rangeError ) )
            {
                return ActionBadRequest( rangeError );
            }

            var templateIds = GetTemplateItems( bag.campusId, out _ ).Select( i => i.scheduleId ).ToList();
            var today = RockDateTime.Today;

            using ( var rockContext = new RockContext() )
            {
                var sql = @"
SELECT
    s.Id AS SlotId,
    s.OccurrenceDate,
    s.ScheduleId,
    sch.[Name] AS ScheduleName,
    s.Capacity,
    ISNULL( (
        SELECT SUM( r.Quantity )
        FROM dbo.SundayServiceReservation r
        WHERE r.SlotId = s.Id AND r.Status IN ( 1, 3 )
    ), 0 ) AS ReservedPeople,
    ISNULL( (
        SELECT SUM( r.Quantity )
        FROM dbo.SundayServiceReservation r
        WHERE r.SlotId = s.Id AND r.Status = 3
    ), 0 ) AS CheckedInPeople
FROM dbo.SundayServiceSlot s
LEFT JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
WHERE s.CampusId = @CampusId
  AND s.OccurrenceDate >= @StartDate
  AND s.OccurrenceDate <= @EndDate
ORDER BY s.OccurrenceDate";

                var rows = rockContext.Database.SqlQuery<MetricsSlotRow>(
                    sql,
                    new SqlParameter( "@CampusId", bag.campusId ),
                    new SqlParameter( "@StartDate", start ),
                    new SqlParameter( "@EndDate", end )
                ).ToList();

                var weeks = rows
                    .GroupBy( r => WeekStartMonday( r.OccurrenceDate ) )
                    .OrderBy( g => g.Key )
                    .Select( g =>
                    {
                        var sunday = g.Key.AddDays( 6 );

                        var schedules = g
                            .GroupBy( r => r.ScheduleId )
                            .Select( sg => BuildScheduleMetrics( sg.Key, sg.First().ScheduleName, sg.ToList(), today ) )
                            // Mismo orden que la plantilla de la sede; lo que no está en ella, al final.
                            .OrderBy( m => { var i = templateIds.IndexOf( m.scheduleId ); return i < 0 ? int.MaxValue : i; } )
                            .ThenBy( m => m.scheduleName )
                            .ToList();

                        return new WeekMetricsBag
                        {
                            weekStart = g.Key.ToString( "yyyy-MM-dd" ),
                            sundayDate = sunday.ToString( "yyyy-MM-dd" ),
                            label = "Dom " + sunday.ToString( "d MMM", SpanishCulture ).Replace( ".", "" ),
                            isPast = sunday < today,
                            capacity = schedules.Sum( m => m.capacity ),
                            reserved = schedules.Sum( m => m.reserved ),
                            checkedIn = schedules.Sum( m => m.checkedIn ),
                            noShow = schedules.Sum( m => m.noShow ),
                            pending = schedules.Sum( m => m.pending ),
                            schedules = schedules
                        };
                    } )
                    .ToList();

                return ActionOk( new WeeklyMetricsResponseBag { weeks = weeks } );
            }
        }

        #endregion

        #region Helpers

        /// <summary>Lunes de la semana a la que pertenece la fecha (lunes → domingo).</summary>
        private static DateTime WeekStartMonday( DateTime date )
        {
            var offset = ( ( int ) date.DayOfWeek + 6 ) % 7;
            return date.Date.AddDays( -offset );
        }

        private static ScheduleMetricsBag BuildScheduleMetrics( int scheduleId, string scheduleName, List<MetricsSlotRow> slots, DateTime today )
        {
            var reserved = 0;
            var checkedIn = 0;
            var noShow = 0;
            var pending = 0;
            var capacity = 0;
            var allPast = true;

            foreach ( var s in slots )
            {
                var isPast = s.OccurrenceDate.Date < today;
                var gap = Math.Max( 0, s.ReservedPeople - s.CheckedInPeople );

                reserved += s.ReservedPeople;
                checkedIn += s.CheckedInPeople;
                capacity += s.Capacity;

                if ( isPast )
                {
                    noShow += gap;
                }
                else
                {
                    pending += gap;
                    allPast = false;
                }
            }

            return new ScheduleMetricsBag
            {
                scheduleId = scheduleId,
                scheduleName = scheduleName ?? ( "Schedule " + scheduleId ),
                capacity = capacity,
                reserved = reserved,
                checkedIn = checkedIn,
                noShow = noShow,
                pending = pending,
                isPast = allPast
            };
        }

        private bool IsAdminAuthorized()
        {
            var currentPerson = RequestContext?.CurrentPerson;
            return currentPerson != null && BlockCache.IsAuthorized( Authorization.EDIT, currentPerson );
        }

        /// <summary>
        /// Slots (activos e inactivos) del campus en el rango, con el iCal de su Schedule y si son
        /// servicios especiales. Lo usa la plantilla para respetar los días con servicio especial.
        /// </summary>
        internal static List<SlotTimeRow> LoadSlotTimes( RockContext rockContext, int campusId, DateTime start, DateTime end )
        {
            return rockContext.Database.SqlQuery<SlotTimeRow>( @"
SELECT
    s.Id AS SlotId,
    s.OccurrenceDate,
    ISNULL( sch.[Name], 'Schedule ' + CAST( s.ScheduleId AS varchar(12) ) ) AS ScheduleName,
    sch.iCalendarContent AS ICalendarContent,
    s.IsActive,
    CAST( CASE WHEN cat.[Guid] = @SpecialGuid THEN 1 ELSE 0 END AS bit ) AS IsSpecial
FROM dbo.SundayServiceSlot s
LEFT JOIN dbo.[Schedule] sch ON sch.Id = s.ScheduleId
LEFT JOIN dbo.[Category] cat ON cat.Id = sch.CategoryId
WHERE s.CampusId = @CampusId
  AND s.OccurrenceDate >= @StartDate
  AND s.OccurrenceDate <= @EndDate",
                new SqlParameter( "@CampusId", campusId ),
                new SqlParameter( "@StartDate", start.Date ),
                new SqlParameter( "@EndDate", end.Date ),
                new SqlParameter( "@SpecialGuid", new Guid( SpecialServiceCategoryGuid ) )
            ).ToList();
        }

        private static string FormatICalTime( string iCal )
        {
            var time = ExtractICalTime( iCal, "DTSTART:" );
            return time.HasValue ? DateTime.Today.Add( time.Value ).ToString( "HH:mm", CultureInfo.InvariantCulture ) : "";
        }

        /// <summary>Fila del listado → bag de la pantalla (lista de la semana y «Programados»).</summary>
        private static T ToSlotBag<T>( SlotListRow r ) where T : SlotBag, new()
        {
            return new T
            {
                slotId = r.SlotId,
                scheduleId = r.ScheduleId,
                scheduleName = r.ScheduleName ?? ( "Schedule " + r.ScheduleId ),
                capacity = r.Capacity,
                reservedCount = r.ReservedCount,
                holdCount = r.HoldCount,
                checkedInCount = r.CheckedInCount,
                available = Math.Max( 0, r.Capacity - r.ReservedCount - r.HoldCount ),
                isActive = r.IsActive,
                isSpecial = r.IsSpecial,
                timeText = FormatICalTime( r.ICalendarContent ),
                doorOpensMinutes = r.DoorOpensMinutes,
                doorClosesMinutes = r.DoorClosesMinutes,
                doorIsCustom = r.DoorIsCustom,
                showInApp = r.ShowInApp,
                occurrenceDate = r.OccurrenceDate.ToString( "yyyy-MM-dd" ),
                visibleFrom = r.VisibleFrom?.ToString( "yyyy-MM-dd" ) ?? "",
                defaultVisibleFrom = DefaultVisibleFrom( r.OccurrenceDate ).ToString( "yyyy-MM-dd" )
            };
        }

        private static Category GetOrCreateSpecialCategory( RockContext rockContext )
        {
            var guid = new Guid( SpecialServiceCategoryGuid );
            var categoryService = new CategoryService( rockContext );
            var category = categoryService.Get( guid );

            if ( category != null )
            {
                return category;
            }

            category = new Category
            {
                Guid = guid,
                Name = SpecialServiceCategoryName,
                Description = "Servicios especiales (Nochebuena, cambios de horario) creados desde Configuración Domingos. El escáner de reservas los acepta sin configurar el bloque. No mover sus horarios a otra categoría.",
                EntityTypeId = EntityTypeCache.Get( typeof( Schedule ) ).Id,
                IconCssClass = "fa fa-star",
                IsSystem = false,
                Order = 0
            };

            categoryService.Add( category );
            rockContext.SaveChanges();

            return category;
        }

        /// <summary>
        /// iCal con DTSTART sin zona horaria: es lo que esperan los parsers de este módulo (registro,
        /// escáner y este bloque leen la hora de DTSTART). Mismas líneas y orden que los que guarda Rock.
        /// </summary>
        /// <param name="rrule">Regla de repetición (p. ej. <c>FREQ=WEEKLY;BYDAY=SU</c>); null = una sola fecha.</param>
        private static string BuildICal( DateTime start, int durationMinutes, DateTime now, string rrule = null )
        {
            const string fmt = "yyyyMMdd'T'HHmmss";

            var lines = new List<string>
            {
                "BEGIN:VCALENDAR",
                "PRODID:-//github.com/SparkDevNetwork/Rock//NONSGML Rock//EN",
                "VERSION:2.0",
                "BEGIN:VEVENT",
                "DTEND:" + start.AddMinutes( durationMinutes ).ToString( fmt, CultureInfo.InvariantCulture ),
                "DTSTAMP:" + now.ToString( fmt, CultureInfo.InvariantCulture ),
                "DTSTART:" + start.ToString( fmt, CultureInfo.InvariantCulture )
            };

            if ( rrule != null )
            {
                lines.Add( "RRULE:" + rrule );
            }

            lines.AddRange( new[] { "SEQUENCE:0", "UID:" + Guid.NewGuid().ToString(), "END:VEVENT", "END:VCALENDAR" } );

            return string.Join( "\r\n", lines ) + "\r\n";
        }

        private static bool TryParseRange( string startDate, string endDate, out DateTime start, out DateTime end, out string error )
        {
            start = default;
            end = default;
            error = null;

            if ( !DateTime.TryParseExact( startDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out start )
                 || !DateTime.TryParseExact( endDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out end ) )
            {
                error = "Fechas inválidas.";
                return false;
            }

            if ( start > end )
            {
                error = "La fecha de inicio debe ser anterior a la fecha fin.";
                return false;
            }

            if ( ( end - start ).TotalDays > 400 )
            {
                error = "El rango máximo es de 400 días.";
                return false;
            }

            return true;
        }

        #region Plantilla de horarios

        /// <summary>Máximo de horarios por plantilla (acota el JSON guardado).</summary>
        private const int MaxTemplateItems = 30;

        /// <summary>
        /// Ítems de la plantilla de la sede: la guardada desde la pantalla o, si la sede nunca guardó, la
        /// de siempre (atributo «Allowed Schedule Ids» del bloque, con día -1 = «el primer día del horario
        /// en Rock» y sin capacidad). Es el único punto por el que las acciones saben qué horarios son de
        /// la plantilla. No consulta la BD.
        /// </summary>
        /// <param name="saved">La plantilla guardada; null si la sede usa la del atributo.</param>
        private List<SundayServiceTemplateStore.TemplateItem> GetTemplateItems( int campusId, out SundayServiceTemplateStore.CampusTemplate saved )
        {
            saved = SundayServiceTemplateStore.GetCampus( campusId );

            return saved != null
                ? saved.items
                : ParseCsvInts( GetAttributeValue( AttributeKey.AllowedScheduleIds ) )
                    .Distinct()
                    .Select( id => new SundayServiceTemplateStore.TemplateItem { scheduleId = id, dayOfWeek = -1 } )
                    .ToList();
        }

        /// <summary>
        /// El ÚNICO día de la semana en que la plantilla crea un horario (0 = domingo … 6 = sábado;
        /// -1 = ninguno): el guardado en la plantilla o, sin él (sede que nunca guardó), el primer BYDAY
        /// del horario en Rock. Nunca todos los BYDAY: un «Domingo 7:00 h» que en Rock también tiene de
        /// lunes a sábado (así está en la copia local de prueba desde el 20-nov) no debe crear cupos entre semana. La pantalla, su vista
        /// previa y <see cref="Generate"/> usan esta misma regla.
        /// </summary>
        internal static int ResolveTemplateDay( int templateDay, List<DayOfWeek> rockDays )
        {
            if ( templateDay >= 0 && templateDay <= 6 )
            {
                return templateDay;
            }

            return rockDays.Count > 0 ? ( int ) rockDays[0] : -1;
        }

        /// <summary>Nota de la fila cuando el día de la plantilla no es, sin más, el del horario en Rock; null si coinciden.</summary>
        private static string BuildDayWarning( int day, List<DayOfWeek> rockDays )
        {
            if ( day < 0 )
            {
                return "Este horario no tiene día en Rock: quítalo de la plantilla.";
            }

            if ( !rockDays.Contains( ( DayOfWeek ) day ) )
            {
                return $"En Rock este horario ya no es de {DayName( day )}; aquí se sigue usando el {DayName( day )}.";
            }

            return rockDays.Count > 1 ? $"En Rock este horario también tiene otros días; aquí solo se usa el {DayName( day )}." : null;
        }

        /// <summary>Día en español y en minúsculas («domingo»).</summary>
        private static string DayName( int dayOfWeek )
        {
            return SpanishCulture.DateTimeFormat.GetDayName( ( DayOfWeek ) dayOfWeek );
        }

        /// <summary>Orden de lunes a domingo, como la semana de Métricas (el sábado va antes que el domingo); sin día, al final.</summary>
        private static int WeekOrder( int dayOfWeek )
        {
            return dayOfWeek < 0 ? 7 : ( dayOfWeek + 6 ) % 7;
        }

        /// <summary>¿Horario semanal de Rock con día y hora? Es lo único que la plantilla sabe repetir.</summary>
        private static bool IsWeeklySchedule( string iCal )
        {
            return ( iCal ?? "" ).IndexOf( "FREQ=WEEKLY", StringComparison.OrdinalIgnoreCase ) >= 0
                && GetICalDays( iCal ).Count > 0
                && ExtractICalTime( iCal, "DTSTART:" ).HasValue;
        }

        /// <summary>Nombre de un horario nuevo, como los que ya existen: «Domingo 9:30 h», «Sábado 19:00 h».</summary>
        private static string BuildTemplateScheduleName( int dayOfWeek, TimeSpan time )
        {
            return SpanishCulture.TextInfo.ToTitleCase( DayName( dayOfWeek ) )
                + " " + DateTime.Today.Add( time ).ToString( "H:mm", CultureInfo.InvariantCulture ) + " h";
        }

        /// <summary>iCal semanal de UN día para un horario nuevo; empieza en la primera fecha de ese día desde hoy.</summary>
        private static string BuildWeeklyICal( int dayOfWeek, TimeSpan time, DateTime now )
        {
            var first = GetDaysInclusive( now, now.AddDays( 6 ), ( DayOfWeek ) dayOfWeek )[0];
            return BuildICal( first.Add( time ), NewScheduleDurationMinutes, now, "FREQ=WEEKLY;BYDAY=" + ICalDayTokens[dayOfWeek] );
        }

        /// <summary>HH:mm (24 h) → hora del día.</summary>
        private static bool TryParseTime( string value, out TimeSpan time )
        {
            return TimeSpan.TryParseExact( value ?? "", @"hh\:mm", CultureInfo.InvariantCulture, out time ) && time.TotalHours < 24;
        }

        /// <summary>
        /// null si los ítems que manda la pantalla se pueden guardar; si no, el mensaje. Solo lo que se
        /// sabe sin consultar la BD; que cada horario exista y no sea especial lo revisa <see cref="SaveTemplate"/>.
        /// </summary>
        private static string ValidateTemplateItems( List<SaveTemplateItemBag> items )
        {
            if ( items == null || items.Count == 0 || items.Contains( null ) )
            {
                return "La plantilla necesita al menos un horario.";
            }

            if ( items.Count > MaxTemplateItems )
            {
                return $"La plantilla admite hasta {MaxTemplateItems} horarios.";
            }

            if ( items.Any( i => i.dayOfWeek < 0 || i.dayOfWeek > 6 ) )
            {
                return "Hay un horario sin día: quítalo de la plantilla, no se puede generar.";
            }

            // Capacidad 0 no se guarda (el JSON ya guardado y «Aplicar plantilla» sí la toleran): un horario que no se ofrece se quita.
            if ( items.Any( i => i.capacity < 1 ) )
            {
                return "Pon cuántos lugares tiene cada horario (mínimo 1). Para no ofrecer un horario, quítalo.";
            }

            if ( items.Any( i => i.capacity > SundayServiceTemplateStore.MaxCapacity ) )
            {
                return $"La capacidad de cada horario no puede pasar de {SundayServiceTemplateStore.MaxCapacity}.";
            }

            if ( items.Any( i => i.scheduleId <= 0 && !TryParseTime( i.time, out _ ) ) )
            {
                return "Indica la hora del horario nuevo.";
            }

            // Repetido = el mismo horario de Rock dos veces, o dos horarios nuevos del mismo día y hora.
            var keys = items.Select( i => i.scheduleId > 0 ? i.scheduleId.ToString() : i.dayOfWeek + "|" + i.time ).ToList();

            return keys.Distinct().Count() == keys.Count ? null : "Hay un horario repetido en la plantilla.";
        }

        /// <summary>
        /// Horarios de Rock que necesita la plantilla: los de <paramref name="ids"/> más los activos de
        /// «Service Times» (los que se pueden agregar o reutilizar).
        /// </summary>
        private static List<Schedule> LoadTemplateSchedules( RockContext rockContext, List<int> ids, int serviceTimesId )
        {
            return new ScheduleService( rockContext )
                .Queryable()
                .AsNoTracking()
                .Where( s => ids.Contains( s.Id ) || ( s.IsActive && s.CategoryId == serviceTimesId ) )
                .ToList();
        }

        /// <summary>
        /// ¿Se puede agregar a la plantilla (o reutilizar para un horario nuevo)? Activo, de «Service
        /// Times» y semanal con día y hora. Los servicios especiales viven en otra categoría: quedan fuera.
        /// </summary>
        private static bool IsAddable( Schedule schedule, int serviceTimesId )
        {
            return schedule.IsActive && schedule.CategoryId == serviceTimesId && IsWeeklySchedule( schedule.iCalendarContent );
        }

        /// <summary>
        /// Lo que muestra la pantalla: filas de la plantilla de la sede (guardada o la del atributo, con la
        /// última capacidad usada) y horarios que se pueden agregar. Un horario que ya no existe en Rock
        /// no sale.
        /// </summary>
        private TemplateBag BuildTemplateBag( RockContext rockContext, int campusId )
        {
            var items = GetTemplateItems( campusId, out var saved );
            var serviceTimesId = CategoryCache.GetId( new Guid( Rock.SystemGuid.Category.SCHEDULE_SERVICE_TIMES ) ) ?? 0;
            var schedules = LoadTemplateSchedules( rockContext, items.Select( i => i.scheduleId ).ToList(), serviceTimesId );

            if ( saved == null )
            {
                // Sede que nunca guardó: la capacidad sale del cupo más reciente de cada horario.
                var lastCapacities = rockContext.Database.SqlQuery<ScheduleCapacityRow>( @"
SELECT x.ScheduleId, x.Capacity
FROM (
    SELECT s.ScheduleId, s.Capacity,
           ROW_NUMBER() OVER ( PARTITION BY s.ScheduleId ORDER BY s.OccurrenceDate DESC, s.Id DESC ) AS rn
    FROM dbo.SundayServiceSlot s
    WHERE s.CampusId = @CampusId
) x
WHERE x.rn = 1",
                    new SqlParameter( "@CampusId", campusId )
                ).ToDictionary( r => r.ScheduleId, r => r.Capacity );

                foreach ( var item in items )
                {
                    lastCapacities.TryGetValue( item.scheduleId, out var capacity );
                    item.capacity = capacity;
                }
            }

            var rows = items
                .Join( schedules, i => i.scheduleId, s => s.Id, ( i, s ) =>
                {
                    var row = ToScheduleBag<TemplateRowBag>( s, i.dayOfWeek );
                    row.capacity = i.capacity;
                    return row;
                } );

            return new TemplateBag
            {
                campusId = campusId,
                isSaved = saved != null,
                stamp = saved?.modifiedDateTime ?? "",
                rows = SortByWeek( rows ),
                availableSchedules = SortByWeek( schedules
                    .Where( s => IsAddable( s, serviceTimesId ) )
                    .Select( s => ToScheduleBag<ScheduleBag>( s, -1 ) ) )
            };
        }

        /// <param name="templateDay">Día guardado en la plantilla; -1 = el primero del horario en Rock.</param>
        private static T ToScheduleBag<T>( Schedule schedule, int templateDay ) where T : ScheduleBag, new()
        {
            var rockDays = GetICalDays( schedule.iCalendarContent );
            var day = ResolveTemplateDay( templateDay, rockDays );

            return new T
            {
                id = schedule.Id,
                name = schedule.Name,
                dayOfWeek = day,
                dayText = day >= 0 ? DayName( day ) : "sin día",
                timeText = FormatICalTime( schedule.iCalendarContent ),
                warning = BuildDayWarning( day, rockDays )
            };
        }

        private static List<T> SortByWeek<T>( IEnumerable<T> bags ) where T : ScheduleBag
        {
            return bags
                .OrderBy( b => WeekOrder( b.dayOfWeek ) )
                .ThenBy( b => b.timeText )
                .ThenBy( b => b.name )
                .ToList();
        }

        #endregion

        private static List<int> ParseCsvInts( string csv )
        {
            var list = new List<int>();
            if ( string.IsNullOrWhiteSpace( csv ) )
            {
                return list;
            }

            foreach ( var p in csv.Split( new[] { ',' }, StringSplitOptions.RemoveEmptyEntries ) )
            {
                if ( int.TryParse( p.Trim(), out var n ) && n > 0 )
                {
                    list.Add( n );
                }
            }

            return list;
        }

        private static List<string> ExtractByDayTokens( string iCal )
        {
            var list = new List<string>();
            if ( string.IsNullOrWhiteSpace( iCal ) )
            {
                return list;
            }

            var idx = iCal.IndexOf( "BYDAY=", StringComparison.OrdinalIgnoreCase );
            if ( idx < 0 )
            {
                return list;
            }

            idx += 6;
            var end = iCal.IndexOfAny( new[] { '\r', '\n' }, idx );
            var raw = end >= 0 ? iCal.Substring( idx, end - idx ) : iCal.Substring( idx );

            var semi = raw.IndexOf( ';' );
            if ( semi >= 0 )
            {
                raw = raw.Substring( 0, semi );
            }

            foreach ( var p in raw.Split( new[] { ',' }, StringSplitOptions.RemoveEmptyEntries ) )
            {
                var t = p.Trim().ToUpperInvariant();
                if ( t.Length > 2 )
                {
                    t = t.Substring( t.Length - 2, 2 ); // 1SU, -1SA, etc.
                }

                if ( Array.IndexOf( ICalDayTokens, t ) >= 0 && !list.Contains( t ) )
                {
                    list.Add( t );
                }
            }

            return list;
        }

        /// <summary>Días de iCal en el orden de <see cref="DayOfWeek"/> (0 = domingo).</summary>
        private static readonly string[] ICalDayTokens = { "SU", "MO", "TU", "WE", "TH", "FR", "SA" };

        /// <summary>Días (BYDAY) del horario, en el orden en que los trae su iCal; vacío si no tiene.</summary>
        internal static List<DayOfWeek> GetICalDays( string iCal )
        {
            return ExtractByDayTokens( iCal ).Select( t => ( DayOfWeek ) Array.IndexOf( ICalDayTokens, t ) ).ToList();
        }

        private static TimeSpan? ExtractICalTime( string iCal, string property )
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
            var dtValue = ( end >= 0 ? iCal.Substring( idx, end - idx ) : iCal.Substring( idx ) ).Trim();

            var tIdx = dtValue.IndexOf( 'T' );
            if ( tIdx < 0 || dtValue.Length < tIdx + 5 )
            {
                return null;
            }

            var timePart = dtValue.Substring( tIdx + 1 );
            if ( int.TryParse( timePart.Substring( 0, 2 ), out var hour )
                 && int.TryParse( timePart.Substring( 2, 2 ), out var minute ) )
            {
                return new TimeSpan( hour, minute, 0 );
            }

            return null;
        }

        internal static List<DateTime> GetDaysInclusive( DateTime start, DateTime end, DayOfWeek target )
        {
            var list = new List<DateTime>();
            var daysToTarget = ( ( int ) target - ( int ) start.DayOfWeek + 7 ) % 7;
            var d = start.AddDays( daysToTarget ).Date;

            while ( d <= end.Date )
            {
                list.Add( d );
                d = d.AddDays( 7 );
            }

            return list;
        }

        #endregion

        #region DTOs

        public class InitBag
        {
            public bool notAuthorized { get; set; }
            public List<OptionBag> campuses { get; set; }
            public int defaultCampusId { get; set; }
            public string startDate { get; set; }
            public string endDate { get; set; }

            /// <summary>false = falta el script DoorWindow: la apertura queda fija en el valor de omisión.</summary>
            public bool doorColumnReady { get; set; }

            /// <summary>false = falta QREVENT_SundayService_ReservasEspeciales.sql: sin «Aparece en la app desde».</summary>
            public bool specialReservationsReady { get; set; }

            public int defaultDoorOpensMinutes { get; set; }
            public int maxDoorOpensMinutes { get; set; }
            public int doorClosesMinutes { get; set; }
            public int minDoorClosesMinutes { get; set; }
            public int maxDoorClosesMinutes { get; set; }

            /// <summary>Días que muestra la app de reservas por omisión (<see cref="DefaultAppWindowDays"/>).</summary>
            public int registrationWindowDays { get; set; }

            /// <summary>Hoy según el servidor (yyyy-MM-dd), para no depender del reloj del equipo.</summary>
            public string todayIso { get; set; }
        }

        public class OptionBag
        {
            public int value { get; set; }
            public string text { get; set; }
        }

        /// <summary>Un horario de Rock visto por la plantilla (también los que se le pueden agregar).</summary>
        public class ScheduleBag
        {
            public int id { get; set; }
            public string name { get; set; }

            /// <summary>Único día en que la plantilla lo crea (0 = domingo … 6 = sábado); -1 = sin día.</summary>
            public int dayOfWeek { get; set; }

            public string dayText { get; set; }

            /// <summary>Hora de inicio (DTSTART) en HH:mm; vacío si el Schedule no la trae.</summary>
            public string timeText { get; set; }

            /// <summary>Aviso si en Rock el horario tiene varios días, otro día o ninguno; null si coincide.</summary>
            public string warning { get; set; }
        }

        /// <summary>Fila de la plantilla de una sede.</summary>
        public class TemplateRowBag : ScheduleBag
        {
            public int capacity { get; set; }
        }

        public class TemplateBag
        {
            public int campusId { get; set; }

            /// <summary>false = la sede nunca guardó: las filas salen del atributo «Allowed Schedule Ids» del bloque.</summary>
            public bool isSaved { get; set; }

            /// <summary>Sello de concurrencia: se devuelve tal cual al guardar. Vacío si la sede nunca guardó.</summary>
            public string stamp { get; set; }

            public List<TemplateRowBag> rows { get; set; }

            /// <summary>Horarios activos de «Service Times», semanales y con día. «Agregar horario» usa el de ese día y hora si ya existe.</summary>
            public List<ScheduleBag> availableSchedules { get; set; }

            /// <summary>Solo al guardar: resultado para mostrar.</summary>
            public string message { get; set; }
        }

        public class SaveTemplateItemBag
        {
            /// <summary>Horario de Rock; 0 = horario nuevo (se reutiliza o se crea por <c>dayOfWeek</c> + <c>time</c>).</summary>
            public int scheduleId { get; set; }

            /// <summary>0 = domingo … 6 = sábado. En un horario existente debe ser el que mostró la pantalla.</summary>
            public int dayOfWeek { get; set; }

            /// <summary>HH:mm (24 h). Solo para un horario nuevo.</summary>
            public string time { get; set; }

            /// <summary>Lugares del horario (mínimo 1). La visibilidad no viaja: se guarda siempre visible.</summary>
            public int capacity { get; set; }
        }

        public class SaveTemplateRequestBag
        {
            public int campusId { get; set; }

            /// <summary>El <see cref="TemplateBag.stamp"/> que se leyó.</summary>
            public string stamp { get; set; }

            public List<SaveTemplateItemBag> items { get; set; }
        }

        public class GetSlotsRequestBag
        {
            public int campusId { get; set; }
            public string startDate { get; set; }
            public string endDate { get; set; }
        }

        public class GetSlotsResponseBag
        {
            public List<DaySlotsBag> days { get; set; }
        }

        public class DaySlotsBag
        {
            public string occurrenceDate { get; set; }
            public string occurrenceDateText { get; set; }
            public List<SlotBag> slots { get; set; }
        }

        public class SlotBag
        {
            public int slotId { get; set; }
            public int scheduleId { get; set; }
            public string scheduleName { get; set; }
            public int capacity { get; set; }
            public int reservedCount { get; set; }
            public int holdCount { get; set; }
            public int checkedInCount { get; set; }
            public int available { get; set; }
            public bool isActive { get; set; }
            public bool isSpecial { get; set; }

            /// <summary>Hora de inicio (DTSTART) en HH:mm; vacío si el Schedule no la trae.</summary>
            public string timeText { get; set; }

            /// <summary>Minutos antes del inicio en que abre la puerta (propio o de omisión).</summary>
            public int doorOpensMinutes { get; set; }

            /// <summary>Minutos después del inicio en que cierran puerta y reserva (propio o de omisión).</summary>
            public int doorClosesMinutes { get; set; }

            /// <summary>true si el cupo tiene apertura propia; false = usa el valor de omisión.</summary>
            public bool doorIsCustom { get; set; }

            /// <summary>false = no aparece en la app de reservas (la puerta lo sigue aceptando).</summary>
            public bool showInApp { get; set; }

            /// <summary>Fecha del servicio (yyyy-MM-dd).</summary>
            public string occurrenceDate { get; set; }

            /// <summary>Servicio especial: fecha propia desde la que se ve en la app (yyyy-MM-dd); vacío = la de omisión.</summary>
            public string visibleFrom { get; set; }

            /// <summary>Desde cuándo se ve en la app sin fecha propia (yyyy-MM-dd), ver <see cref="DefaultVisibleFrom"/>.</summary>
            public string defaultVisibleFrom { get; set; }
        }

        public class UpcomingSpecialBag : SlotBag
        {
            public string occurrenceDateText { get; set; }
        }

        public class CreateSpecialServiceRequestBag
        {
            public int campusId { get; set; }

            /// <summary>yyyy-MM-dd</summary>
            public string date { get; set; }

            /// <summary>HH:mm (24 h)</summary>
            public string time { get; set; }

            /// <summary>Opcional; sin hora (se agrega sola).</summary>
            public string name { get; set; }

            public int capacity { get; set; }

            /// <summary>Minutos antes del inicio en que abre la puerta; null = valor de omisión.</summary>
            public int? doorOpensMinutes { get; set; }

            /// <summary>Minutos después del inicio en que cierran puerta y reserva (15 a 360).</summary>
            public int? doorClosesMinutes { get; set; }

            /// <summary>false = no aparece en la app de reservas; null/true = visible.</summary>
            public bool? showInApp { get; set; }

            /// <summary>yyyy-MM-dd desde la que se ve en la app; null o vacío = ventana de omisión.</summary>
            public string visibleFrom { get; set; }
        }

        public class SetScheduleVisibilityRequestBag
        {
            public int campusId { get; set; }
            public int scheduleId { get; set; }
            public string startDate { get; set; }
            public string endDate { get; set; }
            public bool showInApp { get; set; }
        }

        public class SetScheduleVisibilityResponseBag
        {
            public int resultCode { get; set; }
            public int changed { get; set; }
            public string message { get; set; }
        }

        public class CreateSpecialServiceResponseBag
        {
            public int resultCode { get; set; }
            public string message { get; set; }
            public string scheduleName { get; set; }
            public string occurrenceDate { get; set; }
        }

        public class GenerateItemBag
        {
            public int scheduleId { get; set; }
            public int capacity { get; set; }

            /// <summary>false = los cupos que crea no aparecen en la app de reservas; null/true = visibles.</summary>
            public bool? showInApp { get; set; }
        }

        public class GenerateRequestBag
        {
            public int campusId { get; set; }
            public string startDate { get; set; }
            public string endDate { get; set; }
            public List<GenerateItemBag> items { get; set; }
            public bool overwriteCapacity { get; set; }
            public bool deactivateOthers { get; set; }
        }

        public class GenerateResponseBag
        {
            public int inserted { get; set; }
            public int updated { get; set; }
            public int reactivated { get; set; }
            public int deactivated { get; set; }
            public int skippedLowCapacity { get; set; }
            public int skippedSpecialDay { get; set; }
            public List<string> warnings { get; set; }
        }

        public class UpdateSlotRequestBag
        {
            /// <summary>Minutos antes del inicio en que abre la puerta para este cupo (0 a 180).</summary>
            public int? doorOpensMinutes { get; set; }

            /// <summary>Minutos después del inicio en que cierran puerta y reserva; null = valor de omisión.</summary>
            public int? doorClosesMinutes { get; set; }

            /// <summary>true = volver al valor de omisión (NULL en la columna).</summary>
            public bool resetDoorToDefault { get; set; }

            /// <summary>true = visible en la app de reservas; false = oculto; null = no se cambia.</summary>
            public bool? showInApp { get; set; }

            /// <summary>Solo servicios especiales: yyyy-MM-dd desde la que se ve en la app; "" = ventana de omisión; null = no se cambia.</summary>
            public string visibleFrom { get; set; }

            public int slotId { get; set; }
            public int? capacity { get; set; }
            public bool? isActive { get; set; }
        }

        public class UpdateSlotResponseBag
        {
            public int resultCode { get; set; }
            public string message { get; set; }
        }

        private class SlotRow
        {
            public int SlotId { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public int ScheduleId { get; set; }
            public string ScheduleName { get; set; }
            public int Capacity { get; set; }
            public int ReservedCount { get; set; }
            public int HoldCount { get; set; }
            public bool IsActive { get; set; }
        }

        /// <summary>
        /// Fila del listado de GetSlots: SlotRow + personas ingresadas. Es un tipo
        /// aparte a propósito: Generate y UpdateSlot también materializan SlotRow con
        /// un SELECT que no trae CheckedInCount, y EF6 exige que toda propiedad tenga
        /// su columna ("data reader is incompatible"). Agregar la columna a SlotRow
        /// rompía esas dos acciones.
        /// </summary>
        private class SlotListRow : SlotRow
        {
            public int CheckedInCount { get; set; }
            public bool IsSpecial { get; set; }
            public string ICalendarContent { get; set; }
            public int DoorOpensMinutes { get; set; }
            public int DoorClosesMinutes { get; set; }
            public bool DoorIsCustom { get; set; }
            public bool ShowInApp { get; set; }
            public DateTime? VisibleFrom { get; set; }
        }

        /// <summary>Fila de <see cref="LoadSlotTimes"/>. Tipo propio: no reutilizar SlotRow (ver arriba).</summary>
        internal class SlotTimeRow
        {
            public int SlotId { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public string ScheduleName { get; set; }
            public string ICalendarContent { get; set; }
            public bool IsActive { get; set; }
            public bool IsSpecial { get; set; }
        }

        private class MetricsSlotRow
        {
            public int SlotId { get; set; }
            public DateTime OccurrenceDate { get; set; }
            public int ScheduleId { get; set; }
            public string ScheduleName { get; set; }
            public int Capacity { get; set; }
            public int ReservedPeople { get; set; }
            public int CheckedInPeople { get; set; }
        }

        public class ScheduleMetricsBag
        {
            public int scheduleId { get; set; }
            public string scheduleName { get; set; }
            public int capacity { get; set; }
            public int reserved { get; set; }
            public int checkedIn { get; set; }
            public int noShow { get; set; }
            public int pending { get; set; }
            public bool isPast { get; set; }
        }

        public class WeekMetricsBag
        {
            public string weekStart { get; set; }
            public string sundayDate { get; set; }
            public string label { get; set; }
            public bool isPast { get; set; }
            public int capacity { get; set; }
            public int reserved { get; set; }
            public int checkedIn { get; set; }
            public int noShow { get; set; }
            public int pending { get; set; }
            public List<ScheduleMetricsBag> schedules { get; set; }
        }

        public class WeeklyMetricsResponseBag
        {
            public List<WeekMetricsBag> weeks { get; set; }
        }

        private class ScheduleCapacityRow
        {
            public int ScheduleId { get; set; }
            public int Capacity { get; set; }
        }

        #endregion
    }
}
