using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Data.Entity;
using System.Data.SqlClient;
using System.Globalization;
using System.Linq;

using Rock;
using Rock.Attribute;
using Rock.Data;
using Rock.Jobs;
using Rock.Model;
using Rock.Web;
using Rock.Web.Cache;

namespace Rock.Blocks.QREVENT
{
    /// <summary>
    /// Job nocturno de las reservas dominicales: crea SOLO los cupos que faltan de las próximas semanas,
    /// según la plantilla guardada de cada sede (<see cref="SundayServiceTemplateStore"/>).
    /// </summary>
    /// <remarks>
    /// <para>
    /// Solo inserta. Nunca cambia la capacidad de un cupo que ya existe, nunca reactiva uno desactivado
    /// y nunca desactiva ni borra. Los cambios siguen haciéndose con «Aplicar plantilla»
    /// (<see cref="SundayServiceCapacityAdmin.Generate"/>) o desde la lista de la pantalla.
    /// </para>
    /// <para>
    /// Una sede sin plantilla guardada no se toca: aquí NO se usa el respaldo del atributo
    /// «Allowed Schedule Ids» del bloque, porque esa lista es una sola para todas las sedes.
    /// </para>
    /// <para>
    /// Vive en <c>Rock.Blocks.dll</c> (no en un plugin) para compartir con el bloque las reglas de la
    /// plantilla (día único por horario, días con servicio especial). Rock lo encuentra igual: la lista
    /// de clases de «Trabajos programados» recorre todos los DLL de <c>Bin</c> que referencian a Rock.
    /// En esa lista aparece como «Sunday Service Slot Auto Generate Job (Plugin)»: Rock arma ese texto
    /// con el nombre de la clase, no con <c>DisplayName</c>.
    /// </para>
    /// </remarks>
    [DisplayName( "Reservas: crear cupos de las próximas semanas" )]
    [Description( "Reservas dominicales: crea solo los cupos que faltan de las próximas semanas según la plantilla guardada de cada sede. No cambia capacidades, no reactiva ni desactiva cupos y no toca las sedes sin plantilla guardada." )]

    [IntegerField(
        "Semanas adelante",
        Description = "Hasta cuántas semanas adelante deben existir los cupos (de mañana a hoy + N semanas). De 1 a 26; por omisión 8.",
        IsRequired = false,
        DefaultIntegerValue = SundayServiceSlotAutoGenerateJob.DefaultWeeksAhead,
        Order = 0,
        Key = AttributeKey.WeeksAhead )]
    public class SundayServiceSlotAutoGenerateJob : RockJob
    {
        private static class AttributeKey
        {
            public const string WeeksAhead = "WeeksAhead";
        }

        public const int DefaultWeeksAhead = 8;
        public const int MinWeeksAhead = 1;
        public const int MaxWeeksAhead = 26;

        public const string NoTemplatesMessage = "Ninguna sede tiene plantilla guardada: no se creó nada.";

        public SundayServiceSlotAutoGenerateJob()
        {
        }

        #region Ejecución

        /// <inheritdoc />
        public override void Execute()
        {
            var weeksAhead = ClampWeeksAhead( GetAttributeValue( AttributeKey.WeeksAhead ).AsIntegerOrNull() );
            var range = GetDateRange( RockDateTime.Today, weeksAhead );

            // Solo sedes con plantilla guardada (nunca el atributo del bloque).
            var templates = SundayServiceTemplateStore.Parse( SystemSettings.GetValue( SundayServiceTemplateStore.SystemSettingKey ) ).campuses;

            if ( templates.Count == 0 )
            {
                this.Result = NoTemplatesMessage;
                return;
            }

            var lines = new List<string>();
            var warnings = new List<string>();
            var errors = new List<string>();
            Exception firstError = null;

            foreach ( var template in templates.OrderBy( t => t.Key ) )
            {
                var campusId = template.Key;
                var campus = CampusCache.Get( campusId );

                if ( campus == null )
                {
                    warnings.Add( $"La sede {campusId} tiene plantilla guardada pero ya no existe en Rock; se omitió." );
                    continue;
                }

                if ( campus.IsActive == false )
                {
                    lines.Add( $"{campus.Name}: sede inactiva en Rock; no se tocó." );
                    continue;
                }

                try
                {
                    var outcome = ProcessCampus( campusId, template.Value.items, range.Start, range.End );

                    lines.Add( BuildCampusLine( campus.Name, outcome.Inserted, range.Start, range.End, outcome.SkippedSpecialDates ) );
                    warnings.AddRange( outcome.Warnings.Select( w => $"{campus.Name}: {w}" ) );
                }
                catch ( Exception ex )
                {
                    // La transacción de esta sede se deshizo completa; las demás sedes siguen.
                    firstError = firstError ?? ex;
                    errors.Add( $"{campus.Name}: no se creó nada en esta sede. Error: {ex.Message}" );
                    ExceptionLogService.LogException( ex );
                }
            }

            this.Result = BuildResult( lines, warnings, errors );

            if ( errors.Count > 0 )
            {
                // El job queda en error y el mensaje (con el resumen completo) es lo que muestra Rock.
                throw new Exception( this.Result, firstError );
            }

            if ( warnings.Count > 0 )
            {
                // Rock deja el job en «Warning» y muestra this.Result.
                throw new RockJobWarningException( this.Result );
            }
        }

        /// <summary>
        /// Crea los cupos que faltan de una sede dentro de una sola transacción. Si algo falla, lanza la
        /// excepción y la sede queda como estaba.
        /// </summary>
        private static CampusOutcome ProcessCampus( int campusId, List<SundayServiceTemplateStore.TemplateItem> items, DateTime start, DateTime end )
        {
            using ( var rockContext = new RockContext() )
            {
                var scheduleIds = items.Select( i => i.scheduleId ).Distinct().ToList();
                var schedules = new ScheduleService( rockContext )
                    .Queryable()
                    .AsNoTracking()
                    .Where( s => scheduleIds.Contains( s.Id ) )
                    .Select( s => new ScheduleInfo { Id = s.Id, Name = s.Name, IsActive = s.IsActive, ICalendarContent = s.iCalendarContent } )
                    .ToList();

                // Visibilidad en la app: solo si ya se corrió el script de ajustes por cupo (igual que Generate).
                var settingsColumns = SundayServiceCapacityAdmin.SlotSettingsColumnsExist( rockContext );

                // Cupos de la sede desde el inicio del rango (activos e inactivos) y, además, la fecha más
                // reciente de cada horario aunque sea anterior: de ella se copia «oculto en la app».
                var existing = rockContext.Database.SqlQuery<ExistingSlot>( @"
SELECT s.OccurrenceDate, s.ScheduleId, " + ( settingsColumns ? "s.ShowInApp" : "CAST( NULL AS bit )" ) + @" AS ShowInApp
FROM dbo.SundayServiceSlot s
WHERE s.CampusId = @CampusId
  AND s.ScheduleId IS NOT NULL
  AND ( s.OccurrenceDate >= @StartDate
        OR s.OccurrenceDate = ( SELECT MAX( x.OccurrenceDate ) FROM dbo.SundayServiceSlot x WHERE x.CampusId = s.CampusId AND x.ScheduleId = s.ScheduleId ) )",
                    new SqlParameter( "@CampusId", campusId ),
                    new SqlParameter( "@StartDate", start.Date )
                ).ToList();

                // Días con un servicio especial activo: misma detección que Generate.
                var datesWithActiveSpecial = SundayServiceCapacityAdmin.LoadSlotTimes( rockContext, campusId, start, end )
                    .Where( r => r.IsSpecial && r.IsActive )
                    .Select( r => r.OccurrenceDate.Date )
                    .ToList();

                var plan = PlanMissingSlots( items, schedules, existing, datesWithActiveSpecial, start, end );
                var inserted = 0;

                if ( plan.Inserts.Count > 0 )
                {
                    rockContext.WrapTransaction( () =>
                    {
                        foreach ( var slot in plan.Inserts )
                        {
                            if ( InsertSlotIfMissing( rockContext, campusId, slot, settingsColumns ) )
                            {
                                inserted++;
                            }
                        }
                    } );
                }

                return new CampusOutcome
                {
                    Inserted = inserted,
                    Warnings = plan.Warnings,
                    SkippedSpecialDates = plan.SkippedSpecialDates
                };
            }
        }

        /// <summary>
        /// Inserta un cupo con los mismos valores que <see cref="SundayServiceCapacityAdmin.Generate"/>
        /// (puerta y «Aparece en la app desde» quedan en NULL), solo si esa (sede, fecha, horario)
        /// todavía no existe.
        /// </summary>
        /// <returns>true si lo insertó; false si ya existía (otro proceso lo creó entre la lectura y este INSERT).</returns>
        private static bool InsertSlotIfMissing( RockContext rockContext, int campusId, PlannedSlot slot, bool settingsColumns )
        {
            var hide = settingsColumns && slot.HideFromApp;

            try
            {
                var rows = rockContext.Database.ExecuteSqlCommand( @"
INSERT INTO dbo.SundayServiceSlot ( CampusId, OccurrenceDate, ScheduleId, Capacity, ReservedCount, HoldCount, IsActive, CreatedDateTime, ModifiedDateTime" + ( hide ? ", ShowInApp" : "" ) + @" )
SELECT @CampusId, @OccurrenceDate, @ScheduleId, @Capacity, 0, 0, 1, GETDATE(), GETDATE()" + ( hide ? ", 0" : "" ) + @"
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.SundayServiceSlot x
    WHERE x.CampusId = @CampusId AND x.OccurrenceDate = @OccurrenceDate AND x.ScheduleId = @ScheduleId )",
                    new SqlParameter( "@CampusId", campusId ),
                    new SqlParameter( "@OccurrenceDate", slot.OccurrenceDate.Date ),
                    new SqlParameter( "@ScheduleId", slot.ScheduleId ),
                    new SqlParameter( "@Capacity", slot.Capacity ) );

                return rows > 0;
            }
            catch ( SqlException ex ) when ( ex.Number == 2601 || ex.Number == 2627 )
            {
                // Llave duplicada del índice único UX_SundayServiceSlot_Unique: un «Aplicar plantilla»
                // simultáneo creó este mismo cupo después de la guarda NOT EXISTS. El cupo ya existe,
                // que es lo que se quería; el error es de la sentencia y la transacción sigue.
                return false;
            }
        }

        #endregion

        #region Lógica pura (sin base de datos; la prueban las unitarias)

        /// <summary>Semanas adelante dentro de 1–26; sin valor, 8.</summary>
        internal static int ClampWeeksAhead( int? weeksAhead )
        {
            if ( !weeksAhead.HasValue )
            {
                return DefaultWeeksAhead;
            }

            return Math.Min( MaxWeeksAhead, Math.Max( MinWeeksAhead, weeksAhead.Value ) );
        }

        /// <summary>Rango que cubre el job: de mañana a hoy + N×7 días, ambos inclusive.</summary>
        internal static (DateTime Start, DateTime End) GetDateRange( DateTime today, int weeksAhead )
        {
            return (today.Date.AddDays( 1 ), today.Date.AddDays( ClampWeeksAhead( weeksAhead ) * 7 ));
        }

        /// <summary>
        /// Decide qué cupos hay que insertar en una sede. No consulta nada: recibe todo.
        /// </summary>
        /// <param name="templateItems">Plantilla guardada de la sede.</param>
        /// <param name="schedules">Horarios de Rock de la plantilla (los que existan).</param>
        /// <param name="existingSlots">
        /// Cupos que ya existen en la sede, activos o inactivos: al menos todos los del rango y la fecha
        /// más reciente de cada horario.
        /// </param>
        /// <param name="datesWithActiveSpecial">Fechas del rango con un servicio especial activo.</param>
        /// <param name="start">Primer día del rango (inclusive).</param>
        /// <param name="end">Último día del rango (inclusive).</param>
        internal static SlotPlan PlanMissingSlots(
            IEnumerable<SundayServiceTemplateStore.TemplateItem> templateItems,
            IEnumerable<ScheduleInfo> schedules,
            IEnumerable<ExistingSlot> existingSlots,
            IEnumerable<DateTime> datesWithActiveSpecial,
            DateTime start,
            DateTime end )
        {
            var plan = new SlotPlan();

            var scheduleById = ( schedules ?? Enumerable.Empty<ScheduleInfo>() )
                .Where( s => s != null )
                .GroupBy( s => s.Id )
                .ToDictionary( g => g.Key, g => g.First() );

            var existing = ( existingSlots ?? Enumerable.Empty<ExistingSlot>() ).Where( e => e != null ).ToList();
            var existingKeys = new HashSet<string>( existing.Select( e => SlotKey( e.OccurrenceDate, e.ScheduleId ) ) );

            // Horarios cuya fecha más reciente (activa o no) está oculta en la app: sus fechas nuevas nacen ocultas.
            var hiddenScheduleIds = new HashSet<int>( existing
                .GroupBy( e => e.ScheduleId )
                .Where( g => g.OrderByDescending( e => e.OccurrenceDate ).First().ShowInApp == false )
                .Select( g => g.Key ) );

            var specialDates = new HashSet<DateTime>( ( datesWithActiveSpecial ?? Enumerable.Empty<DateTime>() ).Select( d => d.Date ) );
            var skippedSpecialDates = new SortedSet<DateTime>();
            var seenScheduleIds = new HashSet<int>();

            foreach ( var item in templateItems ?? Enumerable.Empty<SundayServiceTemplateStore.TemplateItem>() )
            {
                if ( item == null || !seenScheduleIds.Add( item.scheduleId ) )
                {
                    continue;
                }

                if ( !scheduleById.TryGetValue( item.scheduleId, out var schedule ) )
                {
                    plan.Warnings.Add( $"el horario {item.scheduleId} de la plantilla ya no existe en Rock; se omitió." );
                    continue;
                }

                var name = string.IsNullOrWhiteSpace( schedule.Name ) ? $"Horario {schedule.Id}" : schedule.Name.Trim();

                if ( !schedule.IsActive )
                {
                    plan.Warnings.Add( $"'{name}' está inactivo en Rock; se omitió." );
                    continue;
                }

                if ( item.capacity < 1 )
                {
                    plan.Warnings.Add( $"'{name}' tiene capacidad {item.capacity} en la plantilla (mínimo 1); se omitió." );
                    continue;
                }

                // Un solo día por horario, la misma regla que la pantalla y Generate.
                var day = SundayServiceCapacityAdmin.ResolveTemplateDay( item.dayOfWeek, SundayServiceCapacityAdmin.GetICalDays( schedule.ICalendarContent ) );

                if ( day < 0 )
                {
                    plan.Warnings.Add( $"'{name}' no tiene día en Rock; se omitió." );
                    continue;
                }

                foreach ( var date in SundayServiceCapacityAdmin.GetDaysInclusive( start, end, ( DayOfWeek ) day ) )
                {
                    if ( existingKeys.Contains( SlotKey( date, item.scheduleId ) ) )
                    {
                        // Ya existe (activo o inactivo): no se toca.
                        continue;
                    }

                    if ( specialDates.Contains( date ) )
                    {
                        // Día con servicio especial activo: se administra a mano, no se crean horarios normales.
                        skippedSpecialDates.Add( date );
                        continue;
                    }

                    plan.Inserts.Add( new PlannedSlot
                    {
                        OccurrenceDate = date,
                        ScheduleId = item.scheduleId,
                        Capacity = item.capacity,
                        HideFromApp = hiddenScheduleIds.Contains( item.scheduleId )
                    } );
                }
            }

            // Por fecha; dentro de la fecha, en el orden de la plantilla (OrderBy es estable).
            plan.Inserts = plan.Inserts.OrderBy( s => s.OccurrenceDate ).ToList();
            plan.SkippedSpecialDates = skippedSpecialDates.ToList();

            return plan;
        }

        private static string SlotKey( DateTime date, int scheduleId )
        {
            return date.ToString( "yyyy-MM-dd", CultureInfo.InvariantCulture ) + "|" + scheduleId.ToString( CultureInfo.InvariantCulture );
        }

        /// <summary>Línea del resultado de una sede procesada.</summary>
        internal static string BuildCampusLine( string campusName, int inserted, DateTime start, DateTime end, IEnumerable<DateTime> skippedSpecialDates )
        {
            var rangeText = $"del {FormatDay( start )} al {FormatDay( end )}";
            string line;

            if ( inserted == 0 )
            {
                line = $"{campusName}: sin cambios, 0 cupos creados ({rangeText}).";
            }
            else
            {
                line = $"{campusName}: {inserted} {( inserted == 1 ? "cupo creado" : "cupos creados" )} ({rangeText}).";
            }

            var special = ( skippedSpecialDates ?? Enumerable.Empty<DateTime>() ).Select( FormatDay ).Distinct().ToList();

            if ( special.Count > 0 )
            {
                line += $" Con servicio especial (ese día no se crean horarios normales): {string.Join( ", ", special )}.";
            }

            return line;
        }

        /// <summary>Texto completo del resultado: una línea por sede, después los avisos y los errores.</summary>
        internal static string BuildResult( IEnumerable<string> lines, IEnumerable<string> warnings, IEnumerable<string> errors )
        {
            var all = new List<string>( lines ?? Enumerable.Empty<string>() );
            var warningList = ( warnings ?? Enumerable.Empty<string>() ).ToList();
            var errorList = ( errors ?? Enumerable.Empty<string>() ).ToList();

            if ( warningList.Count > 0 )
            {
                all.Add( "Avisos:" );
                all.AddRange( warningList.Select( w => "- " + w ) );
            }

            if ( errorList.Count > 0 )
            {
                all.Add( "Errores:" );
                all.AddRange( errorList.Select( e => "- " + e ) );
            }

            return string.Join( Environment.NewLine, all );
        }

        private static string FormatDay( DateTime date )
        {
            return date.ToString( "dd/MM", CultureInfo.InvariantCulture );
        }

        #endregion

        #region Datos

        /// <summary>Lo que el plan necesita saber de un horario de Rock.</summary>
        public class ScheduleInfo
        {
            public int Id { get; set; }
            public string Name { get; set; }
            public bool IsActive { get; set; }
            public string ICalendarContent { get; set; }
        }

        /// <summary>Cupo que ya existe. <see cref="ShowInApp"/>: false = oculto; null o true = visible.</summary>
        public class ExistingSlot
        {
            public DateTime OccurrenceDate { get; set; }
            public int ScheduleId { get; set; }
            public bool? ShowInApp { get; set; }
        }

        /// <summary>Cupo que hay que insertar.</summary>
        public class PlannedSlot
        {
            public DateTime OccurrenceDate { get; set; }
            public int ScheduleId { get; set; }
            public int Capacity { get; set; }

            /// <summary>true = se inserta con ShowInApp = 0; false = ShowInApp queda en NULL (visible).</summary>
            public bool HideFromApp { get; set; }
        }

        public class SlotPlan
        {
            public List<PlannedSlot> Inserts { get; set; } = new List<PlannedSlot>();

            /// <summary>Horarios de la plantilla que se omitieron y por qué (sin el nombre de la sede).</summary>
            public List<string> Warnings { get; set; } = new List<string>();

            /// <summary>Fechas en que faltaban horarios normales y no se crearon por tener un servicio especial activo.</summary>
            public List<DateTime> SkippedSpecialDates { get; set; } = new List<DateTime>();
        }

        private class CampusOutcome
        {
            public int Inserted { get; set; }
            public List<string> Warnings { get; set; }
            public List<DateTime> SkippedSpecialDates { get; set; }
        }

        #endregion
    }
}
