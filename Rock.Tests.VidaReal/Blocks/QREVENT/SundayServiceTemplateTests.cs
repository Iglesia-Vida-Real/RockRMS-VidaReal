using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Runtime.ExceptionServices;
using System.Text.RegularExpressions;

using Microsoft.VisualStudio.TestTools.UnitTesting;

using Rock.Blocks.QREVENT;

namespace Rock.Tests.VidaReal.Blocks.QREVENT
{
    /// <summary>
    /// Plantilla de horarios guardada por sede (2026-12-03): lectura tolerante del JSON
    /// (<c>SundayServiceTemplateStore</c>), unión de horarios del escáner y la lógica pura del editor de
    /// <see cref="SundayServiceCapacityAdmin"/> (un solo día por horario, nombre e iCal de un horario
    /// nuevo, validación de lo que manda la pantalla).
    /// </summary>
    /// <remarks>
    /// No toca base de datos ni System Settings. Todo se llama por reflexión, también la clase nueva: así
    /// el proyecto compila contra cualquier <c>Rock.Blocks.dll</c> y, si el de <c>RockWeb\Bin</c> es
    /// anterior al cambio, cada prueba falla diciéndolo en vez de romper la compilación de las demás.
    /// </remarks>
    [TestClass]
    public class SundayServiceTemplateTests
    {
        private const BindingFlags AnyStatic = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static;
        private const string OldDllHint = " ¿RockWeb\\Bin\\Rock.Blocks.dll es de antes del 2026-12-03 (editor de la plantilla)?";

        /// <summary>«Domingo 7:00 h» como está en la copia local de prueba (BYDAY con los siete días desde el 2026-11-20).</summary>
        private const string ICalDomingoTodosLosDias = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nDTEND:20261120T153000\r\nDTSTART:20261120T070000\r\nRRULE:FREQ=WEEKLY;BYDAY=SU,MO,TU,WE,TH,FR,SA\r\nSEQUENCE:0\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalSabado = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTEND:20261121T203000\r\nDTSTART:20261121T190000\r\nRRULE:FREQ=WEEKLY;BYDAY=SA\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalDiario = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTEND:20261116T150000\r\nDTSTART:20261116T060000\r\nRRULE:FREQ=DAILY\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        private const string ICalLunesYDomingo = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:20261116T060000\r\nRRULE:FREQ=WEEKLY;BYDAY=MO,SU\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";

        /// <summary>Jueves 3 de diciembre de 2026, 10:00.</summary>
        private static readonly DateTime Jueves = new DateTime( 2026, 12, 3, 10, 0, 0 );

        #region Reflexión

        private static Type StoreType
        {
            get
            {
                var type = typeof( SundayServiceCapacityAdmin ).Assembly.GetType( "Rock.Blocks.QREVENT.SundayServiceTemplateStore" );
                Assert.IsNotNull( type, "No existe la clase SundayServiceTemplateStore." + OldDllHint );
                return type;
            }
        }

        private static object Call( Type type, string method, params object[] args )
        {
            var info = type.GetMethod( method, AnyStatic );
            Assert.IsNotNull( info, $"No existe {type.Name}.{method}." + OldDllHint );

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

        private static object Store( string method, params object[] args )
        {
            return Call( StoreType, method, args );
        }

        private static object Admin( string method, params object[] args )
        {
            return Call( typeof( SundayServiceCapacityAdmin ), method, args );
        }

        private static T Get<T>( object target, string property )
        {
            var info = target.GetType().GetProperty( property );
            Assert.IsNotNull( info, $"{target.GetType().Name} no tiene la propiedad {property}." );
            return ( T ) info.GetValue( target );
        }

        /// <summary>Sedes con plantilla (CampusId → plantilla) del resultado de <c>Parse</c>.</summary>
        private static Dictionary<int, object> Campuses( string json )
        {
            var campuses = Get<IDictionary>( Store( "Parse", json ), "campuses" );
            return campuses.Keys.Cast<int>().ToDictionary( id => id, id => campuses[id] );
        }

        private static List<object> Items( object campusTemplate )
        {
            return Get<IList>( campusTemplate, "items" ).Cast<object>().ToList();
        }

        private static List<int> ICalDays( string iCal )
        {
            return ( ( IEnumerable ) Admin( "GetICalDays", iCal ) ).Cast<DayOfWeek>().Select( d => ( int ) d ).ToList();
        }

        /// <summary>Día de la plantilla (o -1 = sede que nunca guardó) contra el iCal del horario en Rock.</summary>
        private static int ResolveDay( int templateDay, string iCal )
        {
            return ( int ) Admin( "ResolveTemplateDay", templateDay, Admin( "GetICalDays", iCal ) );
        }

        private static string DayWarning( int day, string iCal )
        {
            return ( string ) Admin( "BuildDayWarning", day, Admin( "GetICalDays", iCal ) );
        }

        /// <summary>Lo que manda la pantalla al guardar: (scheduleId, día, hora, capacidad) por horario.</summary>
        private static string Validate( params (int ScheduleId, int Day, string Time, int Capacity)[] items )
        {
            var itemType = typeof( SundayServiceCapacityAdmin ).GetNestedType( "SaveTemplateItemBag" );
            Assert.IsNotNull( itemType, "No existe SundayServiceCapacityAdmin.SaveTemplateItemBag." + OldDllHint );

            var list = ( IList ) Activator.CreateInstance( typeof( List<> ).MakeGenericType( itemType ) );

            foreach ( var i in items )
            {
                var item = Activator.CreateInstance( itemType );
                itemType.GetProperty( "scheduleId" ).SetValue( item, i.ScheduleId );
                itemType.GetProperty( "dayOfWeek" ).SetValue( item, i.Day );
                itemType.GetProperty( "time" ).SetValue( item, i.Time );
                itemType.GetProperty( "capacity" ).SetValue( item, i.Capacity );
                list.Add( item );
            }

            return ( string ) Admin( "ValidateTemplateItems", list );
        }

        #endregion

        #region Almacén: lectura tolerante del JSON

        [TestMethod]
        [DataRow( ( string ) null, DisplayName = "null (el System Setting no existe)" )]
        [DataRow( "", DisplayName = "vacío" )]
        [DataRow( "   ", DisplayName = "solo espacios" )]
        [DataRow( "{", DisplayName = "JSON cortado" )]
        [DataRow( "esto no es json", DisplayName = "texto cualquiera" )]
        [DataRow( "[]", DisplayName = "un arreglo" )]
        [DataRow( "null", DisplayName = "null de JSON" )]
        [DataRow( "{}", DisplayName = "objeto vacío" )]
        [DataRow( "{\"version\":1,\"campuses\":null}", DisplayName = "campuses null" )]
        [DataRow( "{\"campuses\":{\"central\":{\"items\":[]}}}", DisplayName = "sede que no es un número" )]
        [DataRow( "{\"campuses\":{\"2\":{\"items\":[{\"scheduleId\":\"tres\"}]}}}", DisplayName = "scheduleId que no es un número" )]
        [DataRow( "{\"campuses\":{\"2\":{\"items\":[{\"scheduleId\":99999999999}]}}}", DisplayName = "scheduleId fuera de int" )]
        [DataRow( "{\"campuses\":{\"2\":null}}", DisplayName = "sede null" )]
        [DataRow( "{\"campuses\":{\"2\":{\"items\":null}}}", DisplayName = "items null" )]
        public void Parse_JsonInservible_SinPlantillasYSinExcepcion( string json )
        {
            Assert.IsEmpty( Campuses( json ) );
        }

        [TestMethod]
        public void Parse_JsonValido_LeeLaPlantillaDeLaSede()
        {
            var campuses = Campuses( "{ \"version\":1, \"campuses\": { \"2\": { \"items\":[ { \"scheduleId\":3, \"dayOfWeek\":0, \"capacity\":900, \"showInApp\":true }, { \"scheduleId\":1, \"dayOfWeek\":6, \"capacity\":450, \"showInApp\":false } ], \"modifiedDateTime\":\"2026-12-03T10:00:00.000\", \"modifiedByPersonAliasId\":123 } } }" );

            CollectionAssert.AreEqual( new[] { 2 }, campuses.Keys );

            var campus = campuses[2];
            Assert.AreEqual( "2026-12-03T10:00:00.000", Get<string>( campus, "modifiedDateTime" ) );
            Assert.AreEqual( 123, Get<int?>( campus, "modifiedByPersonAliasId" ) );

            var items = Items( campus );
            Assert.HasCount( 2, items );
            Assert.AreEqual( 3, Get<int>( items[0], "scheduleId" ) );
            Assert.AreEqual( 0, Get<int>( items[0], "dayOfWeek" ) );
            Assert.AreEqual( 900, Get<int>( items[0], "capacity" ) );
            Assert.IsTrue( Get<bool>( items[0], "showInApp" ) );
            Assert.AreEqual( 6, Get<int>( items[1], "dayOfWeek" ) );
            Assert.IsFalse( Get<bool>( items[1], "showInApp" ) );
        }

        [TestMethod]
        public void Parse_SinShowInApp_EsVisible()
        {
            var items = Items( Campuses( "{\"campuses\":{\"2\":{\"items\":[{\"scheduleId\":3,\"dayOfWeek\":0,\"capacity\":900}]}}}" )[2] );

            Assert.IsTrue( Get<bool>( items[0], "showInApp" ) );
        }

        [TestMethod]
        public void Parse_DescartaLosHorariosQueNoSePuedenUsar()
        {
            // Solo el 3 y el 4 son utilizables; el segundo 3 está repetido y gana el primero.
            var json = "{\"campuses\":{\"2\":{\"items\":["
                + "{\"scheduleId\":3,\"dayOfWeek\":0,\"capacity\":900},"
                + "null,"
                + "{\"scheduleId\":0,\"dayOfWeek\":0,\"capacity\":10},"
                + "{\"scheduleId\":-5,\"dayOfWeek\":0,\"capacity\":10},"
                + "{\"scheduleId\":10,\"dayOfWeek\":7,\"capacity\":10},"
                + "{\"scheduleId\":11,\"dayOfWeek\":-1,\"capacity\":10},"
                + "{\"scheduleId\":12,\"dayOfWeek\":0,\"capacity\":-1},"
                + "{\"scheduleId\":13,\"dayOfWeek\":0,\"capacity\":100001},"
                + "{\"scheduleId\":3,\"dayOfWeek\":6,\"capacity\":1},"
                + "{\"scheduleId\":4,\"dayOfWeek\":0,\"capacity\":0}"
                + "]}}}";

            var items = Items( Campuses( json )[2] );

            CollectionAssert.AreEqual( new[] { 3, 4 }, items.Select( i => Get<int>( i, "scheduleId" ) ).ToArray() );
            Assert.AreEqual( 900, Get<int>( items[0], "capacity" ) );
        }

        [TestMethod]
        public void Parse_DescartaSedesSinHorariosUtilizablesOSinIdPositivo()
        {
            // La sede 3 se queda sin horarios y la 0 y la -1 no son sedes: esas sedes siguen con la lista del bloque.
            var json = "{\"campuses\":{"
                + "\"2\":{\"items\":[{\"scheduleId\":3,\"dayOfWeek\":0,\"capacity\":900}]},"
                + "\"3\":{\"items\":[{\"scheduleId\":0,\"dayOfWeek\":0,\"capacity\":900}]},"
                + "\"0\":{\"items\":[{\"scheduleId\":3,\"dayOfWeek\":0,\"capacity\":900}]},"
                + "\"-1\":{\"items\":[{\"scheduleId\":3,\"dayOfWeek\":0,\"capacity\":900}]}"
                + "}}";

            var campuses = Campuses( json );

            CollectionAssert.AreEqual( new[] { 2 }, campuses.Keys );
        }

        [TestMethod]
        public void Serialize_IdaYVuelta_ConservaLaPlantilla()
        {
            var original = "{\"version\":1,\"campuses\":{\"2\":{\"items\":[{\"scheduleId\":3,\"dayOfWeek\":0,\"capacity\":900,\"showInApp\":false}],\"modifiedDateTime\":\"2026-12-03T10:00:00.000\",\"modifiedByPersonAliasId\":123}}}";

            var json = ( string ) Store( "Serialize", Store( "Parse", original ) );
            var campus = Campuses( json )[2];
            var item = Items( campus ).Single();

            // La forma del JSON es la documentada: sedes por Id y campos en camelCase.
            StringAssert.Contains( json, "\"campuses\":{\"2\":{" );
            StringAssert.Contains( json, "\"scheduleId\":3" );
            Assert.AreEqual( "2026-12-03T10:00:00.000", Get<string>( campus, "modifiedDateTime" ) );
            Assert.AreEqual( 123, Get<int?>( campus, "modifiedByPersonAliasId" ) );
            Assert.AreEqual( 0, Get<int>( item, "dayOfWeek" ) );
            Assert.AreEqual( 900, Get<int>( item, "capacity" ) );
            Assert.IsFalse( Get<bool>( item, "showInApp" ) );
        }

        [TestMethod]
        public void SystemSetting_ClaveYGuidFijos()
        {
            // Cambiar la clave dejaría huérfanas las plantillas ya guardadas.
            Assert.AreEqual( "com.vidareal.QREVENT.SundayServiceTemplate", ( string ) StoreType.GetField( "SystemSettingKey" )?.GetRawConstantValue() );
            Assert.AreEqual( new Guid( "041f8116-8136-4178-8c88-95ab73abf38b" ), new Guid( ( string ) StoreType.GetField( "SystemSettingGuid" )?.GetRawConstantValue() ) );
        }

        #endregion

        #region Escáner: unión de horarios

        private static List<int> Union( IEnumerable<int> first, IEnumerable<int> second )
        {
            return ( List<int> ) Store( "UnionScheduleIds", first, second );
        }

        [TestMethod]
        public void UnionScheduleIds_SumaLosDeLaPlantillaSinRepetir()
        {
            // Atributo del escáner + plantilla guardada de su sede (60 y 61 se agregaron desde la pantalla).
            var ids = Union( new[] { 1, 3, 4, 28 }, new[] { 3, 60, 4, 61 } );

            CollectionAssert.AreEqual( new[] { 1, 3, 4, 28, 60, 61 }, ids );
        }

        [TestMethod]
        public void UnionScheduleIds_SinPlantilla_MandaLaListaDelBloque()
        {
            CollectionAssert.AreEqual( new[] { 1, 3, 4 }, Union( new[] { 1, 3, 4 }, new int[0] ) );
            CollectionAssert.AreEqual( new[] { 1, 3, 4 }, Union( new[] { 1, 3, 4 }, null ) );
        }

        [TestMethod]
        public void UnionScheduleIds_ListaDelBloqueVacia_UsaLaPlantilla()
        {
            CollectionAssert.AreEqual( new[] { 60, 61 }, Union( null, new[] { 60, 61 } ) );
            Assert.IsEmpty( Union( null, null ) );
        }

        [TestMethod]
        public void UnionScheduleIds_SoloEnterosPositivos()
        {
            // El escáner concatena estos Ids en su SQL: nada que no sea un entero positivo.
            var ids = Union( new[] { 0, -1, 3 }, new[] { int.MinValue, 60, 0 } );

            CollectionAssert.AreEqual( new[] { 3, 60 }, ids );
            StringAssert.Matches( string.Join( ",", ids ), new Regex( @"^\d+(,\d+)*$" ) );
        }

        #endregion

        #region Un solo día por horario

        [TestMethod]
        public void GetICalDays_DevuelveLosDiasEnElOrdenDelICal()
        {
            CollectionAssert.AreEqual( new[] { 0, 1, 2, 3, 4, 5, 6 }, ICalDays( ICalDomingoTodosLosDias ) );
            CollectionAssert.AreEqual( new[] { 6 }, ICalDays( ICalSabado ) );
            CollectionAssert.AreEqual( new[] { 1, 0 }, ICalDays( ICalLunesYDomingo ) );
            Assert.IsEmpty( ICalDays( ICalDiario ) );
            Assert.IsEmpty( ICalDays( null ) );
        }

        [TestMethod]
        public void ResolveTemplateDay_SinPlantillaGuardada_SoloElPrimerDiaDelHorario()
        {
            // El error que se corrigió: «Domingo 7:00 h» creaba cupos de lunes a sábado.
            Assert.AreEqual( 0, ResolveDay( -1, ICalDomingoTodosLosDias ) );
            Assert.AreEqual( 6, ResolveDay( -1, ICalSabado ) );
            Assert.AreEqual( 1, ResolveDay( -1, ICalLunesYDomingo ) );
        }

        [TestMethod]
        public void ResolveTemplateDay_HorarioSinDia_NoSeGenera()
        {
            Assert.AreEqual( -1, ResolveDay( -1, ICalDiario ) );
            Assert.AreEqual( -1, ResolveDay( -1, null ) );
        }

        [TestMethod]
        public void ResolveTemplateDay_ConPlantillaGuardada_MandaElDiaGuardado()
        {
            // Aunque el check-in cambie los días del horario en Rock, la plantilla sigue creando su día.
            Assert.AreEqual( 0, ResolveDay( 0, ICalDomingoTodosLosDias ) );
            Assert.AreEqual( 0, ResolveDay( 0, ICalSabado ) );
            Assert.AreEqual( 6, ResolveDay( 6, ICalDiario ) );
        }

        [TestMethod]
        public void ResolveTemplateDay_DiaGuardadoFueraDeRango_VuelveAlPrimerDia()
        {
            Assert.AreEqual( 6, ResolveDay( 7, ICalSabado ) );
            Assert.AreEqual( 6, ResolveDay( -3, ICalSabado ) );
        }

        [TestMethod]
        public void BuildDayWarning_AvisaSoloCuandoRockNoCoincide()
        {
            Assert.IsNull( DayWarning( 6, ICalSabado ), "Un horario de un solo día que coincide no lleva aviso." );
            Assert.AreEqual( "En Rock este horario también tiene otros días; aquí solo se usa el domingo.", DayWarning( 0, ICalDomingoTodosLosDias ) );
            Assert.AreEqual( "Este horario no tiene día en Rock: quítalo de la plantilla.", DayWarning( -1, ICalDiario ) );
            Assert.AreEqual( "En Rock este horario ya no es de domingo; aquí se sigue usando el domingo.", DayWarning( 0, ICalSabado ) );
            StringAssert.Contains( DayWarning( 0, ICalDiario ), "ya no es de domingo" );
        }

        [TestMethod]
        public void BuildDayWarning_VariosDiasSinElDeLaPlantilla_DiceQueYaNoEsDeEseDia()
        {
            // «También tiene otros días» sería falso: el martes no está entre los días del horario (lunes y domingo).
            StringAssert.Contains( DayWarning( 2, ICalLunesYDomingo ), "ya no es de martes" );
            StringAssert.Contains( DayWarning( 0, ICalLunesYDomingo ), "también tiene otros días" );
        }

        [TestMethod]
        public void IsWeeklySchedule_SoloSemanalesConDiaYHora()
        {
            // Los horarios que «Agregar horario» puede usar o reutilizar por día y hora.
            Assert.IsTrue( ( bool ) Admin( "IsWeeklySchedule", ICalDomingoTodosLosDias ) );
            Assert.IsTrue( ( bool ) Admin( "IsWeeklySchedule", ICalSabado ) );
            Assert.IsFalse( ( bool ) Admin( "IsWeeklySchedule", ICalDiario ) );
            Assert.IsFalse( ( bool ) Admin( "IsWeeklySchedule", "BEGIN:VEVENT\r\nDTSTART:20261116T060000\r\nRRULE:FREQ=MONTHLY;BYDAY=1SU\r\nEND:VEVENT" ), "Mensual: no." );
            Assert.IsFalse( ( bool ) Admin( "IsWeeklySchedule", "BEGIN:VEVENT\r\nRRULE:FREQ=WEEKLY;BYDAY=SU\r\nEND:VEVENT" ), "Sin hora de inicio: no." );
            Assert.IsFalse( ( bool ) Admin( "IsWeeklySchedule", ( string ) null ) );
        }

        [TestMethod]
        public void WeekOrder_ElSabadoVaAntesQueElDomingo()
        {
            // Semana de lunes a domingo, como Métricas; los horarios sin día, al final.
            var order = new[] { 0, 6, -1, 1, 3 }.OrderBy( d => ( int ) Admin( "WeekOrder", d ) ).ToArray();

            CollectionAssert.AreEqual( new[] { 1, 3, 6, 0, -1 }, order );
        }

        #endregion

        #region Horario nuevo: nombre e iCal

        [TestMethod]
        [DataRow( 0, "09:30", "Domingo 9:30 h" )]
        [DataRow( 6, "19:00", "Sábado 19:00 h" )]
        [DataRow( 3, "07:05", "Miércoles 7:05 h" )]
        [DataRow( 1, "00:00", "Lunes 0:00 h" )]
        public void BuildTemplateScheduleName_ComoLosHorariosQueYaExisten( int dayOfWeek, string time, string expected )
        {
            Assert.AreEqual( expected, ( string ) Admin( "BuildTemplateScheduleName", dayOfWeek, TimeSpan.Parse( time ) ) );
        }

        [TestMethod]
        public void BuildTemplateScheduleName_CabeEnElNombreDeUnSchedule()
        {
            // Schedule.Name admite 50 caracteres.
            for ( var day = 0; day <= 6; day++ )
            {
                var name = ( string ) Admin( "BuildTemplateScheduleName", day, new TimeSpan( 23, 59, 0 ) );
                Assert.IsLessThanOrEqualTo( 50, name.Length, name );
            }
        }

        [TestMethod]
        public void BuildWeeklyICal_SemanalDeUnSoloDiaDesdeLaProximaFecha()
        {
            var iCal = ( string ) Admin( "BuildWeeklyICal", 0, new TimeSpan( 9, 30, 0 ), Jueves );
            var lines = iCal.Split( new[] { "\r\n" }, StringSplitOptions.RemoveEmptyEntries );

            // Primer domingo desde el jueves 3-dic-2026: el 6. Dura 90 minutos, sin zona horaria (la leen los parsers del módulo).
            CollectionAssert.Contains( lines, "DTSTART:20261206T093000" );
            CollectionAssert.Contains( lines, "DTEND:20261206T110000" );
            CollectionAssert.Contains( lines, "DTSTAMP:20261203T100000" );
            CollectionAssert.Contains( lines, "RRULE:FREQ=WEEKLY;BYDAY=SU" );

            // Mismas líneas y orden que los horarios que guarda Rock.
            Assert.AreEqual( "BEGIN:VCALENDAR", lines.First() );
            Assert.AreEqual( "END:VCALENDAR", lines.Last() );
            Assert.AreEqual( Array.IndexOf( lines, "DTSTART:20261206T093000" ) + 1, Array.IndexOf( lines, "RRULE:FREQ=WEEKLY;BYDAY=SU" ) );
            Assert.AreEqual( Array.IndexOf( lines, "RRULE:FREQ=WEEKLY;BYDAY=SU" ) + 1, Array.IndexOf( lines, "SEQUENCE:0" ) );
            Assert.IsTrue( lines.Any( l => Regex.IsMatch( l, "^UID:[0-9a-f-]{36}$" ) ) );
        }

        [TestMethod]
        public void BuildWeeklyICal_ElMismoDiaDeHoy_EmpiezaHoy()
        {
            var iCal = ( string ) Admin( "BuildWeeklyICal", ( int ) Jueves.DayOfWeek, new TimeSpan( 19, 0, 0 ), Jueves );

            StringAssert.Contains( iCal, "DTSTART:20261203T190000\r\n" );
            StringAssert.Contains( iCal, "RRULE:FREQ=WEEKLY;BYDAY=TH\r\n" );
        }

        [TestMethod]
        public void BuildWeeklyICal_ElBloqueLoVuelveALeerIgual()
        {
            // Lo que se crea tiene que salir después con el mismo día y hora (y poder reutilizarse).
            for ( var day = 0; day <= 6; day++ )
            {
                var iCal = ( string ) Admin( "BuildWeeklyICal", day, new TimeSpan( 7, 5, 0 ), Jueves );

                CollectionAssert.AreEqual( new[] { day }, ICalDays( iCal ) );
                Assert.AreEqual( day, ResolveDay( -1, iCal ) );
                Assert.IsNull( DayWarning( day, iCal ) );
                Assert.IsTrue( ( bool ) Admin( "IsWeeklySchedule", iCal ) );
                Assert.AreEqual( new TimeSpan( 7, 5, 0 ), ( TimeSpan? ) Admin( "ExtractICalTime", iCal, "DTSTART:" ) );
            }
        }

        [TestMethod]
        public void BuildICal_SinRegla_SigueSiendoDeUnaSolaFecha()
        {
            // Los servicios especiales usan el mismo armado, sin RRULE.
            var iCal = ( string ) Admin( "BuildICal", new DateTime( 2026, 12, 24, 17, 0, 0 ), 90, Jueves, null );

            StringAssert.Contains( iCal, "DTSTART:20261224T170000\r\n" );
            StringAssert.Contains( iCal, "DTEND:20261224T183000\r\n" );
            Assert.DoesNotContain( "RRULE", iCal );
            Assert.IsEmpty( ICalDays( iCal ) );
        }

        #endregion

        #region Validación de lo que manda la pantalla

        [TestMethod]
        public void ValidateTemplateItems_PlantillaNormal_EsValida()
        {
            // Dos horarios de Rock y uno nuevo; capacidad en los dos extremos permitidos.
            Assert.IsNull( Validate( (3, 0, null, 900), (1, 6, null, 1), (0, 0, "09:30", 100000) ) );
        }

        [TestMethod]
        public void SaveTemplateItemBag_NoLlevaVisibilidad()
        {
            // La visibilidad se maneja con la casilla del modo normal y la plantilla se guarda siempre visible.
            // Si el bag volviera a tener showInApp, una pantalla que no lo mande lo guardaría en false.
            Assert.IsNull( typeof( SundayServiceCapacityAdmin ).GetNestedType( "SaveTemplateItemBag" )?.GetProperty( "showInApp" ) );
        }

        [TestMethod]
        public void ValidateTemplateItems_Vacia_NoSeGuarda()
        {
            StringAssert.Contains( Validate(), "al menos un horario" );
            StringAssert.Contains( ( string ) Admin( "ValidateTemplateItems", new object[] { null } ), "al menos un horario" );
        }

        [TestMethod]
        [DataRow( -1, DisplayName = "sin día (horario diario de Rock)" )]
        [DataRow( 7 )]
        public void ValidateTemplateItems_DiaFueraDeLaSemana_NoSeGuarda( int day )
        {
            StringAssert.Contains( Validate( (3, 0, null, 900), (60, day, null, 100) ), "sin día" );
        }

        [TestMethod]
        [DataRow( 0, DisplayName = "0: un horario que no se ofrece se quita" )]
        [DataRow( -1 )]
        public void ValidateTemplateItems_CapacidadMenorQueUno_NoSeGuarda( int capacity )
        {
            Assert.AreEqual(
                "Pon cuántos lugares tiene cada horario (mínimo 1). Para no ofrecer un horario, quítalo.",
                Validate( (3, 0, null, 900), (4, 0, null, capacity) ) );
        }

        [TestMethod]
        public void ValidateTemplateItems_CapacidadSobreElTope_NoSeGuarda()
        {
            StringAssert.Contains( Validate( (3, 0, null, 100001) ), "no puede pasar de 100000" );
        }

        [TestMethod]
        [DataRow( ( string ) null )]
        [DataRow( "" )]
        [DataRow( "9:30", DisplayName = "sin cero a la izquierda (la pantalla manda HH:mm)" )]
        [DataRow( "25:00" )]
        [DataRow( "09:60" )]
        [DataRow( "a las nueve" )]
        public void ValidateTemplateItems_HorarioNuevoSinHoraValida_NoSeGuarda( string time )
        {
            StringAssert.Contains( Validate( (0, 0, time, 900) ), "hora" );
        }

        [TestMethod]
        public void ValidateTemplateItems_HorarioDeRock_NoNecesitaHora()
        {
            Assert.IsNull( Validate( (3, 0, null, 900), (4, 0, "", 900) ) );
        }

        [TestMethod]
        public void ValidateTemplateItems_Repetidos_NoSeGuarda()
        {
            StringAssert.Contains( Validate( (3, 0, null, 900), (3, 0, null, 500) ), "repetido", "El mismo horario de Rock dos veces." );
            StringAssert.Contains( Validate( (0, 0, "09:30", 900), (0, 0, "09:30", 500) ), "repetido", "Dos horarios nuevos del mismo día y hora." );
        }

        [TestMethod]
        public void ValidateTemplateItems_NuevosDeDistintoDiaUHora_NoSonRepetidos()
        {
            Assert.IsNull( Validate( (0, 0, "09:30", 900), (0, 6, "09:30", 900), (0, 0, "11:30", 900) ) );
        }

        [TestMethod]
        public void ValidateTemplateItems_DemasiadosHorarios_NoSeGuarda()
        {
            var max = ( int ) typeof( SundayServiceCapacityAdmin ).GetField( "MaxTemplateItems", AnyStatic ).GetRawConstantValue();
            var items = Enumerable.Range( 1, max + 1 ).Select( id => (id, 0, ( string ) null, 100) ).ToArray();

            Assert.IsNull( Validate( items.Take( max ).ToArray() ) );
            StringAssert.Contains( Validate( items ), "hasta " + max );
        }

        #endregion
    }
}
