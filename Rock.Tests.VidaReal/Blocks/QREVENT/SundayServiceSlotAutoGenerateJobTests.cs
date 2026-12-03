using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.ExceptionServices;
using System.Text.RegularExpressions;

using Microsoft.VisualStudio.TestTools.UnitTesting;

using Rock.Blocks.QREVENT;

namespace Rock.Tests.VidaReal.Blocks.QREVENT
{
    /// <summary>
    /// Job «Reservas: crear cupos de las próximas semanas» (2026-12-03): la lógica pura que decide qué
    /// cupos faltan (<c>SundayServiceSlotAutoGenerateJob.PlanMissingSlots</c>), el rango de fechas y el
    /// texto del resultado.
    /// </summary>
    /// <remarks>
    /// No toca base de datos ni System Settings. Todo se llama por reflexión, igual que
    /// <see cref="SundayServiceTemplateTests"/>: el proyecto compila contra cualquier <c>Rock.Blocks.dll</c>
    /// y, si el que se prueba es anterior al job, cada prueba falla diciéndolo.
    /// </remarks>
    [TestClass]
    public class SundayServiceSlotAutoGenerateJobTests
    {
        private const BindingFlags AnyStatic = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static;
        private const BindingFlags AnyNested = BindingFlags.Public | BindingFlags.NonPublic;
        private const string OldDllHint = " ¿El Rock.Blocks.dll que se prueba es de antes del 2026-12-03 (d) (job de cupos)?";

        private const string ICalDomingo = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTEND:20261122T083000\r\nDTSTART:20261122T070000\r\nRRULE:FREQ=WEEKLY;BYDAY=SU\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalSabado = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTEND:20261121T203000\r\nDTSTART:20261121T190000\r\nRRULE:FREQ=WEEKLY;BYDAY=SA\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalJueves = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:20261119T190000\r\nRRULE:FREQ=WEEKLY;BYDAY=TH\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalViernes = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:20261120T190000\r\nRRULE:FREQ=WEEKLY;BYDAY=FR\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalTodosLosDias = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:20261120T070000\r\nRRULE:FREQ=WEEKLY;BYDAY=SU,MO,TU,WE,TH,FR,SA\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalDiario = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:20261116T060000\r\nRRULE:FREQ=DAILY\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";

        /// <summary>Jueves 3 de diciembre de 2026, 10:00. Con 8 semanas el rango va del vie 4-dic al jue 28-ene-2027.</summary>
        private static readonly DateTime Hoy = new DateTime( 2026, 12, 3, 10, 0, 0 );
        private static readonly DateTime Inicio = new DateTime( 2026, 12, 4 );
        private static readonly DateTime Fin = new DateTime( 2027, 1, 28 );

        /// <summary>Los 8 domingos del rango.</summary>
        private static readonly string[] Domingos = { "2026-12-06", "2026-12-13", "2026-12-20", "2026-12-27", "2027-01-03", "2027-01-10", "2027-01-17", "2027-01-24" };

        /// <summary>Los 8 sábados del rango.</summary>
        private static readonly string[] Sabados = { "2026-12-05", "2026-12-12", "2026-12-19", "2026-12-26", "2027-01-02", "2027-01-09", "2027-01-16", "2027-01-23" };

        #region Reflexión

        private static Type JobType
        {
            get
            {
                var type = typeof( SundayServiceCapacityAdmin ).Assembly.GetType( "Rock.Blocks.QREVENT.SundayServiceSlotAutoGenerateJob" );
                Assert.IsNotNull( type, "No existe la clase SundayServiceSlotAutoGenerateJob." + OldDllHint );
                return type;
            }
        }

        private static Type Nested( string name )
        {
            var type = JobType.GetNestedType( name, AnyNested );
            Assert.IsNotNull( type, $"No existe SundayServiceSlotAutoGenerateJob.{name}." + OldDllHint );
            return type;
        }

        private static Type TemplateItemType
        {
            get
            {
                var type = typeof( SundayServiceCapacityAdmin ).Assembly.GetType( "Rock.Blocks.QREVENT.SundayServiceTemplateStore+TemplateItem" );
                Assert.IsNotNull( type, "No existe SundayServiceTemplateStore.TemplateItem." + OldDllHint );
                return type;
            }
        }

        private static object Job( string method, params object[] args )
        {
            var info = JobType.GetMethod( method, AnyStatic );
            Assert.IsNotNull( info, $"No existe SundayServiceSlotAutoGenerateJob.{method}." + OldDllHint );

            try
            {
                return info.Invoke( null, args );
            }
            catch ( TargetInvocationException ex )
            {
                // Que la prueba muestre la excepción real y no la envoltura de la reflexión.
                ExceptionDispatchInfo.Capture( ex.InnerException ).Throw();
                throw;
            }
        }

        private static object Make( Type type, params (string Name, object Value)[] properties )
        {
            var instance = Activator.CreateInstance( type );

            foreach ( var property in properties )
            {
                var info = type.GetProperty( property.Name );
                Assert.IsNotNull( info, $"{type.Name} no tiene la propiedad {property.Name}." );
                info.SetValue( instance, property.Value );
            }

            return instance;
        }

        private static IList TypedList( Type itemType, IEnumerable<object> items )
        {
            var list = ( IList ) Activator.CreateInstance( typeof( List<> ).MakeGenericType( itemType ) );

            foreach ( var item in items )
            {
                list.Add( item );
            }

            return list;
        }

        private static T Get<T>( object target, string property )
        {
            var info = target.GetType().GetProperty( property );
            Assert.IsNotNull( info, $"{target.GetType().Name} no tiene la propiedad {property}." );
            return ( T ) info.GetValue( target );
        }

        private static DateTime Fecha( string yyyyMMdd )
        {
            return DateTime.ParseExact( yyyyMMdd, "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture );
        }

        /// <summary>Resultado de <c>PlanMissingSlots</c> en tipos simples.</summary>
        private sealed class Plan
        {
            public List<(string Date, int ScheduleId, int Capacity, bool Hide)> Inserts { get; set; }
            public List<string> Warnings { get; set; }
            public List<string> SkippedSpecialDates { get; set; }

            public List<string> DatesOf( int scheduleId )
            {
                return Inserts.Where( i => i.ScheduleId == scheduleId ).Select( i => i.Date ).ToList();
            }
        }

        /// <summary>
        /// Llama a <c>PlanMissingSlots</c> con el rango de 8 semanas desde <see cref="Hoy"/> (o el que se pase).
        /// </summary>
        private static Plan PlanFor(
            (int ScheduleId, int Day, int Capacity)[] template,
            (int Id, string Name, bool Active, string ICal)[] schedules,
            (string Date, int ScheduleId, bool? ShowInApp)[] existing = null,
            string[] specialDates = null,
            DateTime? start = null,
            DateTime? end = null )
        {
            var templateList = TypedList( TemplateItemType, template.Select( t => Make( TemplateItemType,
                ("scheduleId", t.ScheduleId), ("dayOfWeek", t.Day), ("capacity", t.Capacity) ) ) );

            var scheduleType = Nested( "ScheduleInfo" );
            var scheduleList = TypedList( scheduleType, schedules.Select( s => Make( scheduleType,
                ("Id", s.Id), ("Name", s.Name), ("IsActive", s.Active), ("ICalendarContent", s.ICal) ) ) );

            var existingType = Nested( "ExistingSlot" );
            var existingList = TypedList( existingType, ( existing ?? new (string, int, bool?)[0] ).Select( e => Make( existingType,
                ("OccurrenceDate", Fecha( e.Date )), ("ScheduleId", e.ScheduleId), ("ShowInApp", e.ShowInApp) ) ) );

            var specials = ( specialDates ?? new string[0] ).Select( Fecha ).ToList();

            var plan = Job( "PlanMissingSlots", templateList, scheduleList, existingList, specials, start ?? Inicio, end ?? Fin );

            return new Plan
            {
                Inserts = Get<IList>( plan, "Inserts" ).Cast<object>()
                    .Select( i => (Get<DateTime>( i, "OccurrenceDate" ).ToString( "yyyy-MM-dd" ), Get<int>( i, "ScheduleId" ), Get<int>( i, "Capacity" ), Get<bool>( i, "HideFromApp" )) )
                    .ToList(),
                Warnings = Get<List<string>>( plan, "Warnings" ),
                SkippedSpecialDates = Get<List<DateTime>>( plan, "SkippedSpecialDates" ).Select( d => d.ToString( "yyyy-MM-dd" ) ).ToList()
            };
        }

        /// <summary>Plantilla de siempre en las pruebas: domingo 7:00 (horario 3, 900) y sábado 19:00 (horario 1, 450).</summary>
        private static readonly (int ScheduleId, int Day, int Capacity)[] PlantillaDomingoYSabado = { (3, 0, 900), (1, 6, 450) };

        private static readonly (int Id, string Name, bool Active, string ICal)[] HorariosDomingoYSabado =
        {
            (3, "Domingo 7:00 h", true, ICalDomingo),
            (1, "Sábado 19:00 h", true, ICalSabado)
        };

        private static string FindInRepo( string relativePath )
        {
            var dir = new DirectoryInfo( Path.GetDirectoryName( typeof( SundayServiceSlotAutoGenerateJobTests ).Assembly.Location ) );
            while ( dir != null )
            {
                var candidate = Path.Combine( dir.FullName, relativePath );
                if ( File.Exists( candidate ) )
                {
                    return candidate;
                }

                dir = dir.Parent;
            }

            return null;
        }

        #endregion

        #region La clase es un job que Rock puede listar

        [TestMethod]
        public void Job_EsUnRockJobPublicoConConstructorVacio()
        {
            Assert.IsTrue( typeof( Rock.Jobs.RockJob ).IsAssignableFrom( JobType ), "Debe heredar de Rock.Jobs.RockJob para aparecer en «Trabajos programados»." );
            Assert.IsTrue( JobType.IsPublic );
            Assert.IsFalse( JobType.IsAbstract );
            Assert.IsNotNull( JobType.GetConstructor( Type.EmptyTypes ), "Rock crea el job con el constructor sin parámetros." );
        }

        [TestMethod]
        public void Job_NombreDescripcionYAtributoSemanasAdelante()
        {
            Assert.AreEqual( "Reservas: crear cupos de las próximas semanas", JobType.GetCustomAttribute<System.ComponentModel.DisplayNameAttribute>()?.DisplayName );
            Assert.IsFalse( string.IsNullOrWhiteSpace( JobType.GetCustomAttribute<System.ComponentModel.DescriptionAttribute>()?.Description ) );

            var field = JobType.GetCustomAttributes<Rock.Attribute.IntegerFieldAttribute>().SingleOrDefault();
            Assert.IsNotNull( field, "Falta el atributo «Semanas adelante»." );
            Assert.AreEqual( "Semanas adelante", field.Name );
            Assert.AreEqual( "WeeksAhead", field.Key );
            Assert.AreEqual( "8", field.DefaultValue );
            Assert.IsFalse( field.IsRequired );
        }

        [TestMethod]
        public void Job_SinPlantillas_MensajeAcordado()
        {
            var message = ( string ) JobType.GetField( "NoTemplatesMessage" )?.GetValue( null );

            Assert.AreEqual( "Ninguna sede tiene plantilla guardada: no se creó nada.", message );
        }

        [TestMethod]
        public void Job_Fuente_SoloInsertaYNuncaUsaElAtributoDelBloque()
        {
            var source = FindInRepo( Path.Combine( "Rock.Blocks", "QREVENT", "SundayServiceSlotAutoGenerateJob.cs" ) );
            if ( source == null )
            {
                Assert.Inconclusive( "No se encontró Rock.Blocks/QREVENT/SundayServiceSlotAutoGenerateJob.cs subiendo desde " + typeof( SundayServiceSlotAutoGenerateJobTests ).Assembly.Location );
            }

            var code = File.ReadAllText( source );

            // Solo INSERT: ni una sentencia que cambie o borre cupos existentes.
            Assert.IsFalse( Regex.IsMatch( code, @"\b(UPDATE|DELETE|MERGE|TRUNCATE)\b" ), "El job no debe tener UPDATE, DELETE, MERGE ni TRUNCATE." );
            var insertCount = Regex.Matches( code, @"\bINSERT INTO\b" ).Count;
            Assert.AreEqual( 1, insertCount, "Debe haber un solo INSERT." );
            StringAssert.Contains( code, "WHERE NOT EXISTS" );

            // Lo que ya existe cuenta esté activo o no: la consulta de existentes no filtra por IsActive.
            Assert.IsFalse( Regex.IsMatch( code, @"\bs\.IsActive\s*=" ), "La consulta de cupos existentes no debe filtrar por IsActive." );

            // Nunca el respaldo del atributo del bloque (aplica a todas las sedes).
            Assert.IsFalse( code.Contains( "GetTemplateItems" ) || code.Contains( "AttributeKey.AllowedScheduleIds" ),
                "El job solo debe leer las plantillas guardadas (SundayServiceTemplateStore)." );
        }

        #endregion

        #region Rango de fechas

        [TestMethod]
        public void GetDateRange_DeMananaAHoyMasOchoSemanas()
        {
            var range = ( ValueTuple<DateTime, DateTime> ) Job( "GetDateRange", Hoy, 8 );

            Assert.AreEqual( Inicio, range.Item1, "Empieza mañana (sin hora)." );
            Assert.AreEqual( Fin, range.Item2, "Termina hoy + 56 días (sin hora)." );
        }

        [TestMethod]
        public void GetDateRange_UnaSemana()
        {
            var range = ( ValueTuple<DateTime, DateTime> ) Job( "GetDateRange", Hoy, 1 );

            Assert.AreEqual( new DateTime( 2026, 12, 4 ), range.Item1 );
            Assert.AreEqual( new DateTime( 2026, 12, 10 ), range.Item2 );
        }

        [TestMethod]
        [DataRow( 0, 7, DisplayName = "0 → 1 semana" )]
        [DataRow( -3, 7, DisplayName = "negativo → 1 semana" )]
        [DataRow( 27, 182, DisplayName = "27 → 26 semanas" )]
        [DataRow( 1000, 182, DisplayName = "1000 → 26 semanas" )]
        public void GetDateRange_SemanasFueraDeRango_SeAcotan( int weeks, int expectedDays )
        {
            var range = ( ValueTuple<DateTime, DateTime> ) Job( "GetDateRange", Hoy, weeks );

            Assert.AreEqual( Hoy.Date.AddDays( expectedDays ), range.Item2 );
        }

        [TestMethod]
        [DataRow( null, 8, DisplayName = "sin valor → 8" )]
        [DataRow( 8, 8, DisplayName = "8" )]
        [DataRow( 1, 1, DisplayName = "mínimo 1" )]
        [DataRow( 26, 26, DisplayName = "máximo 26" )]
        [DataRow( 0, 1, DisplayName = "0 → 1" )]
        [DataRow( -5, 1, DisplayName = "negativo → 1" )]
        [DataRow( 27, 26, DisplayName = "27 → 26" )]
        [DataRow( int.MaxValue, 26, DisplayName = "enorme → 26" )]
        public void ClampWeeksAhead_AcotaDe1A26( int? weeks, int expected )
        {
            Assert.AreEqual( expected, ( int ) Job( "ClampWeeksAhead", weeks ) );
        }

        #endregion

        #region Plan: qué cupos faltan

        [TestMethod]
        public void Plan_SinNadaCreado_CreaLasOchoSemanasDeCadaHorario()
        {
            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado );

            CollectionAssert.AreEqual( Domingos, plan.DatesOf( 3 ) );
            CollectionAssert.AreEqual( Sabados, plan.DatesOf( 1 ) );
            Assert.HasCount( 16, plan.Inserts );
            Assert.IsTrue( plan.Inserts.Where( i => i.ScheduleId == 3 ).All( i => i.Capacity == 900 ), "Capacidad de la plantilla (domingo)." );
            Assert.IsTrue( plan.Inserts.Where( i => i.ScheduleId == 1 ).All( i => i.Capacity == 450 ), "Capacidad de la plantilla (sábado)." );
            Assert.IsTrue( plan.Inserts.All( i => !i.Hide ), "Sin fechas anteriores, nacen visibles." );
            Assert.IsEmpty( plan.Warnings );
            Assert.IsEmpty( plan.SkippedSpecialDates );

            // Ordenado por fecha.
            CollectionAssert.AreEqual( plan.Inserts.Select( i => i.Date ).OrderBy( d => d ).ToList(), plan.Inserts.Select( i => i.Date ).ToList() );
        }

        [TestMethod]
        public void Plan_ConHuecos_CreaSoloLosQueFaltan()
        {
            // Ya existen los dos primeros domingos y un sábado de en medio.
            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado, existing: new (string, int, bool?)[]
            {
                ("2026-12-06", 3, null),
                ("2026-12-13", 3, null),
                ("2026-12-26", 1, null)
            } );

            CollectionAssert.AreEqual( Domingos.Skip( 2 ).ToArray(), plan.DatesOf( 3 ) );
            CollectionAssert.AreEqual( Sabados.Where( d => d != "2026-12-26" ).ToArray(), plan.DatesOf( 1 ) );
            Assert.HasCount( 13, plan.Inserts );
            Assert.IsEmpty( plan.Warnings );
        }

        [TestMethod]
        public void Plan_ElMismoDiaConOtroHorario_NoCuentaComoExistente()
        {
            // El domingo 6 existe el horario 1 (otro horario), no el 3: el 3 de ese día sí falta.
            var plan = PlanFor( new[] { (3, 0, 900) }, HorariosDomingoYSabado, existing: new (string, int, bool?)[] { ("2026-12-06", 1, null) } );

            CollectionAssert.AreEqual( Domingos, plan.DatesOf( 3 ) );
        }

        [TestMethod]
        public void Plan_FechaQueYaExiste_NoSeVuelveAPlanear()
        {
            // El job no distingue estados: un cupo que existe (activo, desactivado a mano o con otra
            // capacidad) nunca entra al plan, y el plan solo sabe insertar.
            var existing = Domingos.Select( d => (d, 3, ( bool? ) null) ).ToArray();

            var plan = PlanFor( new[] { (3, 0, 900) }, HorariosDomingoYSabado, existing: existing );

            Assert.IsEmpty( plan.Inserts );
            Assert.IsEmpty( plan.Warnings );
        }

        [TestMethod]
        public void Plan_Idempotente_ConTodoCreadoNoInsertaNada()
        {
            var first = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado );
            Assert.HasCount( 16, first.Inserts );

            // La segunda corrida ve como existentes los cupos que creó la primera.
            var second = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado,
                existing: first.Inserts.Select( i => (i.Date, i.ScheduleId, ( bool? ) null) ).ToArray() );

            Assert.IsEmpty( second.Inserts );
            Assert.IsEmpty( second.Warnings );
            Assert.IsEmpty( second.SkippedSpecialDates );
        }

        [TestMethod]
        public void Plan_DiaConServicioEspecialActivo_NoCreaHorariosNormalesEseDia()
        {
            // Domingo 20-dic con un servicio especial activo.
            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado, specialDates: new[] { "2026-12-20" } );

            CollectionAssert.AreEqual( Domingos.Where( d => d != "2026-12-20" ).ToArray(), plan.DatesOf( 3 ) );
            CollectionAssert.AreEqual( Sabados, plan.DatesOf( 1 ), "El sábado 19 no tiene especial: se crea." );
            CollectionAssert.AreEqual( new[] { "2026-12-20" }, plan.SkippedSpecialDates );
            Assert.IsEmpty( plan.Warnings, "Un día con especial es lo esperado, no un aviso." );
        }

        [TestMethod]
        public void Plan_DiaConEspecialYHorarioQueYaExiste_NoLoReportaComoSaltado()
        {
            var plan = PlanFor( new[] { (3, 0, 900) }, HorariosDomingoYSabado,
                existing: new (string, int, bool?)[] { ("2026-12-20", 3, null) },
                specialDates: new[] { "2026-12-20" } );

            CollectionAssert.AreEqual( Domingos.Where( d => d != "2026-12-20" ).ToArray(), plan.DatesOf( 3 ) );
            Assert.IsEmpty( plan.SkippedSpecialDates, "Ese día no faltaba nada." );
        }

        [TestMethod]
        public void Plan_UnSoloDiaPorHorario_AunqueEnRockTengaLosSiete()
        {
            var plan = PlanFor( new[] { (3, 0, 900) }, new[] { (3, "Domingo 7:00 h", true, ICalTodosLosDias) } );

            CollectionAssert.AreEqual( Domingos, plan.DatesOf( 3 ) );
        }

        [TestMethod]
        public void Plan_ElDiaDeLaPlantillaManda()
        {
            // En Rock es de sábado; la plantilla dice domingo.
            var plan = PlanFor( new[] { (1, 0, 450) }, HorariosDomingoYSabado );

            CollectionAssert.AreEqual( Domingos, plan.DatesOf( 1 ) );
        }

        [TestMethod]
        public void Plan_Rango_IncluyeMananaYElUltimoDiaPeroNoHoy()
        {
            var plan = PlanFor(
                new[] { (10, 4, 100), (11, 5, 100) },
                new[] { (10, "Jueves 19:00 h", true, ICalJueves), (11, "Viernes 19:00 h", true, ICalViernes) } );

            var jueves = plan.DatesOf( 10 );
            var viernes = plan.DatesOf( 11 );

            // Hoy es jueves 3-dic: no entra. El último día del rango (jueves 28-ene) sí.
            Assert.AreEqual( "2026-12-10", jueves.First() );
            Assert.AreEqual( "2027-01-28", jueves.Last() );
            Assert.HasCount( 8, jueves );

            // Mañana (viernes 4-dic) sí entra.
            Assert.AreEqual( "2026-12-04", viernes.First() );
            Assert.AreEqual( "2027-01-22", viernes.Last() );
            Assert.HasCount( 8, viernes );
        }

        [TestMethod]
        public void Plan_RangoDelJob_UnaSemanaCreaUnaFechaPorHorario()
        {
            var range = ( ValueTuple<DateTime, DateTime> ) Job( "GetDateRange", Hoy, 1 );

            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado, start: range.Item1, end: range.Item2 );

            CollectionAssert.AreEqual( new[] { "2026-12-06" }, plan.DatesOf( 3 ) );
            CollectionAssert.AreEqual( new[] { "2026-12-05" }, plan.DatesOf( 1 ) );
        }

        #endregion

        #region Plan: horarios que se omiten con aviso

        [TestMethod]
        public void Plan_HorarioQueNoExisteEnRock_AvisoYNada()
        {
            // El 99 está en la plantilla pero no en Rock.
            var plan = PlanFor( new[] { (99, 0, 900), (1, 6, 450) }, HorariosDomingoYSabado );

            Assert.IsEmpty( plan.DatesOf( 99 ) );
            Assert.HasCount( 1, plan.Warnings );
            StringAssert.Contains( plan.Warnings[0], "99" );
            StringAssert.Contains( plan.Warnings[0], "ya no existe en Rock" );
            CollectionAssert.AreEqual( Sabados, plan.DatesOf( 1 ), "Los demás horarios siguen." );
        }

        [TestMethod]
        public void Plan_HorarioInactivoEnRock_AvisoYNada()
        {
            var plan = PlanFor( PlantillaDomingoYSabado, new[]
            {
                (3, "Domingo 7:00 h", false, ICalDomingo),
                (1, "Sábado 19:00 h", true, ICalSabado)
            } );

            Assert.IsEmpty( plan.DatesOf( 3 ) );
            Assert.HasCount( 1, plan.Warnings );
            StringAssert.Contains( plan.Warnings[0], "'Domingo 7:00 h' está inactivo en Rock" );
            CollectionAssert.AreEqual( Sabados, plan.DatesOf( 1 ) );
        }

        [TestMethod]
        public void Plan_HorarioSinDia_AvisoYNada()
        {
            // Día -1 (no debería llegar de una plantilla guardada) y un horario diario, sin día en Rock.
            var plan = PlanFor( new[] { (60, -1, 300), (1, 6, 450) }, new[]
            {
                (60, "Mega Sport Camp", true, ICalDiario),
                (1, "Sábado 19:00 h", true, ICalSabado)
            } );

            Assert.IsEmpty( plan.DatesOf( 60 ) );
            Assert.HasCount( 1, plan.Warnings );
            StringAssert.Contains( plan.Warnings[0], "'Mega Sport Camp' no tiene día en Rock" );
            CollectionAssert.AreEqual( Sabados, plan.DatesOf( 1 ) );
        }

        [TestMethod]
        [DataRow( 0, DisplayName = "capacidad 0" )]
        [DataRow( -1, DisplayName = "capacidad negativa" )]
        public void Plan_CapacidadMenorQueUno_AvisoYNada( int capacity )
        {
            var plan = PlanFor( new[] { (3, 0, capacity), (1, 6, 450) }, HorariosDomingoYSabado );

            Assert.IsEmpty( plan.DatesOf( 3 ) );
            Assert.HasCount( 1, plan.Warnings );
            StringAssert.Contains( plan.Warnings[0], "'Domingo 7:00 h' tiene capacidad " + capacity );
            CollectionAssert.AreEqual( Sabados, plan.DatesOf( 1 ) );
        }

        [TestMethod]
        public void Plan_CapacidadUno_SiSeCrea()
        {
            var plan = PlanFor( new[] { (3, 0, 1) }, HorariosDomingoYSabado );

            Assert.HasCount( 8, plan.Inserts );
            Assert.IsTrue( plan.Inserts.All( i => i.Capacity == 1 ) );
        }

        [TestMethod]
        public void Plan_HorarioRepetidoEnLaPlantilla_SoloCuentaElPrimero()
        {
            var plan = PlanFor( new[] { (3, 0, 900), (3, 0, 50) }, HorariosDomingoYSabado );

            Assert.HasCount( 8, plan.Inserts );
            Assert.IsTrue( plan.Inserts.All( i => i.Capacity == 900 ) );
        }

        [TestMethod]
        public void Plan_PlantillaVacia_NoHaceNada()
        {
            var plan = PlanFor( new (int, int, int)[0], HorariosDomingoYSabado );

            Assert.IsEmpty( plan.Inserts );
            Assert.IsEmpty( plan.Warnings );
        }

        #endregion

        #region Plan: visibilidad en la app copiada de la fecha más reciente

        [TestMethod]
        public void Plan_ShowInApp_SeCopiaDeLaFechaMasRecienteDeCadaHorario()
        {
            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado, existing: new (string, int, bool?)[]
            {
                // Domingo: antes visible, la más reciente oculta → las nuevas nacen ocultas.
                ("2026-11-22", 3, null),
                ("2026-11-29", 3, false),

                // Sábado: antes oculto, la más reciente visible → las nuevas nacen visibles.
                ("2026-11-21", 1, false),
                ("2026-11-28", 1, null)
            } );

            Assert.HasCount( 16, plan.Inserts );
            Assert.IsTrue( plan.Inserts.Where( i => i.ScheduleId == 3 ).All( i => i.Hide ), "Domingo: oculto como su fecha más reciente." );
            Assert.IsTrue( plan.Inserts.Where( i => i.ScheduleId == 1 ).All( i => !i.Hide ), "Sábado: visible como su fecha más reciente." );
        }

        [TestMethod]
        public void Plan_ShowInApp_LaFechaMasRecientePuedeEstarDentroDelRango()
        {
            // El 29-nov está visible pero el 6-dic (ya creado, más reciente) está oculto.
            var plan = PlanFor( new[] { (3, 0, 900) }, HorariosDomingoYSabado, existing: new (string, int, bool?)[]
            {
                ("2026-11-29", 3, null),
                ("2026-12-06", 3, false)
            } );

            Assert.HasCount( 7, plan.Inserts );
            Assert.IsTrue( plan.Inserts.All( i => i.Hide ) );
        }

        [TestMethod]
        public void Plan_ShowInApp_VerdaderoONuloEsVisible()
        {
            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado, existing: new (string, int, bool?)[]
            {
                ("2026-11-29", 3, true),
                ("2026-11-28", 1, null)
            } );

            Assert.IsTrue( plan.Inserts.All( i => !i.Hide ) );
        }

        [TestMethod]
        public void Plan_ShowInApp_NoSeMezclaEntreHorarios()
        {
            // El sábado está oculto; el domingo no tiene fechas anteriores → visible.
            var plan = PlanFor( PlantillaDomingoYSabado, HorariosDomingoYSabado, existing: new (string, int, bool?)[] { ("2026-11-28", 1, false) } );

            Assert.IsTrue( plan.Inserts.Where( i => i.ScheduleId == 1 ).All( i => i.Hide ) );
            Assert.IsTrue( plan.Inserts.Where( i => i.ScheduleId == 3 ).All( i => !i.Hide ) );
        }

        #endregion

        #region Texto del resultado

        [TestMethod]
        public void BuildCampusLine_ConCupos()
        {
            Assert.AreEqual( "Punto Central: 16 cupos creados (del 04/12 al 28/01).",
                ( string ) Job( "BuildCampusLine", "Punto Central", 16, Inicio, Fin, new List<DateTime>() ) );
            Assert.AreEqual( "Punto Central: 1 cupo creado (del 04/12 al 28/01).",
                ( string ) Job( "BuildCampusLine", "Punto Central", 1, Inicio, Fin, null ) );
        }

        [TestMethod]
        public void BuildCampusLine_SinCambios()
        {
            Assert.AreEqual( "Punto Central: sin cambios, 0 cupos creados (del 04/12 al 28/01).",
                ( string ) Job( "BuildCampusLine", "Punto Central", 0, Inicio, Fin, new List<DateTime>() ) );
        }

        [TestMethod]
        public void BuildCampusLine_ConDiaDeServicioEspecial()
        {
            var line = ( string ) Job( "BuildCampusLine", "Punto Central", 14, Inicio, Fin, new List<DateTime> { new DateTime( 2026, 12, 20 ), new DateTime( 2026, 12, 24 ) } );

            StringAssert.StartsWith( line, "Punto Central: 14 cupos creados (del 04/12 al 28/01)." );
            StringAssert.Contains( line, "servicio especial" );
            StringAssert.Contains( line, "20/12, 24/12" );
        }

        [TestMethod]
        public void BuildResult_UnaLineaPorSedeYLuegoAvisosYErrores()
        {
            var result = ( string ) Job( "BuildResult",
                new List<string> { "Punto A: 16 cupos creados (del 04/12 al 28/01).", "Punto B: sin cambios, 0 cupos creados (del 04/12 al 28/01)." },
                new List<string> { "Punto A: 'Domingo 7:00 h' está inactivo en Rock; se omitió." },
                new List<string> { "Punto C: no se creó nada en esta sede. Error: tiempo de espera." } );

            var lines = result.Split( new[] { Environment.NewLine }, StringSplitOptions.None );

            CollectionAssert.AreEqual( new[]
            {
                "Punto A: 16 cupos creados (del 04/12 al 28/01).",
                "Punto B: sin cambios, 0 cupos creados (del 04/12 al 28/01).",
                "Avisos:",
                "- Punto A: 'Domingo 7:00 h' está inactivo en Rock; se omitió.",
                "Errores:",
                "- Punto C: no se creó nada en esta sede. Error: tiempo de espera."
            }, lines );
        }

        [TestMethod]
        public void BuildResult_SinAvisosNiErrores_SoloLasSedes()
        {
            var result = ( string ) Job( "BuildResult", new List<string> { "Punto A: 16 cupos creados (del 04/12 al 28/01)." }, new List<string>(), null );

            Assert.AreEqual( "Punto A: 16 cupos creados (del 04/12 al 28/01).", result );
        }

        #endregion
    }
}
