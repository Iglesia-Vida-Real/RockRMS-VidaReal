using System;
using System.IO;
using System.Reflection;
using System.Text.RegularExpressions;

using Microsoft.VisualStudio.TestTools.UnitTesting;

using Rock.Blocks.QREVENT;
using Rock.Data;

namespace Rock.Tests.VidaReal.Blocks.QREVENT
{
    /// <summary>
    /// Lógica pura de <see cref="SundayServiceCapacityAdmin"/> que comparten la pantalla «Configuración
    /// Domingos» y la app de reservas: la ventana en que un cupo aparece en la app y la fecha propia
    /// («Aparece en la app desde») de los servicios especiales (2026-12-02).
    /// </summary>
    /// <remarks>
    /// No toca base de datos. <c>TryParseVisibleFrom</c> es <c>private static</c>: se llama por reflexión
    /// para no cambiar la visibilidad del código de producción ni el AssemblyInfo de Rock.Blocks. Las
    /// expresiones SQL dependen de si ya se corrieron los scripts de <c>Dev Tools/Sql</c>; esa respuesta
    /// vive en dos <c>SchemaCheck</c> estáticos que aquí se fijan por reflexión (por eso no hace falta
    /// un <see cref="RockContext"/>) y se restauran al terminar cada prueba.
    /// </remarks>
    [TestClass]
    public class SundayServiceCapacityAdminTests
    {
        private const BindingFlags PrivateStatic = BindingFlags.NonPublic | BindingFlags.Static;
        private const BindingFlags PrivateInstance = BindingFlags.NonPublic | BindingFlags.Instance;

        /// <summary>Nochebuena de 2026, jueves: el servicio especial que motivó el cambio.</summary>
        private static readonly DateTime Navidad = new DateTime( 2026, 12, 24 );

        #region Reflexión

        private static bool TryParseVisibleFrom( string value, DateTime occurrenceDate, out DateTime? visibleFrom, out string error )
        {
            var method = typeof( SundayServiceCapacityAdmin ).GetMethod(
                "TryParseVisibleFrom",
                PrivateStatic,
                null,
                new[] { typeof( string ), typeof( DateTime ), typeof( DateTime? ).MakeByRefType(), typeof( string ).MakeByRefType() },
                null );

            Assert.IsNotNull( method, "No existe SundayServiceCapacityAdmin.TryParseVisibleFrom( string, DateTime, out DateTime?, out string ): ¿cambió la firma o RockWeb\\Bin\\Rock.Blocks.dll es de antes del 2026-12-02?" );

            var args = new object[] { value, occurrenceDate, null, null };
            var ok = ( bool ) method.Invoke( null, args );

            visibleFrom = ( DateTime? ) args[2];
            error = ( string ) args[3];
            return ok;
        }

        private static int MaxSpecialServiceDaysAhead
        {
            get
            {
                var field = typeof( SundayServiceCapacityAdmin ).GetField( "MaxSpecialServiceDaysAhead", PrivateStatic );
                Assert.IsNotNull( field, "No existe la constante SundayServiceCapacityAdmin.MaxSpecialServiceDaysAhead." );
                return ( int ) field.GetRawConstantValue();
            }
        }

        /// <summary>Estado guardado de un <c>SchemaCheck</c> (respuesta y hora de la última consulta).</summary>
        private sealed class SchemaState
        {
            public object Check;
            public FieldInfo Exists;
            public FieldInfo CheckedUtc;
            public object OriginalExists;
            public object OriginalCheckedUtc;
        }

        private SchemaState _slotSettings;
        private SchemaState _specialReservations;

        private static SchemaState Capture( string fieldName )
        {
            var field = typeof( SundayServiceCapacityAdmin ).GetField( fieldName, PrivateStatic );
            Assert.IsNotNull( field, $"No existe el campo estático SundayServiceCapacityAdmin.{fieldName}." );

            var check = field.GetValue( null );
            var exists = check.GetType().GetField( "_exists", PrivateInstance );
            var checkedUtc = check.GetType().GetField( "_checkedUtc", PrivateInstance );
            Assert.IsNotNull( exists, "SchemaCheck ya no tiene el campo _exists." );
            Assert.IsNotNull( checkedUtc, "SchemaCheck ya no tiene el campo _checkedUtc." );

            return new SchemaState
            {
                Check = check,
                Exists = exists,
                CheckedUtc = checkedUtc,
                OriginalExists = exists.GetValue( check ),
                OriginalCheckedUtc = checkedUtc.GetValue( check )
            };
        }

        /// <summary>
        /// Deja el <c>SchemaCheck</c> respondiendo <paramref name="exists"/> sin consultar la BD: un «sí»
        /// se recuerda para siempre y un «no» durante un minuto desde <c>_checkedUtc</c>.
        /// </summary>
        private static void Set( SchemaState state, bool exists )
        {
            state.Exists.SetValue( state.Check, exists );
            state.CheckedUtc.SetValue( state.Check, DateTime.UtcNow );
        }

        private void SetSchema( bool slotSettingsScript, bool specialReservationsScript )
        {
            Set( _slotSettings, slotSettingsScript );
            Set( _specialReservations, specialReservationsScript );
        }

        [TestInitialize]
        public void GuardarEstadoDeEsquema()
        {
            _slotSettings = Capture( "SlotSettingsSchema" );
            _specialReservations = Capture( "SpecialReservationsSchema" );
        }

        [TestCleanup]
        public void RestaurarEstadoDeEsquema()
        {
            foreach ( var state in new[] { _slotSettings, _specialReservations } )
            {
                if ( state != null )
                {
                    state.Exists.SetValue( state.Check, state.OriginalExists );
                    state.CheckedUtc.SetValue( state.Check, state.OriginalCheckedUtc );
                }
            }
        }

        /// <summary>Quita las diferencias de espacios y saltos de línea, que no cambian el SQL.</summary>
        private static string Normalize( string sql )
        {
            return Regex.Replace( sql ?? string.Empty, @"\s+", " " ).Trim();
        }

        #endregion

        #region DefaultVisibleFrom / DefaultAppWindowDays

        [TestMethod]
        public void DefaultAppWindowDays_EsUnaSemana()
        {
            // Decisión del ministerio: la app muestra hoy y los 6 días siguientes. Si cambia, cambian
            // los textos «6 días antes» de la pantalla y de la documentación.
            var days = SundayServiceCapacityAdmin.DefaultAppWindowDays;

            Assert.AreEqual( 7, days );
        }

        [TestMethod]
        [DataRow( "2026-12-20", "2026-12-14", DisplayName = "Domingo: aparece desde el lunes anterior" )]
        [DataRow( "2026-12-24", "2026-12-18", DisplayName = "Jueves 24-dic: desde el viernes 18" )]
        [DataRow( "2027-01-03", "2026-12-28", DisplayName = "Cruza el cambio de año" )]
        [DataRow( "2028-03-05", "2028-02-28", DisplayName = "Cruza febrero de un año bisiesto" )]
        public void DefaultVisibleFrom_SeisDiasAntes( string occurrence, string expected )
        {
            var result = SundayServiceCapacityAdmin.DefaultVisibleFrom( DateTime.Parse( occurrence ) );

            Assert.AreEqual( DateTime.Parse( expected ), result );
        }

        [TestMethod]
        public void DefaultVisibleFrom_IgnoraLaHora()
        {
            var result = SundayServiceCapacityAdmin.DefaultVisibleFrom( new DateTime( 2026, 12, 24, 19, 30, 0 ) );

            Assert.AreEqual( new DateTime( 2026, 12, 18 ), result );
            Assert.AreEqual( TimeSpan.Zero, result.TimeOfDay );
        }

        [TestMethod]
        public void DefaultVisibleFrom_SigueADefaultAppWindowDays()
        {
            var result = SundayServiceCapacityAdmin.DefaultVisibleFrom( Navidad );

            // El día del servicio cuenta como uno de los días de la ventana.
            Assert.AreEqual( SundayServiceCapacityAdmin.DefaultAppWindowDays - 1, ( Navidad - result ).Days );
        }

        #endregion

        #region TryParseVisibleFrom

        [TestMethod]
        [DataRow( ( string ) null, DisplayName = "null = no se mandó" )]
        [DataRow( "", DisplayName = "vacío = «como siempre»" )]
        [DataRow( "   ", DisplayName = "solo espacios = «como siempre»" )]
        public void TryParseVisibleFrom_SinValor_EsValidoYSinFechaPropia( string value )
        {
            var ok = TryParseVisibleFrom( value, Navidad, out var visibleFrom, out var error );

            Assert.IsTrue( ok );
            Assert.IsNull( visibleFrom );
            Assert.IsNull( error );
        }

        [TestMethod]
        [DataRow( "2026-12-01", DisplayName = "Tres semanas antes" )]
        [DataRow( "2026-12-17", DisplayName = "Un día antes de la ventana de omisión" )]
        [DataRow( "2026-12-19", DisplayName = "Un día después de la ventana de omisión (aparece más tarde)" )]
        [DataRow( "2026-12-24", DisplayName = "El mismo día del servicio" )]
        public void TryParseVisibleFrom_FechaValida_LaDevuelve( string value )
        {
            var ok = TryParseVisibleFrom( value, Navidad, out var visibleFrom, out var error );

            Assert.IsTrue( ok, error );
            Assert.AreEqual( DateTime.Parse( value ), visibleFrom );
            Assert.IsNull( error );
        }

        [TestMethod]
        public void TryParseVisibleFrom_IgualALaDeOmision_SeGuardaComoNull()
        {
            // 18-dic es justo «6 días antes»: se guarda NULL para que siga a la regla si algún día cambia.
            var ok = TryParseVisibleFrom( "2026-12-18", Navidad, out var visibleFrom, out var error );

            Assert.IsTrue( ok, error );
            Assert.IsNull( visibleFrom );
        }

        [TestMethod]
        public void TryParseVisibleFrom_ServicioConHora_ComparaSoloLaFecha()
        {
            // El día del servicio sigue siendo válido aunque OccurrenceDate traiga hora.
            var ok = TryParseVisibleFrom( "2026-12-24", new DateTime( 2026, 12, 24, 19, 0, 0 ), out var visibleFrom, out var error );

            Assert.IsTrue( ok, error );
            Assert.AreEqual( Navidad, visibleFrom );
        }

        [TestMethod]
        [DataRow( "2026-12-25", DisplayName = "El día siguiente" )]
        [DataRow( "2027-12-24", DisplayName = "Un año después" )]
        public void TryParseVisibleFrom_DespuesDelServicio_SeRechaza( string value )
        {
            var ok = TryParseVisibleFrom( value, Navidad, out var visibleFrom, out var error );

            Assert.IsFalse( ok );
            Assert.IsNull( visibleFrom );
            StringAssert.Contains( error, "a más tardar el mismo día" );
        }

        [TestMethod]
        public void TryParseVisibleFrom_LimiteDeDiasAntes()
        {
            var max = MaxSpecialServiceDaysAhead;
            var enElLimite = Navidad.AddDays( -max ).ToString( "yyyy-MM-dd" );
            var pasado = Navidad.AddDays( -max - 1 ).ToString( "yyyy-MM-dd" );

            Assert.IsTrue( TryParseVisibleFrom( enElLimite, Navidad, out var visibleFrom, out var error ), error );
            Assert.AreEqual( Navidad.AddDays( -max ), visibleFrom );

            Assert.IsFalse( TryParseVisibleFrom( pasado, Navidad, out visibleFrom, out error ) );
            Assert.IsNull( visibleFrom );
            StringAssert.Contains( error, max.ToString() );
        }

        [TestMethod]
        public void TryParseVisibleFrom_AnioMalTecleado_SeRechaza()
        {
            // «0202» es una fecha válida para .NET; sin el límite dejaría el servicio visible desde siempre.
            var ok = TryParseVisibleFrom( "0202-12-01", Navidad, out var visibleFrom, out var error );

            Assert.IsFalse( ok );
            Assert.IsNull( visibleFrom );
            StringAssert.Contains( error, "días antes del servicio" );
        }

        [TestMethod]
        [DataRow( "24/12/2026", DisplayName = "Formato día/mes/año" )]
        [DataRow( "2026-12-1", DisplayName = "Día de un dígito" )]
        [DataRow( "2026-13-01", DisplayName = "Mes 13" )]
        [DataRow( "2026-02-30", DisplayName = "30 de febrero" )]
        [DataRow( "2026-12-01T00:00:00", DisplayName = "Con hora" )]
        [DataRow( " 2026-12-01", DisplayName = "Con espacio adelante" )]
        [DataRow( "mañana", DisplayName = "Texto" )]
        public void TryParseVisibleFrom_MalFormada_SeRechaza( string value )
        {
            var ok = TryParseVisibleFrom( value, Navidad, out var visibleFrom, out var error );

            Assert.IsFalse( ok );
            Assert.IsNull( visibleFrom );
            StringAssert.Contains( error, "no es válida" );
        }

        #endregion

        #region IsSpecialSqlExpression

        [TestMethod]
        public void IsSpecialSqlExpression_UsaElAliasYElParametroDeLaCategoria()
        {
            var sql = Normalize( SundayServiceCapacityAdmin.IsSpecialSqlExpression( "sl" ) );

            // Si este texto cambia, actualizar también el caso 16 de
            // Dev Tools/Sql/Tests/QREVENT_ReservasEspeciales_Pruebas.sql, que lo evalúa contra la BD.
            Assert.AreEqual(
                "CAST( CASE WHEN EXISTS ( SELECT 1 FROM dbo.[Schedule] xsch INNER JOIN dbo.[Category] xcat ON xcat.Id = xsch.CategoryId "
                + "WHERE xsch.Id = sl.ScheduleId AND xcat.[Guid] = @SpecialGuid ) THEN 1 ELSE 0 END AS bit )",
                sql );
        }

        [TestMethod]
        public void IsSpecialSqlExpression_NoMezclaAlias()
        {
            var sql = SundayServiceCapacityAdmin.IsSpecialSqlExpression( "s" );

            // La subconsulta usa alias propios (xsch, xcat) para no chocar con los JOIN de quien la usa.
            StringAssert.Contains( sql, "xsch.Id = s.ScheduleId" );
            Assert.IsFalse( Regex.IsMatch( sql, @"\bsch\." ), "No debe depender de un alias «sch» de la consulta de afuera." );
        }

        [TestMethod]
        public void SpecialServiceCategoryGuid_EsElDelScriptDeReservas()
        {
            var guid = SundayServiceCapacityAdmin.SpecialServiceCategoryGuid;

            Assert.IsTrue( Guid.TryParse( guid, out _ ), "SpecialServiceCategoryGuid no es un Guid." );

            // El SP de confirmar lleva el mismo Guid escrito a mano: si alguno de los dos cambia, el código
            // y la base de datos dejarían de estar de acuerdo en qué servicio es «especial».
            var script = FindInRepo( Path.Combine( "Dev Tools", "Sql", "QREVENT_SundayService_ReservasEspeciales.sql" ) );
            if ( script == null )
            {
                Assert.Inconclusive( "No se encontró Dev Tools/Sql/QREVENT_SundayService_ReservasEspeciales.sql subiendo desde " + typeof( SundayServiceCapacityAdminTests ).Assembly.Location );
            }

            var matches = Regex.Matches( File.ReadAllText( script ), @"cat\.\[Guid\]\s*=\s*'([0-9A-Fa-f-]{36})'" );

            Assert.IsGreaterThanOrEqualTo( 2, matches.Count, "El script debería comparar la categoría al menos en el llenado y en el SP." );
            foreach ( Match match in matches )
            {
                Assert.AreEqual( guid.ToLowerInvariant(), match.Groups[1].Value.ToLowerInvariant() );
            }
        }

        private static string FindInRepo( string relativePath )
        {
            var dir = new DirectoryInfo( Path.GetDirectoryName( typeof( SundayServiceCapacityAdminTests ).Assembly.Location ) );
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

        #region OfferedInAppSqlCondition

        [TestMethod]
        public void OfferedInAppSqlCondition_ConLosDosScripts()
        {
            SetSchema( slotSettingsScript: true, specialReservationsScript: true );

            var sql = SundayServiceCapacityAdmin.OfferedInAppSqlCondition( null, "s", "@Today" );

            // Si este texto cambia, actualizar también el caso 16 de
            // Dev Tools/Sql/Tests/QREVENT_ReservasEspeciales_Pruebas.sql, que lo evalúa contra la BD.
            Assert.AreEqual(
                "( CAST( ISNULL( s.ShowInApp, 1 ) AS bit ) = 1 AND COALESCE( s.AppVisibleFromDate, DATEADD( DAY, -6, s.OccurrenceDate ) ) <= @Today )",
                Normalize( sql ) );
        }

        [TestMethod]
        public void OfferedInAppSqlCondition_SinScriptDeReservasEspeciales_NoNombraLaColumnaNueva()
        {
            SetSchema( slotSettingsScript: true, specialReservationsScript: false );

            var sql = SundayServiceCapacityAdmin.OfferedInAppSqlCondition( null, "s", "@Today" );

            // Sin el script la columna no existe: nombrarla rompería todas las consultas de la app.
            Assert.DoesNotContain( "AppVisibleFromDate", sql );
            Assert.AreEqual(
                "( CAST( ISNULL( s.ShowInApp, 1 ) AS bit ) = 1 AND COALESCE( CAST( NULL AS date ), DATEADD( DAY, -6, s.OccurrenceDate ) ) <= @Today )",
                Normalize( sql ) );
        }

        [TestMethod]
        public void OfferedInAppSqlCondition_SinScriptDeAjustesDeCupo_NoNombraShowInApp()
        {
            SetSchema( slotSettingsScript: false, specialReservationsScript: true );

            var sql = SundayServiceCapacityAdmin.OfferedInAppSqlCondition( null, "s", "@Today" );

            Assert.DoesNotContain( "ShowInApp", sql );
            Assert.AreEqual(
                "( CAST( 1 AS bit ) = 1 AND COALESCE( s.AppVisibleFromDate, DATEADD( DAY, -6, s.OccurrenceDate ) ) <= @Today )",
                Normalize( sql ) );
        }

        [TestMethod]
        public void OfferedInAppSqlCondition_SinNingunScript_SoloLaVentanaDeOmision()
        {
            SetSchema( slotSettingsScript: false, specialReservationsScript: false );

            var sql = SundayServiceCapacityAdmin.OfferedInAppSqlCondition( null, "s", "@Today" );

            Assert.AreEqual(
                "( CAST( 1 AS bit ) = 1 AND COALESCE( CAST( NULL AS date ), DATEADD( DAY, -6, s.OccurrenceDate ) ) <= @Today )",
                Normalize( sql ) );
        }

        [TestMethod]
        public void OfferedInAppSqlCondition_UsaElAliasYElParametroRecibidos()
        {
            SetSchema( slotSettingsScript: true, specialReservationsScript: true );

            var sql = SundayServiceCapacityAdmin.OfferedInAppSqlCondition( null, "sl", "@Hoy" );

            StringAssert.Contains( sql, "sl.ShowInApp" );
            StringAssert.Contains( sql, "sl.AppVisibleFromDate" );
            StringAssert.Contains( sql, "sl.OccurrenceDate" );
            StringAssert.EndsWith( Normalize( sql ), "<= @Hoy )" );
            Assert.IsFalse( Regex.IsMatch( sql, @"\bs\." ), "No debe quedar ninguna referencia al alias «s»." );
        }

        [TestMethod]
        public void OfferedInAppSqlCondition_LosDiasSalenDeDefaultAppWindowDays()
        {
            SetSchema( slotSettingsScript: true, specialReservationsScript: true );

            var sql = SundayServiceCapacityAdmin.OfferedInAppSqlCondition( null, "s", "@Today" );
            var match = Regex.Match( sql, @"DATEADD\(\s*DAY,\s*(-?\d+),\s*s\.OccurrenceDate\s*\)" );

            Assert.IsTrue( match.Success, sql );

            // La regla en SQL y DefaultVisibleFrom (la que muestra la pantalla) son la misma cuenta.
            var days = int.Parse( match.Groups[1].Value );
            Assert.AreEqual( SundayServiceCapacityAdmin.DefaultVisibleFrom( Navidad ), Navidad.AddDays( days ) );
        }

        [TestMethod]
        public void ColumnsExist_DevuelvenLoQueDiceElSchemaCheck()
        {
            SetSchema( slotSettingsScript: true, specialReservationsScript: false );
            Assert.IsTrue( SundayServiceCapacityAdmin.SlotSettingsColumnsExist( null ) );
            Assert.IsFalse( SundayServiceCapacityAdmin.SpecialReservationsColumnsExist( null ) );

            SetSchema( slotSettingsScript: false, specialReservationsScript: true );
            Assert.IsFalse( SundayServiceCapacityAdmin.SlotSettingsColumnsExist( null ) );
            Assert.IsTrue( SundayServiceCapacityAdmin.SpecialReservationsColumnsExist( null ) );
        }

        [TestMethod]
        public void SchemaCheck_PreguntaPorLasColumnasDeCadaScript()
        {
            // El texto de la consulta se arma una vez, en el constructor: se revisa que nombre las columnas
            // que agrega cada script (un nombre mal escrito dejaría la función apagada para siempre).
            var sqlField = _specialReservations.Check.GetType().GetField( "_sql", PrivateInstance );
            Assert.IsNotNull( sqlField, "SchemaCheck ya no tiene el campo _sql." );

            Assert.AreEqual(
                "SELECT CASE WHEN COL_LENGTH( 'dbo.SundayServiceSlot', 'AppVisibleFromDate' ) IS NOT NULL"
                + " AND COL_LENGTH( 'dbo.SundayServiceReservation', 'SpecialDate' ) IS NOT NULL"
                + " AND OBJECT_DEFINITION( OBJECT_ID( 'dbo.sp_SundayServiceReservationConfirm' ) ) LIKE '%@SpecialDate%'"
                + " THEN 1 ELSE 0 END",
                ( string ) sqlField.GetValue( _specialReservations.Check ) );

            Assert.AreEqual(
                "SELECT CASE WHEN COL_LENGTH( 'dbo.SundayServiceSlot', 'CheckInOpensMinutesBefore' ) IS NOT NULL"
                + " AND COL_LENGTH( 'dbo.SundayServiceSlot', 'CheckInClosesMinutesAfter' ) IS NOT NULL"
                + " AND COL_LENGTH( 'dbo.SundayServiceSlot', 'ShowInApp' ) IS NOT NULL THEN 1 ELSE 0 END",
                ( string ) sqlField.GetValue( _slotSettings.Check ) );
        }

        #endregion
    }
}
