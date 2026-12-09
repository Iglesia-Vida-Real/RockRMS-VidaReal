using System;

using Microsoft.VisualStudio.TestTools.UnitTesting;

using Modes = Rock.Blocks.QREVENT.SundayServiceRegistration.ReservationModes;

namespace Rock.Tests.VidaReal.Blocks.QREVENT
{
    /// <summary>
    /// <c>SundayServiceRegistration.ReservationModes</c> (2026-12-09): qué servicios reserva cada página. La 860
    /// queda en «Solo domingos» y la página nueva «Registro Servicios Especiales App» en «Solo servicios
    /// especiales». Decisión de Fredy Ramirez: un especial en sábado o domingo es un «domingo distinto» y se
    /// reserva en la 860; los de lunes a viernes, en la página de especiales. Sin configurar = Todos (lo de antes).
    /// </summary>
    /// <remarks>Lógica pura: no toca base de datos.</remarks>
    [TestClass]
    public class SundayServiceRegistrationModeTests
    {
        private static DateTime D( string yyyyMMdd ) => DateTime.ParseExact( yyyyMMdd, "yyyy-MM-dd", null );

        [TestMethod]
        [DataRow( null )]
        [DataRow( "" )]
        [DataRow( "   " )]
        [DataRow( "Otro" )]
        [DataRow( "All" )]
        public void Normalize_VacioODesconocido_EsTodos( string value )
        {
            // Mientras nadie configure el atributo, el bloque se comporta igual que antes del cambio.
            Assert.AreEqual( Modes.All, Modes.Normalize( value ) );
        }

        [TestMethod]
        [DataRow( "Sunday", "Sunday" )]
        [DataRow( "sunday", "Sunday" )]
        [DataRow( " Special ", "Special" )]
        [DataRow( "SPECIAL", "Special" )]
        public void Normalize_ValoresValidos( string value, string expected )
        {
            Assert.AreEqual( expected, Modes.Normalize( value ) );
        }

        [TestMethod]
        [DataRow( false, "2026-12-20", DisplayName = "Domingo normal" )]
        [DataRow( false, "2026-12-19", DisplayName = "Sábado normal (19:00)" )]
        [DataRow( true, "2026-12-24", DisplayName = "Navidad (jueves)" )]
        [DataRow( true, "2026-12-27", DisplayName = "Domingo especial" )]
        public void Todos_IncluyeCualquierServicio( bool isSpecial, string date )
        {
            Assert.IsTrue( Modes.Includes( Modes.All, isSpecial, D( date ) ) );
            Assert.IsTrue( Modes.Includes( null, isSpecial, D( date ) ), "Atributo sin valor = Todos" );
        }

        [TestMethod]
        [DataRow( "2026-12-24", DisplayName = "Nochebuena (jueves)" )]
        [DataRow( "2026-12-31", DisplayName = "Año Nuevo (jueves)" )]
        [DataRow( "2026-12-21", DisplayName = "Lunes" )]
        [DataRow( "2026-12-25", DisplayName = "Viernes" )]
        public void EspecialEntreSemana_VaALaPaginaDeEspeciales( string date )
        {
            Assert.IsTrue( Modes.IsForSpecialPage( true, D( date ) ) );
            Assert.IsTrue( Modes.Includes( Modes.Special, true, D( date ) ) );
            Assert.IsFalse( Modes.Includes( Modes.Sunday, true, D( date ) ) );
        }

        [TestMethod]
        [DataRow( "2026-12-27", DisplayName = "Domingo con un solo servicio" )]
        [DataRow( "2026-12-26", DisplayName = "Sábado con otro horario" )]
        public void EspecialEnFinDeSemana_SeQuedaEnDomingos( string date )
        {
            Assert.IsFalse( Modes.IsForSpecialPage( true, D( date ) ) );
            Assert.IsTrue( Modes.Includes( Modes.Sunday, true, D( date ) ) );
            Assert.IsFalse( Modes.Includes( Modes.Special, true, D( date ) ) );
        }

        [TestMethod]
        [DataRow( "2026-12-20", DisplayName = "Domingo" )]
        [DataRow( "2026-12-19", DisplayName = "Sábado" )]
        [DataRow( "2026-12-24", DisplayName = "Normal un jueves (por si existiera)" )]
        public void Normal_SiempreEnDomingos( string date )
        {
            Assert.IsFalse( Modes.IsForSpecialPage( false, D( date ) ) );
            Assert.IsTrue( Modes.Includes( Modes.Sunday, false, D( date ) ) );
            Assert.IsFalse( Modes.Includes( Modes.Special, false, D( date ) ) );
        }

        [TestMethod]
        [DataRow( false, "2026-12-20" )]
        [DataRow( true, "2026-12-24" )]
        [DataRow( true, "2026-12-27" )]
        [DataRow( false, "2026-12-26" )]
        public void CadaServicioEstaEnUnaSolaPagina( bool isSpecial, string date )
        {
            // Ningún servicio queda sin página ni en las dos.
            Assert.AreNotEqual(
                Modes.Includes( Modes.Sunday, isSpecial, D( date ) ),
                Modes.Includes( Modes.Special, isSpecial, D( date ) ) );
        }
    }
}
