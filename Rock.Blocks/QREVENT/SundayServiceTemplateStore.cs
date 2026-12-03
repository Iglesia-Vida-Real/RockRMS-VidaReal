using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

using Rock;
using Rock.Web;

namespace Rock.Blocks.QREVENT
{
    /// <summary>
    /// Plantilla de horarios de «Configuración de Domingos», guardada por sede en un System Setting de
    /// Rock (un JSON; sin tablas ni columnas propias). La edita <see cref="SundayServiceCapacityAdmin"/>
    /// y la leen ese bloque y el escáner de la puerta (<see cref="ReservationScanner"/>); está aparte
    /// para que también la pueda leer un job (generación automática de fechas).
    /// </summary>
    /// <remarks>
    /// Una sede sin plantilla guardada sigue con la lista del atributo «Allowed Schedule Ids» de cada
    /// bloque. La lectura sale de la caché de System Settings (normalmente sin consulta a la BD) y un
    /// JSON ilegible se trata como «sin plantillas».
    /// </remarks>
    public static class SundayServiceTemplateStore
    {
        public const string SystemSettingKey = "com.vidareal.QREVENT.SundayServiceTemplate";

        /// <summary>Guid del atributo (System Setting) que se crea la primera vez que se guarda.</summary>
        public const string SystemSettingGuid = "041f8116-8136-4178-8c88-95ab73abf38b";

        public const int MaxCapacity = 100000;

        /// <summary>
        /// Un guardado a la vez: el JSON lleva todas las sedes y se reescribe entero. Alcanza con un
        /// lock del proceso porque el sitio corre en un solo servidor.
        /// </summary>
        private static readonly object SaveLock = new object();

        #region Datos (nombres en camelCase: son los del JSON)

        public class TemplateData
        {
            public int version { get; set; } = 1;

            /// <summary>CampusId → plantilla de esa sede.</summary>
            public Dictionary<int, CampusTemplate> campuses { get; set; } = new Dictionary<int, CampusTemplate>();
        }

        public class CampusTemplate
        {
            public List<TemplateItem> items { get; set; } = new List<TemplateItem>();

            /// <summary>Cuándo se guardó. También es el sello de concurrencia de la sede.</summary>
            public string modifiedDateTime { get; set; }

            public int? modifiedByPersonAliasId { get; set; }
        }

        public class TemplateItem
        {
            public int scheduleId { get; set; }

            /// <summary>Día en que se crea el cupo: 0 = domingo … 6 = sábado.</summary>
            public int dayOfWeek { get; set; }

            public int capacity { get; set; }

            /// <summary>Sin uso: se guarda siempre true y nadie lo lee. Sigue aquí por compatibilidad del JSON ya guardado.</summary>
            public bool showInApp { get; set; } = true;
        }

        #endregion

        #region Lectura

        /// <summary>
        /// Lee el JSON de forma tolerante: si es ilegible devuelve «sin plantillas», y descarta lo que no
        /// se puede usar (sede o horario sin Id positivo, día fuera de 0–6, capacidad fuera de rango,
        /// horario repetido y sedes que se quedan sin horarios).
        /// </summary>
        public static TemplateData Parse( string json )
        {
            var data = json.FromJsonOrNull<TemplateData>() ?? new TemplateData();
            var campuses = new Dictionary<int, CampusTemplate>();

            foreach ( var kv in data.campuses ?? campuses )
            {
                var items = ( kv.Value?.items ?? new List<TemplateItem>() )
                    .Where( i => i != null && i.scheduleId > 0 && i.dayOfWeek >= 0 && i.dayOfWeek <= 6 && i.capacity >= 0 && i.capacity <= MaxCapacity )
                    .GroupBy( i => i.scheduleId )
                    .Select( g => g.First() )
                    .ToList();

                if ( kv.Key > 0 && items.Count > 0 )
                {
                    kv.Value.items = items;
                    campuses[kv.Key] = kv.Value;
                }
            }

            data.campuses = campuses;
            return data;
        }

        public static string Serialize( TemplateData data )
        {
            return data.ToJson();
        }

        /// <summary>Plantilla guardada de la sede; null si la sede nunca guardó.</summary>
        public static CampusTemplate GetCampus( int campusId )
        {
            return Parse( SystemSettings.GetValue( SystemSettingKey ) ).campuses.TryGetValue( campusId, out var campus ) ? campus : null;
        }

        /// <summary>ScheduleIds de la plantilla guardada de la sede (vacío si no hay).</summary>
        public static List<int> GetScheduleIds( int campusId )
        {
            return ( GetCampus( campusId )?.items ?? new List<TemplateItem>() ).Select( i => i.scheduleId ).ToList();
        }

        /// <summary>
        /// Une dos listas de ScheduleIds sin repetir y solo con enteros positivos (el escáner los
        /// concatena en su SQL). Conserva el orden: primero <paramref name="first"/>.
        /// </summary>
        public static List<int> UnionScheduleIds( IEnumerable<int> first, IEnumerable<int> second )
        {
            return ( first ?? Enumerable.Empty<int>() )
                .Concat( second ?? Enumerable.Empty<int>() )
                .Where( id => id > 0 )
                .Distinct()
                .ToList();
        }

        #endregion

        #region Escritura

        /// <summary>
        /// Guarda la plantilla de una sede si nadie la cambió desde que quien guarda la leyó.
        /// </summary>
        /// <param name="expectedStamp">Sello (<see cref="CampusTemplate.modifiedDateTime"/>) que se leyó; vacío si la sede no tenía plantilla.</param>
        /// <param name="buildItems">
        /// Arma los ítems finales. Se llama dentro del lock y solo si el sello coincide: ahí va lo que no
        /// debe hacerse si el guardado se rechaza (p. ej. crear horarios en Rock).
        /// </param>
        /// <returns>El sello nuevo; null si el sello no coincide (otra persona guardó antes) y no se guardó nada.</returns>
        public static string Save( int campusId, string expectedStamp, int? personAliasId, Func<List<TemplateItem>> buildItems )
        {
            lock ( SaveLock )
            {
                var data = Parse( SystemSettings.GetValue( SystemSettingKey ) );
                data.campuses.TryGetValue( campusId, out var current );

                if ( ( current?.modifiedDateTime ?? "" ) != ( expectedStamp ?? "" ) )
                {
                    return null;
                }

                var stamp = RockDateTime.Now.ToString( "yyyy-MM-dd'T'HH:mm:ss.fff", CultureInfo.InvariantCulture );

                data.campuses[campusId] = new CampusTemplate
                {
                    items = buildItems(),
                    modifiedDateTime = stamp,
                    modifiedByPersonAliasId = personAliasId
                };

                SystemSettings.SetValue( SystemSettingKey, Serialize( data ), new Guid( SystemSettingGuid ) );
                return stamp;
            }
        }

        #endregion
    }
}
