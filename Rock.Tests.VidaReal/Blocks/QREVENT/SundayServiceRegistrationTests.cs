using System.Reflection;

using Microsoft.VisualStudio.TestTools.UnitTesting;

using Rock.Blocks.QREVENT;

// Las pruebas de SundayServiceCapacityAdmin fijan estado estático (SchemaCheck): nada en paralelo.
[assembly: DoNotParallelize]

namespace Rock.Tests.VidaReal.Blocks.QREVENT
{
    /// <summary>
    /// <c>SundayServiceRegistration.ReplaceGroupKey</c>: el «grupo de reemplazo» de una reserva. Es la
    /// regla con la que el bloque decide si puede ofrecer «Reservar otro servicio» y si confirmar un hold
    /// reemplazaría una reserva vigente; tiene que ser la misma que la de
    /// <c>sp_SundayServiceReservationConfirm</c> (probada en
    /// <c>Dev Tools/Sql/Tests/QREVENT_ReservasEspeciales_Pruebas.sql</c>).
    /// </summary>
    /// <remarks>
    /// El método es <c>private static</c>: se llama por reflexión para no cambiar la visibilidad del
    /// código de producción. No toca base de datos.
    /// </remarks>
    [TestClass]
    public class SundayServiceRegistrationTests
    {
        private static string ReplaceGroupKey( bool separate, bool isSpecial, string occurrenceDate )
        {
            var method = typeof( SundayServiceRegistration ).GetMethod(
                "ReplaceGroupKey",
                BindingFlags.NonPublic | BindingFlags.Static,
                null,
                new[] { typeof( bool ), typeof( bool ), typeof( string ) },
                null );

            Assert.IsNotNull( method, "No existe SundayServiceRegistration.ReplaceGroupKey( bool, bool, string ): ¿cambió la firma o RockWeb\\Bin\\Rock.Blocks.dll es de antes del 2026-12-02?" );

            return ( string ) method.Invoke( null, new object[] { separate, isSpecial, occurrenceDate } );
        }

        [TestMethod]
        public void ReplaceGroupKey_Especial_SuGrupoEsSuFecha()
        {
            // La clave es solo la fecha: 24-dic 13:00 y 24-dic 17:00 caen en el mismo grupo (se reemplazan).
            Assert.AreEqual( "2026-12-24", ReplaceGroupKey( true, true, "2026-12-24" ) );
        }

        [TestMethod]
        public void ReplaceGroupKey_DosFechasEspeciales_GruposDistintos()
        {
            Assert.AreNotEqual( ReplaceGroupKey( true, true, "2026-12-24" ), ReplaceGroupKey( true, true, "2026-12-31" ) );
        }

        [TestMethod]
        [DataRow( "2026-12-20" )]
        [DataRow( "2026-12-27" )]
        [DataRow( "2026-12-24", DisplayName = "Normal el mismo día que un especial" )]
        public void ReplaceGroupKey_Normal_SiempreElMismoGrupo( string occurrenceDate )
        {
            // Los normales comparten un solo grupo sin importar la fecha: una sola reserva normal activa.
            Assert.AreEqual( "", ReplaceGroupKey( true, false, occurrenceDate ) );
        }

        [TestMethod]
        public void ReplaceGroupKey_NormalYEspecialDelMismoDia_GruposDistintos()
        {
            Assert.AreNotEqual( ReplaceGroupKey( true, false, "2026-12-24" ), ReplaceGroupKey( true, true, "2026-12-24" ) );
        }

        [TestMethod]
        [DataRow( true, "2026-12-24" )]
        [DataRow( true, "2026-12-31" )]
        [DataRow( false, "2026-12-20" )]
        public void ReplaceGroupKey_SinElScript_TodoEsUnSoloGrupo( bool isSpecial, string occurrenceDate )
        {
            // Sin QREVENT_SundayService_ReservasEspeciales.sql el SP viejo reemplaza cualquier reserva:
            // el bloque no debe ofrecer «Reservar otro servicio».
            Assert.AreEqual( "", ReplaceGroupKey( false, isSpecial, occurrenceDate ) );
        }
    }
}
