# Actualización 19.8.1 → 19.9.0 — pruebas locales (2026-12-02)

Rama `Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0` (prod `464d447ba4` + tag upstream `19.9.0`, merge `94dcbb4959`).
Pruebas hechas por Claude Code con Fredy Ramirez, en `http://localhost:6229` contra la BD local `Rock19Test` (copia de
prod del 2026-11-19 ya en 19.8.1, **aislada**: transportes apagados, correo a SMTP local, pasarelas en prueba, 0 jobs).

## Por qué esta actualización

El bloque «Security Version Notice» que trae la 19 (página de inicio interna, solo administradores) consulta a Spark y
marca la 19.8.1 como versión con vulnerabilidades conocidas. La 19.9.0 (2026-11-24) trae 115 arreglos de seguridad.
La 19.10 está en preparación (rama `hotfix-19.10` de upstream, sin tag) y la 20.0 en alfa. Revisado el 2026-12-03: la
19.10 no ha salido; se sigue con la 19.9.0 (detalle en `PLAN_ACTUALIZACION_19.9.0.md`, encabezado).

**No usar el botón «Update Rock» del aviso:** instala Rock oficial desde la tienda y pisaría los desarrollos propios.

## Tamaño

| | 18.1 → 19.8.1 | 19.8.1 → 19.9.0 |
|---|---|---|
| Migraciones del core | 774 | **0** |
| Hotfixes de seguridad (`PluginMigration` «Rock») | — | **11** (296 → 307, máx. 353), se aplican solos al arrancar |
| Archivos cambiados por upstream | miles | 404 |
| Archivos propios también tocados por upstream | cientos | 10, **0 conflictos** |
| Paquetes NuGet nuevos | sí | **ninguno** (solo cambia el número de versión) |

## Build

- Merge sin conflictos; `build-all.ps1` → core, 8 plugins y bundles Obsidian (24 propios) en **v19.9.0**.
- `npm run build-fast` (Obsidian) puede salir con código −1 **después** de imprimir «DONE» y generar todo: volver a
  correr `build-all.ps1`; la segunda pasada sale limpia.
- Arranque: primer request en 92 s; errores del log = solo el ruido conocido (bloques viejos sin `.ascx`,
  `AIAgentSessionAnchor`, OIDC pide https en local, correo que no sale porque la BD está aislada).

## Resultados

| Área | Prueba | Resultado |
|---|---|---|
| Boletería (checkout propio) | Evento con boleto gratis: Boletos → Asistentes (hold de 10 min, familia) → Revisión → Confirmación → Listo | ✅ Orden pagada (estado 1) con su boleto y código; sin errores |
| Inscripción estándar (`RegistrationEntry`, 630 líneas de upstream sobre nuestro cambio) | «Servicio de Navidad»: cantidad → familiar (llena nombre y apellido) → resumen con total | ✅ hasta antes de cobrar (en local las llaves de pasarela no se descifran: el cobro se prueba en prod) |
| Check-in VidAventura | Kiosco de prueba en 1024×768 (iPad): bienvenida, búsqueda por teléfono, familia, persona, sala, confirmación | ✅ «Aceptar» visible (el `.nocompile` funciona); check-in a Exploradores |
| Etiquetas | Impresora ZPL falsa en `127.0.0.1:9101` | ✅ 2 etiquetas (niño y padres), mismo tamaño que en la 19.8.1 |
| Check-in con iPad real (2026-12-03, Fredy) | App Rock Check-in en el iPad apuntando al sitio de prueba por la red local + impresora Zebra por Bluetooth | ✅ check-in e impresión correctos (al terminar, regresar la app del iPad a la dirección de prod) |
| Check-in con iPad real, P6 (2026-12-04, Fredy) | Lo mismo, con el código final del día en el sitio local (Check-in Manager y Family Hub recompilados) | ✅ «funcionó bien» (al terminar, regresar la app del iPad a la dirección de prod) |
| Plantilla de horarios guardada (2026-12-03, Claude) | `GetTemplate`/`SaveTemplate`/`Generate` en 862 (sede 2) y `ProcessScan` en 863 | ✅ rechaza horario sin día, duplicado y sello viejo (409); crea «Domingo 16:00 h» semanal (solo domingo); «Aplicar plantilla» en una semana vacía: 7 cupos, «Domingo 7:00 h» solo el domingo, sábado oculto; la puerta trata el horario nuevo como propio («no es para hoy»). Datos de prueba borrados; queda la plantilla guardada de la sede 2 y el Schedule 102 en `Rock19Test`. Unitarias 104/104 |
| Editor de la plantilla más claro (2026-12-03, Claude) | 862, sede 2: textos, agregar en un paso, capacidad mínima 1, sin visibilidad en la edición, «Sin cambios», confirmación al cancelar | ✅ detalle en `Rock.Blocks/QREVENT/CHANGES.md` § 2026-12-03 (b); la API ignora `showInApp` y rechaza capacidad 0 (400). Plantilla de la sede 2 restaurada. Unitarias 107/107 |
| Trabajo nocturno de cupos (2026-12-03, Claude) | Trabajo «Reservas: crear cupos de las próximas semanas» creado inactivo en «Trabajos programados» y corrido con «Run Now» 4 veces (26 semanas) | ✅ 72 creados solo en la sede con plantilla; 2.ª corrida 0; respeta desactivados, domingo con especial y «oculto»; horario inactivo → Warning sin crear nada. Cupos de prueba borrados (560 como antes); el trabajo queda inactivo en `Rock19Test`. Detalle en `Rock.Blocks/QREVENT/CHANGES.md` § 2026-12-03 (d). Unitarias 153/153 |
| Candado de la reversa y resultado siempre guardado (2026-12-04, Claude) | `19.9.0_reversa_restaurar_bd.sql` e `Invoke-SqlDesdeWeb.ps1` contra la BD local `Rock18`, con la misma forma de correrlos que en prod (`-BaseMaster`) | ✅ T1: con el respaldo del 3-dic (22 h) **se negó** y no tocó la BD (msdb sin restauración nueva). T2: respaldo nuevo OK (19 s). T3: el candado lo aceptó y restauró (14 s), mismo estado que el respaldo. T4: sesión cortada con `KILL` a mitad → «INTERRUMPIDO», el `.txt` guardó lo que alcanzó a salir, código 1. T5: conexión que no abre → igual. T6: corrida normal sin cambios (código 0) |
| Unión de lo propio con la 19.9.0 (2026-12-04, Claude) | Los 682 archivos propios (19.8.1 oficial → rama de prod) contra la rama 19.9 | ✅ 650 idénticos byte a byte a prod; 22 cambiados solo por trabajo propio de esta semana; los 10 que también cambió Rock = unión limpia de 3 vías y revisados uno por uno (nada de Rock choca con lo propio). **Hallazgo:** el «Agregar por ID» propio de PersonMerge no tenía el candado EDIT que Rock 19.9.0 puso en los demás botones → corregido |
| Precompilación completa (2026-12-04, Claude) | `aspnet_compiler -v / -p RockWeb -c -errorstack` | ✅ **0 errores**, 45 advertencias de APIs obsoletas, 521 páginas/controles: lo mismo que con la 19.8.1 (`UPGRADE_19.8.1.md` §14.2) |
| Precompilación completa, repetida (2026-12-04 tarde, Claude) | Lo mismo, después de los cambios del día (Check-in Manager, Family Hub) | ✅ **0 errores**, las mismas 45 advertencias, 521 páginas/controles, 1.7 min |
| Tipos de bloque y de entidad (2026-12-04, Claude) | `Test-TiposRock.ps1` sobre `Rock19Test` | ✅ 865 OK de 878; los 13 restantes son los restos ya documentados (`INVENTARIO` §5). Entidades de plugins: igual que antes (faltan solo las 2 acciones viejas conocidas) |
| WebForms unidos, en vivo (2026-12-04, Claude) | Revisión de duplicados, fusión de personas, detalle de inscripción, persona del Check-in Manager, editor de etiquetas | ✅ cargan sin errores; resumen de pagos propio («Cost Q200,00 / Balance Q0,00»); «Agregar por ID» agrega con EDIT y avisa con un Id inexistente. Fredy unió duplicados reales en local desde la pantalla de revisión: bien |
| Plugins de pago y Odoo (2026-12-04, Claude) | `Dependencies\Rock*.dll` de Odoo, Epay y Cybersource refrescadas a 19.9.0 + `build-all.ps1 -SkipCore` | ✅ 8 de 8 plugins compilan y referencian Rock 19.9.0; Epay VisaNet (pasarela activa), Cybersource y la acción de Odoo resuelven su tipo; Dar carga; humo 14/14 |
| Cascada Departamento → Municipio (2026-12-04, Claude) | `api/v2/Controls/AddressControlGetConfiguration` (Rock cambió +167 líneas junto a la cascada propia) | ✅ GT: 22 departamentos; «Guatemala»: 17 municipios |
| Lo que solo existe en prod (A1b, 2026-12-04, Claude) | Muestras de prod del 24-nov (`App_Code`, `.ashx`, DLLs del Rock Shop y viejas, Apollos, Asistencia, MinistryPass) cargadas en la 19.9.0 local | ✅ el sitio arranca (`App_Code` compila), los handlers de pases responden «No Pass Template Provided.», MinistryPass y Apollos cargan, 0 excepciones nuevas. Local restaurado (`git status` sin cambios en esos archivos) |
| Duplicados: job de detección | — | **No se corrió en local:** en `Rock19Test` tiene la IA de Azure activa y mandaría nombres reales afuera. El plugin compila contra 19.9.0; en prod corre como siempre |
| Check-in Manager: redirección con `CampusId`/`LocationId`/`ScheduleId` (2026-12-04, Claude) | Antes del cambio: `/checkinmanager?CampusId=1` dejó un `NullReferenceException` de `CheckInContextSetter` (Visor de eventos 1309 + `ExceptionLog`), igual que en prod. Con `options.Campuses?.Count` (`Rock.Blocks.dll` recompilado, solo ese DLL a `RockWeb\Bin`): la misma dirección y `?LocationId=133&ScheduleId=60` | ✅ redirige, carga «Lista de sala» con el horario elegido, selector en español (Traductor) y **0 errores** nuevos; humo HTTP 14/14 |
| Family Hub: email inválido (2026-12-04, Claude) | Página `/vrencuesta` (994), editar el propio registro: (1) `correo prueba@gmail`; (2) `correo..prueba@gmail.com` (pasa la revisión del navegador, la regla de Rock lo rechaza); (3) correo original sin cambios. `Rock.Blocks.dll` + bundle de FamilyHub recompilados | ✅ (1) aviso junto al campo, no llama al servidor; (2) el servidor responde «El email no es válido…», aviso rojo arriba y la vista sube a él, nada guardado; (3) «Cambios guardados.». **0 errores** después del arranque; humo HTTP 14/14 |
| Correcciones de la revisión P7 (2026-12-04, Claude) | Escáner con horarios de «Service Times»; `notranslate` en 5 bloques; candado del respaldo; reversa desde RESTORING; `Invoke-SqlDesdeWeb` línea a línea y código 2; preflight sin errores por permisos (detalle en el PLAN, «P7 sobre el diff final») | ✅ Filtro del escáner en `Rock19Test`: solo suma el horario 60 (sin fechas futuras). Respaldo: se niega en `Rock19Test` (307 «Rock», `SpecialDate`) con código 2 y pasa en las BD de antes; respaldo completo OK en una BD desechable. Reversa en esa BD: desde RESTORING y desde ONLINE → «OK … restaurada». Salida escrita a mitad de un `WAITFOR`; nombre con segundos; `-Salida` relativa bien; dentro de RockWeb se niega. Bloque 4 del preflight con un usuario sin permisos: el `CATCH` atrapa y sigue. P3 153/153; P4 HTTP 14/14 y BD 12 OK (el REVISAR es el de P3b del 3-dic). BD desechable y su `.bak` borrados. Precompilación de `RockWeb` con el `Rock.Blocks.dll` nuevo: **0 errores**, 45 advertencias, 521 páginas/controles |
| Check-in Manager | Campus → sala Exploradores | ✅ el niño aparece «Presente» |
| Reservas dominicales | App (860): reservar domingo 9:00 → QR → cancelar | ✅ reserva creada y cancelada (estado 2) |
| Páginas propias | 860, 862, 863, 847, 962 (Dar), 993 (Wallet), 1038/1040/1041 (QR) | ✅ cargan sin errores |
| Llaves REST | `Dev Tools/Upgrade/19.9.0_llaves_rest.sql` (la 19.9 rechaza llaves de logins sin confirmar, bloqueados o REST users inactivos) | ✅ 4 llaves, 0 afectadas (copia del 19-nov) |
| Wallet (API PassKit propia) | `POST /api/vidareal/wallet/v1/log` | ✅ 200; el flujo completo con iPhone solo en prod (certificado cifrado) |
| Hotfixes 341/344/346/347 | Uso de `{[ chart ]}` en contenido / regla «All Users» de la API de Tags | ✅ 0 usos de `{[ chart ]}`. **Corrección 2026-12-03:** el «0 reglas» se midió en `Rock19Test` **después** de que la 19.9.0 ya había corrido (el hotfix 341 las había borrado). En la copia de prod del 5-nov hay **3**: en prod el 341 borrará esas 3 reglas de permiso sembradas por Rock (corrección de seguridad de Spark; nada del código propio usa esa API). El preflight 19.9.0 (bloque 12b) las cuenta en prod antes de la ventana |

## Pendiente para la fase A y la ventana

1. Fase A: diagnóstico, inventario, muestras de `App_Code` (A1b hecho en local el 2026-12-04 con las del 24-nov), preflight con valores esperados nuevos (última migración
   del core **igual** a la de hoy; «Rock» en `PluginMigration` 296 → 307), **`19.9.0_llaves_rest.sql` en prod**,
   ensayo de respaldo. **`web.config`: la plantilla `RockWeb/web.config` no cambió entre 19.8.1 y 19.9.0**
   (`git diff 19.8.1 19.9.0 -- RockWeb/web.config` vacío): el de prod se queda como está, no hace falta fusionar.
2. Kit con `New-KitUpgrade.ps1` desde esta rama (incluye `Styles\.nocompile` del kiosco).
3. Retirar en la ventana `Blocks\QREVENT\TestCybersource.ascx(.cs)` (no compila desde la 19; páginas 850/851).
4. Verificación en prod después de arrancar: Dar con un pago real (o donación de Q1), compra de boleto con pago + FEL,
   check-in e **impresión en el iPad** del Mostrador, un iPhone que actualice su pase de Wallet, envío de un correo y
   un WhatsApp de prueba, y que alguien del equipo de eventos abra la administración de sus inscripciones (hotfix 352
   reordena esas reglas de seguridad).
