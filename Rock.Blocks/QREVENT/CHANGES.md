# QREVENT — Modulo de Check-in con QR (Backend)

Última actualización: 2026-12-09 (dos páginas de reserva: la 860 solo domingos y otra para los especiales, ver la última sección); antes, 2026-12-04 (revisión P7: el escáner recibe los horarios de «Service Times»; antes, 2026-12-03 (d): job que crea solo los cupos que faltan de las próximas semanas, ver la última sección; antes: plantilla de horarios guardada por sede y su pantalla más clara)

## Que es QREVENT

QREVENT es un modulo completamente nuevo desarrollado para VidaReal.tv, **no existe en el Rock original** (SparkDevNetwork/Rock). Implementa check-in de asistencia mediante codigos QR para eventos y servicios dominicales. Fue desarrollado originalmente en Rock 15.5.1 y migrado a Rock 18.1 (rama `hotfix-18.1`).

El modulo cubre dos casos de uso distintos:
1. **Check-in de asistencia** a eventos via escaneo de QR con la camara del dispositivo.
2. **Reservacion de lugar** en servicios dominicales con sistema de hold temporal y codigo QR de ingreso.

---

## Estado al 2026-10-15

Todo el codigo de QREVENT esta **commiteado** en `hotfix-18.1`: `ae2f580256` (2026-09-07:
PersonAlias, RealTime, metricas, ventana de 10 min) y `ab11c9d250` (2026-09-24: ventana de 30 min
+ bloqueo `-5`, ver la ultima seccion). Sin cambios de codigo de QREVENT despues de esa fecha.

| Cambio | Estado |
|---|---|
| Todo lo de la tabla de abajo (al 2026-09-07) | En prod |
| Tarjeta «Bienvenido» a 10 min (07-sep) | Superada por la de 30 min; no hace falta subirla por separado |
| **Ventana «Bienvenido» de 30 min + bloqueo server-side de reservas nuevas (`-5`)** + horarios llenos visibles («Lleno» / «Solo N») + saludo en primer nombre + primer apellido + sin CTA «Reservar otro servicio» (10-sep) | **En producción** (confirmado por Rodolfo, 2026-10-15). (`Rock.Blocks.dll` + `SundayServiceRegistration.obs.js` + `sundayServiceCapacityAdmin.obs.js`). |
| Fix de deadlock del check-in (`sp_SundayServiceCheckIn`) + guardado de QR en iOS/WebView | **En producción** (confirmado por Rodolfo, 2026-10-15). |
| «Bienvenido» RealTime | **PENDIENTE (2026-10-15):** sigue sin verse funcionar con un escaneo real (revisar `/rock-rt` desde el WebView). |
| Correos duplicados por doble clic y cancelacion de reserva ya escaneada | **PENDIENTE de decision de negocio** (ver «Hallazgos abiertos»). |
| **Servicios especiales de una sola fecha** desde Configuración Domingos (2026-11-20) | **Rama `reservas-servicios-especiales`** (sale de `hotfix-18.1`). **En producción desde el 2026-11-27**: llegó con el upgrade a la 19.8.1 (código en `Produccion_RockRMS_VidaReal_v19.8.1`; columnas con el paso C8 de la checklist). Ver la última sección. |

**Ojo al redesplegar:** el `Rock.Blocks.dll` de hoy se compila del mismo arbol que Eventos §9.40 y
el modulo QR (incluido su filtro de Uso, commiteado en `36fa46789a`, ya en `hotfix-18.1`). El kit de
`Dev Tools/Deploy/SundayService_PersonAlias/` quedo **OBSOLETO** como artefacto: su `Rock.Blocks.dll` y su
`SundayServiceRegistration.obs.js` son del 2026-09-07 (ventana de 10 min); no usarlos.

## Estado en produccion (al 2026-09-07)

| Cambio | Estado |
|---|---|
| Los 4 bloques, hardening SQL, fix de deadlock | En prod desde antes de sep-2026 |
| Cierre de horarios pasados (01-sep) | En prod |
| Hora del servidor en el contador del escaner (03-sep) | En prod |
| Ventana de check-in 15 min antes (05-sep) | En prod desde 2026-09-06 |
| Contador de ingresos + pestaña Metricas (06-sep) | En prod desde 2026-09-06 |
| Identidad por `PersonAliasId`: Step1 + DLL + Step2 (06-sep) | **En prod desde 2026-09-06**; verificado el 07-sep |
| «Bienvenido» RealTime al escanear (06-sep) | Codigo en prod; **el aviso en vivo no se ha visto funcionar con un escaneo real** |
| Tarjeta «Bienvenido» limitada a 10 min (07-sep) | Superada por la de 30 min, que esta en prod (confirmado 2026-10-15) |

~~Nada de esto esta commiteado todavia~~ — corregido 2026-10-15: commiteado en `ae2f580256` (2026-09-07).
Los binarios y el registro del despliegue viven en
`Dev Tools/Deploy/SundayService_PersonAlias/README.md`.

**Deuda conocida:** nadie marca `Status = 4` (no-show). Las reservas de un servicio al que la
persona no llego se quedan en `Status = 1` hasta que reserva otra vez, y el front manda siempre
`forceReplaceExisting: true` para que eso no la bloquee. El no-show existe como numero solo en
la pestaña Metricas, calculado por fecha pasada. Cerrarlo de verdad pide un job de Rock que
cierre los slots del domingo anterior; no esta escrito.

---

## Los 4 bloques backend

### 1. CelebremosQrCheckIn.cs

**Proposito:** Check-in para eventos del grupo "Celebremos" con marcacion de Step en Rock.

**Como funciona:**
- El usuario escanea el QR personal de una persona (el codigo contiene un `Alternate Identifier` o `PersonSearchKey`).
- El bloque resuelve el `PersonAliasId` via `PersonSearchKeyService`.
- Marca un **Step** del programa Celebremos (StepProgramId = 5) como completo (StepStatusId = 8).
- Soporta QR con URL completa (extrae el parametro `alternateIdentifier`, `altId`, `aid`, etc.) o valor plano.

**Block Actions:**
- `GetGroups`: Devuelve los grupos activos con nombre "Celebremos" para filtrar por campus.
- `GetSteps`: Devuelve los StepTypes activos del programa Celebremos (StepProgramId = 5).
- `ProcessCheckIn(campusId, stepTypeId, qrCode)`: Valida el QR, busca la persona y marca el Step como complete. Previene doble marcacion.

**Constantes importantes:**
- `GroupNameCelebremos = "Celebremos"`
- `StepProgramIdCelebremos = 5`
- `StepStatusCompleteId = 8`

---

### 2. QRScanner.cs

**Proposito:** Escaneo QR generico para registrar asistencia en cualquier `RegistrationInstance` de Rock.

**Como funciona:**
- Muestra lista de eventos (RegistrationInstances activos).
- Al seleccionar un evento, permite escanear el QR de un registrante.
- El QR contiene el valor del atributo `UniqueQrCode` del `RegistrationRegistrant`.
- La asistencia se registra escribiendo `"Si"` en el `AttributeValue` con `AttributeId = 8400` del registrante.
- Tambien registra la fecha/hora en `AttributeId = 8401`.
- Alternativa manual: busqueda por nombre/email del registrante + marcado desde lista.

**Block Actions:**
- `SearchEvents(q, showAll)`: Busca RegistrationInstances por nombre. Puede incluir eventos finalizados.
- `SearchRegistrants(eventId, q, take, includeCheckedIn)`: Busca registrantes por nombre/email dentro del evento.
- `ProcessQr(eventId, code)`: Valida que el codigo QR corresponda a un registrante inscrito en el evento y marca asistencia.
- `CheckInRegistrant(eventId, registrantId)`: Marca asistencia manualmente desde lista (sin QR).

**Atributos fijos en DB:**
- `AttributeId 8400`: Asistio (valor "Si"/"No")
- `AttributeId 8401`: FechaAsistencia (datetime)
- `Attribute.Key = "UniqueQrCode"` en `RegistrationRegistrant`: codigo QR unico por registrante

---

### 3. ReservationScanner.cs

**Proposito:** Escaner QR para el ingreso al servicio dominical. Lee codigos de reservacion de la tabla `SundayServiceReservation` y marca asistencia.

**Como funciona:**
- Detecta automaticamente el slot activo del dia segun el horario del campus configurado. El operador nunca elige el horario a mano.
- La ventana de check-in se abre **15 minutos antes** de la hora de inicio del servicio (eran 10 hasta el 2026-09-05) y cierra **1 h 20 min despues** de esa misma hora de inicio. Ambos valores son decision de negocio y estan fijos en el codigo (`CheckInOpensMinutesBeforeStart` / `CheckInClosesMinutesAfterStart`), no son configurables. El cierre debe seguir igual a `ReservationClosesMinutesAfterStart` del bloque de reserva (ver seccion del corte horario, 2026-09-01).
- El cierre **no** usa el `DTEND` del iCalendar. El servicio dura ~2 h, asi que con `DTEND` la ventana del servicio anterior seguia abierta cuando la del siguiente ya habia abierto: habia dos slots vigentes al mismo tiempo y `sp_SundayServiceCheckIn` exige que la reserva sea exactamente del slot activo, asi que el solapamiento rechazaba en la puerta a gente con reserva valida.
- Si aun asi dos ventanas se solaparan, gana el horario cuya **hora de inicio esta mas cerca de "ahora"**. El `ORDER BY sch.Id` del query no guarda relacion con el orden cronologico y no sirve como desempate.
- Extrae la hora de inicio del iCalendar (`DTSTART`) del Schedule de Rock.
- Usa throttling en memoria para bloquear escaneos invalidos excesivos (60 intentos en 10 segundos).
- Requiere que el operador tenga permiso `EDIT` sobre el bloque.
- Actualiza el `Status` de la reservacion a `3` (asistio) via SQL directo con `UPDATE ... WHERE Status = 1`.

**Block Attributes configurables:**
- `CampusId`: ID del campus para filtrar slots activos.
- `AllowedScheduleIds`: Lista CSV de ScheduleIds permitidos (ej: `7,9,11,13,18`). **Desde 2026-11-20**
  el escaner acepta ademas los slots cuyo Schedule esta en la categoria de servicios especiales
  (`SundayServiceCapacityAdmin.SpecialServiceCategoryGuid`), sin agregarlos a esta lista. **Desde 2026-12-03**
  acepta tambien los horarios de la plantilla guardada de su sede, y **desde 2026-12-04** los de la categoria
  «Service Times» de Rock (ver las ultimas secciones).

**Block Actions:**
- `GetActiveSlot()`: Devuelve el slot activo o informacion del proximo horario. El "Proximo: ..." se ordena por la hora real resuelta del iCalendar, no por `ScheduleId`.
- `ProcessScan(reservationCode)`: Valida el codigo de reservacion y marca asistencia. Con `ResultCode = 1` emite el aviso RealTime del «Bienvenido» al telefono del feligres (fire-and-forget, nunca retrasa la respuesta al escaner; ver la seccion de RealTime).

**Estados que devuelve `ProcessScan` (campo `status`):**
- `checked_in`: asistencia registrada.
- `already_used`: la reserva ya tenia check-in (idempotente, no vuelve a contar).
- `other_schedule`: el codigo existe pero pertenece a **otro horario** (ResultCode `-2`). Se separo del mensaje generico porque el operador necesita distinguirlo de un QR inventado para poder resolverlo en la puerta. No revela de que horario es ni de quien.
- `invalid_qr`: codigo inexistente (`-1`) o reserva cancelada / no-show (`-3`). Mismo mensaje para ambos, sin revelar el motivo.
- `error`: fallo inesperado (`-99`) o sin horario activo.

Los cuatro casos de rechazo cuentan para el throttle de escaneos invalidos.

**Soporte para kiosko nativo Rock:**
- Detecta `KioskId` via QueryString para integracion con el sistema de kiosko de Rock Check-in.

**Estados de reservacion (SundayServiceReservation.Status):**
- `1`: Activa (puede hacer check-in)
- `2`: Cancelada
- `3`: Ya hizo check-in (ya asistio)
- `4`: Otro estado invalido

**Throttling anti-abuso:**
- Cache en `MemoryCache.Default` por clave `PersonId:IP`.
- Limite: 60 intentos invalidos en 10 segundos activa bloqueo.
- Un escaneo exitoso limpia el contador.

---

### 4. SundayServiceRegistration.cs

**Proposito:** Registro de lugares para el servicio dominical. Permite al usuario reservar cupo con sistema de hold temporal y recibe un codigo QR de confirmacion.

**Flujo completo de reservacion:**
1. Usuario selecciona campus (muestra imagen del campus si esta configurada).
2. Usuario elige cantidad de personas (max 8).
3. Sistema muestra horarios disponibles para la semana (proximos 7 dias).
4. Al seleccionar horario, se crea un **hold temporal** (2 minutos, maximo 3) via `sp_SundayServiceHoldUpsert`.
5. Usuario confirma: el hold se convierte en reservacion permanente via `sp_SundayServiceReservationConfirm`.
6. Se genera codigo QR con `ReservationCode` (alfanumerico corto, max 10 caracteres).
7. Se dispara un **Workflow de confirmacion** (configurable) que envia notificacion.
8. El usuario puede descargar el QR como imagen JPEG.
9. El usuario puede cancelar la reserva o cambiar de horario.

**Block Actions:**
- `GetWeekSlots(campusId)`: Devuelve slots disponibles agrupados por dia (proximos 7 dias).
- `HoldUpsert(campusId, occurrenceDate, scheduleId, quantity, holdMinutes)`: Crea o actualiza hold temporal via SP.
- `ConfirmReservation(holdToken, forceReplaceExisting, esReemplazo)`: Confirma reserva desde hold via SP.
- `CancelReservation(reservationId)`: Cancela reserva activa via SP.
- `GetActiveReservation()`: Devuelve la reserva activa actual del usuario (`Status = 1`, horario no cerrado).
- `SubscribeToReservation(connectionId)`: Une esa conexion RealTime al canal de su reserva activa. El cliente **nunca** elige canal; lo resuelve el servidor.
- `GetTodayCheckIn()`: Devuelve el check-in de hoy (`Status = 3`) si tiene menos de 10 minutos. Es el respaldo del «Bienvenido» cuando el socket no estaba vivo.

**Procedimientos SQL utilizados:**
- `sp_SundayServiceHoldUpsert`: Crea/actualiza hold con logica de concurrencia (UPDLOCK, HOLDLOCK).
- `sp_SundayServiceReservationConfirm`: Confirma reserva a partir del hold.
- `sp_SundayServiceReservationCancel`: Cancela reserva activa.

> **Identidad por `PersonAliasId` (desde 2026-09-06).** El bloque manda `@PersonAliasId =
> currentPerson.PrimaryAliasId` ademas de `@PersonId`, y las lecturas de «mi reserva» filtran por
> **conjunto de alias** (`r.PersonAliasId IN (SELECT Id FROM PersonAlias WHERE PersonId = @PersonId)`),
> no por `PersonId`. Eso la hace inmune a las fusiones de personas. Los SPs vigentes son los de
> `Dev Tools/Sql/QREVENT_SundayService_PersonAlias_Step1.sql`, **no los del hardening**.

**Codigos de resultado de los SPs:**
- `1`: Exito
- `0`: Sin capacidad / hold expirado
- `-1`: Slot/hold no encontrado
- `-2`: Ya existe reserva activa / reserva no pertenece al usuario
- `-3`: No se pudo reemplazar reserva existente
- `-4`: El horario ya cerro (lo devuelve el bloque, no el SP; ver seccion del corte horario)
- `-98`: No se pudo resolver la identidad (no llego ni `@PersonAliasId` ni `@PersonId`)
- `-99`: Error inesperado

**Tabla SundayServiceSlot:** Campos clave: `Capacity`, `ReservedCount`, `HoldCount`, `OccurrenceDate`, `ScheduleId`, `CampusId`, `IsActive`.

**Disponibilidad calculada:** `available = Capacity - ReservedCount - HoldCount`

> **`available` si se muestra al usuario final.** El 2026-08-26 se oculto por unas horas y se
> revirtio: el asistente ve "Cupo: N" en cada horario. `GetWeekSlots` lo envia y
> ademas alimenta el filtro del front (`s.isAvailable && s.available >= quantity`), que descarta
> los horarios que no alcanzan para la cantidad pedida.

**Imagen de campus:** El bloque consulta `AttributeId 8543` en la tabla `AttributeValue` para obtener el GUID de la imagen del campus. La URL se construye como `/GetImage.ashx?guid={guid}`.

**Workflow de confirmacion (opcional):**
- Atributos enviados al workflow: `Persona`, `CodigoReserva`, `ReservationId`, `EsReemplazo`, `Campus`, `Horario`, `Fecha`, `Cantidad`.

**Merge fields en la plantilla del correo (2026-08-24):**

`Entity` **no existe** como merge field en la accion *Send Email* de un workflow.
`ActionComponent.GetMergeFields()` (Rock/Workflow/ActionComponent.cs:362) solo agrega
`Action`, `Activity` y `Workflow` sobre los comunes (`Global`, `CurrentPerson`, `Date`,
`Campuses`). Por eso `{{ Entity.NickName }}` y `{{ Entity.Email }}` renderizaban vacio
mientras los `{{ Workflow | Attribute:'...' }}` si funcionaban.

Aunque el bloque pasa la persona como entidad (`LaunchWorkflowTransaction<Person>` la
resuelve en `GetEntity()` y la entrega a `WorkflowService.Process`), esa entidad se usa
para procesar el workflow: nunca se expone en Lava con el nombre `Entity`.

La forma correcta es leer el atributo `Persona` que el bloque ya puebla:

```liquid
{% assign persona = Workflow | Attribute:'Persona','Object' %}
{{ persona.NickName }}
{{ persona.Email }}
```

`PersonFieldType` implementa `IEntityFieldType`, asi que el qualifier `'Object'`
devuelve el `Person` completo (Rock/Lava/Filters/LavaFilters.cs:2203-2217 ->
Rock/Field/Types/PersonFieldType.cs:193-203). Atajo para un solo campo:
`{{ Workflow | Attribute:'Persona','NickName' }}`.

`{{ Person.NickName }}` tambien funcionaria, pero **solo** si el *Send To Email
Addresses* de la accion apunta al atributo `Persona`: en ese caso
`SendEmail.cs:447-450` inyecta `{ "Person", person }` en el diccionario de ese
destinatario. Si alguien cambia el destinatario a un correo literal o a un grupo, el
saludo se rompe en silencio. Preferir `Workflow | Attribute`.

**Ojo:** Lava resuelve el atributo por su **Key**, no por el nombre visible. Si la Key
quedo como `persona` en minuscula o `Persona_1`, el filtro devuelve vacio y reaparece
el mismo sintoma.

---

## Arquitectura de escaneo QR

### Tecnologia base: ZXing (biblioteca de terceros)

Todos los bloques de escaneo usan **ZXing** (`@zxing/browser` + `@zxing/library`) para decodificar QR codes desde la camara del dispositivo en tiempo real.

**Estrategia de build (vendor bundle):**
- Archivo fuente: `Rock.JavaScript.Obsidian.Blocks/src/QREVENT/vendor/zxing.lib.ts`
  - Contiene: `export * from "@zxing/browser";`
- El pipeline de build de Rock compila este archivo y lo copia a:
  - `dist/QREVENT/vendor/zxing.lib.js`
  - `RockWeb/Obsidian/Blocks/QREVENT/vendor/zxing.lib.js`
- El frontend lo carga dinamicamente en runtime via SystemJS:
  ```typescript
  const mod = await SystemJs.import("/Obsidian/Blocks/QREVENT/vendor/zxing.lib.js");
  const reader = new mod.BrowserQRCodeReader();
  ```

### Flujo de escaneo con camara

```
1. Usuario presiona "Iniciar camara"
2. Se solicita permiso con navigator.mediaDevices.getUserMedia()
   - Prioriza camara trasera (facingMode: "environment")
   - Fallback a camara frontal si trasera falla
3. El stream de video se asigna a un elemento <video>
4. Se instancia BrowserQRCodeReader de ZXing
5. Loop de escaneo: decodeOnceFromVideoElement()
   - Si detecta QR: extrae texto, aplica cooldown (900ms entre escaneos)
   - Si no detecta: hace nuevo intento (loop recursivo)
6. Al detectar un codigo valido:
   a. Se activa vibracion del dispositivo (35ms, si soportado)
   b. Se envia el codigo al backend via BlockAction
   c. Se muestra banner con resultado (verde/amarillo/rojo)
   d. Se muestra modal con autocerrado (2.8-3 segundos)
   e. Se aplica hold post-resultado (mismo tiempo que el modal)
   f. Se reanuda el escaneo
```

### Manejo de errores de camara

- `NotAllowedError`: Permisos denegados por el usuario.
- `NotFoundError`: No hay camara disponible en el dispositivo.
- Error generico: No se pudo iniciar la camara.

### ReservationScanner: soporte adicional

El `ReservationScanner` tiene integracion avanzada adicional:
- **Rock Check-in Native Bridge**: Detecta `window.RockCheckinNative` (aplicacion iPad de Rock) y usa su camara nativa si esta disponible.
- **Cambio de camara**: Boton para alternar entre camara frontal/trasera.
- **Persistencia de camara seleccionada**: Guarda el `deviceId` en `localStorage` bajo la clave `CameraDeviceId`.
- **Polling de slot activo**: Verifica cada 30 segundos si el horario cambia (se activa o desactiva).
- **Countdown**: Cuando no hay slot activo, muestra cuenta regresiva al proximo horario con barra de progreso.

---

## EventParticipants: Panel de administracion

### Archivos
- `RockWeb/Blocks/QREVENT/EventParticipants.ascx`
- `RockWeb/Blocks/QREVENT/EventParticipants.ascx.cs`

**Tecnologia:** WebForms clasico de Rock (ASP.NET WebForms + UpdatePanel).

**Proposito:** Panel administrativo para ver y filtrar todos los registrantes de un evento, con estadisticas de asistencia.

**Funcionalidades:**
- Dropdown de seleccion de evento (RegistrationInstance).
- Busqueda por nombre o email con debounce (400ms via JavaScript).
- Filtro de asistencia: "Todos / Solo asistieron / No asistieron".
- Grid paginado (25 por pagina) con exportacion a Excel.
- Columnas: Nombre (link a perfil Rock), Email, Fecha Registro, Estado, Asistio QR, Fecha Asistencia.
- Panel de estadisticas con 4 KPIs:
  - Total Registrados
  - Asistieron
  - No Asistieron
  - % Asistencia

**Atributos que lee:**
- `AttributeId 8400`: Asistio ("Si"/"No")
- `AttributeId 8401`: FechaAsistencia (datetime)

Las estadisticas se calculan siempre sobre el universo completo del evento (no sobre el filtro aplicado).

---

## SundayServiceCapacityAdmin (Obsidian, 2026-07-04)

### Archivos
- `Rock.Blocks/QREVENT/SundayServiceCapacityAdmin.cs`
- `Rock.JavaScript.Obsidian.Blocks/src/QREVENT/SundayServiceCapacityAdmin.obs`

**Proposito:** Administracion de la disponibilidad (slots) por campus: aplica una plantilla de horarios x fechas y permite ajustar capacidad o estado de slots individuales.

Reemplaza al bloque WebForms legacy (`RockWeb/Blocks/SundayService/SundayServiceCapacityAdmin.ascx`), que queda obsoleto. Rediseño del flujo en una sola pantalla:
1. **Contexto**: sede + rango de fechas con presets (4 semanas / 3 meses / 6 meses).
2. **Plantilla de horarios**: cada horario permitido con su capacidad (se prellenan con la ultima capacidad usada en esa sede), vista previa en vivo ("Se aplicara a N slots"), y dos opciones en lenguaje claro (sobrescribir capacidad / desactivar horarios fuera de plantilla).
3. **Disponibilidad del rango**: agrupada por fecha, con barra de ocupacion, contadores (reservados/holds/disponibles), edicion inline de capacidad y activar/desactivar por slot.

**Guardas de seguridad (mismas reglas que el legacy, ahora tambien respaldadas por las CHECK constraints):**
- Nunca baja la capacidad por debajo de `ReservedCount + HoldCount`.
- Nunca desactiva un slot con reservas o holds.
- Solo acepta ScheduleIds de la plantilla de la sede (desde 2026-12-03: la guardada o, si la sede no ha
  guardado, el atributo `Allowed Schedule Ids`).
- Todas las acciones requieren permiso `EDIT` sobre el bloque.

**Block Actions:**
- `GetSlots(campusId, startDate, endDate)`: slots agrupados por fecha + ultima capacidad por horario. Desde el 2026-09-06 devuelve tambien `checkedInCount` (cuantos ingresaron) por slot, en un tipo derivado `SlotListRow` — **no agregar propiedades a `SlotRow`**, que tambien materializan `Generate` y `UpdateSlot` con otros `SELECT`.
- `GetWeeklyMetrics(campusId, startDate, endDate)`: alimenta la pestaña Metricas. Agrupa por semana (lunes a domingo) y por horario: capacidad, reservados, ingresos, no-show y pendientes. Agregado el 2026-09-06.
- `Generate(campusId, startDate, endDate, items[], overwriteCapacity, deactivateOthers)`: aplica la plantilla en una transaccion; retorna conteos (creados/actualizados/reactivados/desactivados/omitidos) y advertencias.
- `UpdateSlot(slotId, capacity?, isActive?)`: ajuste individual con las mismas guardas. Desde 2026-11-20 no
  reactiva un slot que choque con un servicio especial del mismo dia.
- `CreateSpecialService` y `GetUpcomingSpecialServices` (2026-11-20): servicios especiales, ver la ultima seccion.

**Block Attributes:**
- `Allowed Schedule Ids`: CSV de ScheduleIds permitidos. Desde 2026-12-03 es solo el respaldo de las sedes
  que no han guardado su plantilla.
- `Default Campus Id`: Campus por defecto.

**Registro:** el BlockType se auto-registra al reiniciar Rock via `[Rock.SystemGuid.BlockTypeGuid("54953569-5e80-40ac-90b1-d43d20a2c34d")]`. Sustituir el bloque legacy en la pagina de administracion por este.

---

## SQL de hardening

**Archivo:** `Dev Tools/Sql/QREVENT_SundayService_Hardening.sql`

Este script aplica restricciones de integridad a las tablas del sistema de reservaciones. Se debe ejecutar **una sola vez** en produccion despues de verificar que no existan datos invalidos.

**Restricciones que agrega:**
- `CK_SundayServiceSlot_Counts`: `Capacity >= 0`, `ReservedCount >= 0`, `HoldCount >= 0`, y `ReservedCount + HoldCount <= Capacity`.
- `CK_SundayServiceHold_Quantity`: `Quantity > 0`.
- `CK_SundayServiceReservation_Quantity`: `Quantity > 0`.
- `CK_SundayServiceReservation_Status`: `Status IN (1, 2, 3, 4)`.
- `UX_SundayServiceReservation_ActivePerson`: Indice unico filtrado que impide que una persona tenga mas de una reservacion activa (`Status = 1`) al mismo tiempo. **Reemplazado el 2026-09-06** por `UX_SundayServiceReservation_ActivePersonAlias` (misma garantia, por alias) — ver la seccion de PersonAliasId.

**Stored Procedures que define/actualiza:**
- `dbo.sp_SundayServiceHoldUpsert`: Crea o actualiza hold temporal con logica de concurrencia (`UPDLOCK`, `HOLDLOCK`, `ROWLOCK`). Cap. max de hold: 3 minutos. Cap. max de personas: 8.
- `dbo.sp_SundayServiceReservationCancel`: Cancela una reserva activa y actualiza `ReservedCount` del slot.
- `dbo.sp_SundayServiceCheckIn`: Marca la asistencia a partir del codigo QR, respetando el orden de locks Slot -> Reservation. Agregado en v3 (2026-08-24), ver abajo.
- `dbo.sp_SundayService_ConfirmFromHold`: Stub deshabilitado. Usar `sp_SundayServiceReservationConfirm` en su lugar. **No lo llama nadie en el repo.**

> **Este archivo ya no es la version vigente de los SPs.** Desde el 2026-09-06 la fuente de
> verdad de `sp_SundayServiceHoldUpsert`, `…ReservationConfirm`, `…ReservationCancel` y
> `…CheckIn` es `Dev Tools/Sql/QREVENT_SundayService_PersonAlias_Step1.sql`, que los redefine
> con resolucion de identidad por alias. El hardening sigue siendo el origen de las
> restricciones `CHECK` y del resto del esquema.

---

## Fix de deadlock en el check-in (2026-08-24)

**Sintoma:** durante el pico de reservaciones, el escaner de la puerta devolvia
*"Error al procesar el codigo"* de forma intermitente.

**Causa:** el `UPDATE` del check-in vivia suelto dentro de `ProcessScan` y era el
unico acceso a `SundayServiceReservation` que **no tomaba primero el lock del Slot**,
rompiendo la regla que el propio hardening habia fijado para el resto del modulo.
El UPDATE entra por `PK_SundayServiceReservation` y, como cambia `Status`, necesita
`X` en `IX_SundayServiceReservation_SlotPersonStatus`. Al mismo tiempo
`sp_SundayServiceReservationConfirm` entra por ese indice con `UPDLOCK, HOLDLOCK` y
necesita `S` en la clustered. Orden inverso -> ciclo -> deadlock, y SQL Server elige
**siempre** al escaner como victima (es el que menos trabajo de rollback tiene).
La excepcion caia en el `catch` generico, sin reintento.

**Fix:** el check-in se movio a `dbo.sp_SundayServiceCheckIn`, que sigue el mismo
patron que `sp_SundayServiceReservationCancel`: localizar sin lock para conocer el
`SlotId`, lockear el Slot, y recien entonces revalidar la reserva por PK. La logica
de estados (ya-checkeado / cancelada / no-show / otro horario) paso de C# al SP, que
la resuelve bajo lock.

**Medido** (replica fiel de la BD, SPs identicos por hash, concurrencia real):

| | Check-ins OK | Deadlocks | Duracion |
|---|---|---|---|
| UPDATE anterior | 33 / 120 | 87 | 29.8 s |
| `sp_SundayServiceCheckIn` | **120 / 120** | **0** | **5.6 s** |

Aparecia ya con **5 usuarios confirmando en paralelo** (13 deadlocks de 20 escaneos):
lo que importa es la coincidencia temporal, no el volumen. Ninguna de las dos
variantes produjo sobreventa ni drift de contadores: era un problema de
disponibilidad del escaner, no de integridad.

**ResultCodes del SP:** `1` registrado, `0` ya tenia check-in (idempotente), `-1`
codigo inexistente, `-2` la reserva es de otro horario, `-3` cancelada o no-show,
`-99` error. En el bloque, `-1/-2/-3` colapsan al mismo mensaje generico para no
revelar el motivo, igual que antes.

**Nota para futuros SP de este modulo:** requieren `SET QUOTED_IDENTIFIER ON` porque
`SundayServiceReservation` tiene un indice filtrado; sin eso el `UPDATE` falla con
Msg 1934. `sqlcmd` lo pone `OFF` por defecto.

**Limitacion conocida:** el SP hace `ROLLBACK` en sus salidas tempranas, asi que no
se puede invocar con `INSERT ... EXEC` (Msg 3915). Se llama con `SqlQuery`/
`ExecuteReader`, igual que el resto de los SP del modulo.

---

## Prueba de carga y concurrencia (2026-08-24)

Ejecutada contra `QREVENT_LoadTest`, replica fiel de la BD (mismos indices y
constraints; los 5 SP verificados **identicos por hash SHA-256**). 14 escenarios con
concurrencia real, hasta **600 hilos verdaderamente simultaneos**.

**Conclusion: no existe sobreventa.**

| Escenario | Carga | Resultado |
|---|---|---|
| Estampida por el ultimo lugar | 300 personas, capacidad 50 | 50 exactas |
| Cantidades variables 1-8 | 250 personas, capacidad 100 | 100 lugares exactos |
| Cambio de horario concurrente | 120 migran a un slot de 60 | 60 exactas, sin drift en origen |
| Presion extrema | 600 simultaneos, capacidad 100 | 100 exactas, 0 errores |
| Doble clic | 40 personas x 12 clics | 40 reservas activas |
| Holds expirados + cleanup en paralelo | 150 compiten por 40 liberados | 40 exactas |
| Token de hold ajeno | atacante usa token de otro | rechazado (`rc=-1`) |

En ningun escenario hubo drift entre `ReservedCount` y la suma real, personas con dos
reservas activas, ni codigos duplicados. El diseno de Slot como punto unico de
serializacion (`UPDLOCK, HOLDLOCK` + `CK_SundayServiceSlot_Counts`) aguanta.

El unico fallo encontrado fue de disponibilidad, no de integridad: el deadlock del
check-in documentado arriba.

### Hallazgos abiertos (pendientes de decision)

**Correos de confirmacion duplicados.** `SundayServiceRegistration.cs:354-369` encola
el workflow en **cada** `ConfirmRc = 1`. Un doble clic genera varias confirmaciones
validas: medido con 30 personas x 10 clics dio 60 `ConfirmRc = 1`, o sea ~2 correos por
persona, mas 30 filas `Status = 2` de descarte. Solo queda 1 reserva activa por
persona (el indice unico filtrado lo garantiza), asi que no afecta el aforo.

**Cancelar una reserva ya escaneada.** El backend la protege bien:
`sp_SundayServiceReservationCancel` valida `IF @Status <> 1`, devuelve `0` y hace
`ROLLBACK`, dejando `Status = 3`, `CheckedInDateTime` y `ReservedCount` intactos: la
asistencia no se pierde. Dos consecuencias verificadas:

1. El `.obs` (`SundayServiceRegistration.obs`, `confirmCancelReservation`) al recibir
   `resultCode != 1` llama a `refreshActive()`; como `GetActiveReservationInternal`
   filtra `Status = 1`, la reserva ya no aparece y entra en la rama "tratamos la
   operacion como exitosa", mostrando el toast verde **"Reserva cancelada."**. Nada se
   cancelo. El fallback existe para evitar falsos errores, pero aqui acierta por el
   motivo equivocado.
2. Tras el check-in la app deja al usuario "libre", y `sp_SundayServiceReservationConfirm`
   solo reemplaza reservas con `Status = 1` (paso 6). Puede reservar otro horario y
   quedarse con **dos cupos**: los que ya uso mas los nuevos. Los contadores quedan
   exactos y el aforo de cada slot se respeta, asi que no es sobreventa. Si un asistente
   del primer servicio puede reservar el segundo del mismo dia es una decision de
   negocio, no un defecto tecnico.

**Nadie marca el no-show.** `Status = 4` esta en la restriccion `CHECK` y en el diseño, pero
ningun proceso lo escribe. Una reserva a la que la persona no llego se queda en `Status = 1`
indefinidamente; lo que evita que le bloquee la siguiente es que el front manda
`forceReplaceExisting: true` y `Confirm` cancela la activa antes de insertar. Consecuencias:
`ReservedCount` de un slot pasado sigue contando a los ausentes (correcto, era su cupo), y el
no-show solo existe como numero derivado en la pestaña Metricas (`reserved − checkedIn` cuando
la fecha ya paso). Cerrarlo pide un job que cierre los slots del domingo anterior.

Los scripts de la prueba quedaron fuera del repo (scratchpad de la sesion).

---

## Migracion de Rock 15.5.1 a Rock 18.1

Los 4 bloques fueron migrados desde el fork Rock 15.5.1. Los cambios de migracion aplicados fueron:

| Cambio | Rock 15.5.1 | Rock 18.1 |
|--------|-------------|-----------|
| Clase base backend | `RockObsidianBlockType` | `RockBlockType` |
| Override eliminado | `BlockFileUrl` | (eliminado) |
| Imports frontend | `panel`, `rockButton`, etc. | `panel.obs`, `rockButton.obs`, etc. |

La libreria ZXing se agrego como dependencia npm en `Rock.JavaScript.Obsidian.Blocks/package.json`:
- `@zxing/browser ^0.1.5`
- `@zxing/library ^0.21.3`

Build validado con:
- `dotnet build Rock.Blocks/Rock.Blocks.csproj` -> 0 errores
- `npm run build:types` -> OK
- `npm run build-fast` -> OK

**Advertencias de build no bloqueantes:** Browserslist desactualizado + warnings de sourcemap de `@zxing/browser`.

---

## Integracion con Rock

| Componente Rock | Uso en QREVENT |
|-----------------|----------------|
| `RegistrationInstance` | Eventos disponibles para escaneo |
| `RegistrationRegistrant` | Registrantes a los que se marca asistencia |
| `AttributeValue` | Almacena "Asistio" (8400) y "FechaAsistencia" (8401) |
| `PersonSearchKey` | Resolucion de persona via QR en Celebremos |
| `Step` / `StepType` | Marcacion de progreso en programa Celebremos |
| `Campus` | Filtro de grupos y slots por sede |
| `Schedule` / `iCalendarContent` | Determinacion de ventana de check-in por horario |
| `WorkflowType` | Workflow de confirmacion de reserva (opcional) |
| `PersonAlias` | Identificacion de personas en todos los flujos |

---

## Cierre de horarios pasados en la reserva (2026-09-01)

**Sintoma:** a las 12:00 de un domingo el horario de las 11:00 seguia apareciendo
reservable, y la reserva que generaba era inutil: `ReservationScanner` ya no aceptaba
ese QR en la puerta.

**Causa:** el filtro existia (`HasScheduleEnded`) pero cortaba con el **`DTEND`** del
iCalendar. El `DTEND` lo define cada Schedule por separado: el de las 11:00 dura 2 h y
los demas 1.5 h, asi que el cierre salia desparejo y el de las 11:00 quedaba reservable
hasta las 13:00. El escaner, en cambio, ya habia descartado el `DTEND` a proposito (ver
`ReservationScanner.cs`, comentario sobre `CheckInClosesMinutesAfterStart`) y cierra su
ventana a los 60 min de la hora de inicio.

**Fix:** el corte de la reserva pasa a ser `DTSTART + ReservationClosesMinutesAfterStart`
= **1 h 20 min (80 min)**, quemados en el codigo. El helper se renombro a
`IsSlotClosedForReservation`. Con un offset fijo sobre el inicio todos los horarios
cierran con la misma regla, sin depender de la duracion que traiga cada Schedule.

| Horario | Inicio | Cerraba antes (DTEND) | Cierra ahora (inicio + 1:20) |
|---------|--------|-----------------------|------------------------------|
| Sabado 19:00 h  | 19:00 | 20:30 | 20:20 |
| Domingo 7:00 h  | 07:00 | 08:30 | 08:20 |
| Domingo 9:00 h  | 09:00 | 10:30 | 10:20 |
| Domingo 11:00 h | 11:00 | **13:00** | **12:20** |
| Domingo 13:00 h | 13:00 | 14:30 | 14:20 |
| Domingo 18:00 h | 18:00 | 19:30 | 19:20 |

**El escaner se movio al mismo numero.** `CheckInClosesMinutesAfterStart` paso de 60 a
**80** en `ReservationScanner.cs`, asi que reserva y puerta cierran en el mismo instante
y no se emite ningun QR que la puerta vaya a rechazar. Los dos valores tienen que
moverse juntos; cada constante lo dice en su comentario.

Ventanas resultantes de la puerta (servicios 7, 9, 11, 13, 18 + sabado 19:00):

| Servicio | Puerta abre (-10) | Puerta cierra (+1:20) | Reserva cierra (+1:20) |
|----------|-------------------|-----------------------|------------------------|
| Sabado 19:00 h | 18:50 | 20:20 | 20:20 |
| Domingo 7:00 h  | 06:50 | 08:20 | 08:20 |
| Domingo 9:00 h  | 08:50 | 10:20 | 10:20 |
| Domingo 11:00 h | 10:50 | 12:20 | 12:20 |
| Domingo 13:00 h | 12:50 | 14:20 | 14:20 |
| Domingo 18:00 h | 17:50 | 19:20 | 19:20 |

**Sin cruces:** los servicios estan a 2 h de distancia, asi que cada ventana cierra 30
min antes de que abra la siguiente. Nunca hay dos slots vigentes a la vez, que es lo que
exige `sp_SundayServiceCheckIn`. El margen aguanta hasta 110 min de cierre; mas alla las
ventanas se solaparian y volveria el problema que motivo descartar el DTEND.

**El filtro ya no es solo cosmetico.** Antes se aplicaba unicamente al armar el listado
(`GetWeekSlots` / `GetActiveReservation`); ni el C# ni `sp_SundayServiceHoldUpsert`
revalidaban la hora, y el SP solo compara `OccurrenceDate` (fecha sin hora). Como el
`.obs` no recarga los slots por su cuenta, una pantalla abierta desde temprano podia
apartar y confirmar un horario ya cerrado. Ahora se revalida server-side en los dos
puntos de escritura y ambos devuelven `-4`:

- `HoldUpsert` -> `IsScheduleClosedForOccurrence` (resuelve el iCal por `ScheduleId`).
- `ConfirmReservation` -> `IsHoldSlotClosedForReservation` (resuelve el slot via `HoldToken`).

El front muestra en ambos casos *"Ese horario ya cerro. Elegi uno de los que siguen
disponibles."* y refresca la semana.

**Fail-open deliberado:** si el schedule no tiene `iCalendarContent` legible no hay hora
con que comparar y el slot se deja abierto, en lugar de ocultarlo. Hoy los 7 schedules en
uso traen `DTSTART:` plano (sin `TZID`), que es lo que el parser espera.

**Zona horaria:** el corte usa `RockDateTime.Now`. El Global Attribute
`OrganizationTimeZone` esta vacio, asi que Rock cae a la zona del servidor
(`Central America Standard Time`, UTC-6). Si algun dia se fija ese atributo, revisar que
coincida con la zona de la VM.

---

## ReservationScanner: hora del servidor para el contador (2026-09-03)

`GetActiveSlot` y `GetObsidianBlockInitialization` ahora devuelven **`serverNowIso`**
(`RockDateTime.Now`, formato `yyyy-MM-ddTHH:mm:ss`, el mismo sin zona que ya usaba
`CheckInStartIso`).

**Por que:** el contador de "Abre en ..." del `.obs` comparaba `nextCheckInStartIso`
-calculado aca- contra el reloj del dispositivo. Cada escaner abria en un instante
distinto segun como anduviera su reloj, y con el aparato adelantado la pantalla se quedaba
en "Abriendo..." porque el servidor seguia respondiendo `activeSlot: null`. Con esta hora
el cliente calcula el desfase y todos abren a la vez.

Al venir los dos ISO con la misma convencion (sin zona), el offset que calcula el cliente
absorbe tanto la deriva del reloj como una diferencia de zona horaria entre el dispositivo
y el servidor.

**Compatibilidad:** el `.obs` ignora el campo si no viene (`syncServerClock` sale temprano
con `!iso`), asi que el JS nuevo funciona con el DLL viejo -sin corregir el desfase, con el
comportamiento anterior-. Para que la correccion tenga efecto hay que subir el DLL.

Detalle del lado del cliente en `Rock.JavaScript.Obsidian.Blocks/src/QREVENT/CHANGES.md`.

## ReservationScanner: ventana de check-in abre 15 min antes (2026-09-05)

**Pedido del ministerio:** abrir la puerta 15 minutos antes del inicio del servicio en vez de 10.

**Cambio:** `CheckInOpensMinutesBeforeStart` pasa de 10 a 15 en `ReservationScanner.cs`. El cierre
sigue en 80 (`CheckInClosesMinutesAfterStart`), igual que `ReservationClosesMinutesAfterStart` de
`SundayServiceRegistration`. Con servicios a 2 h de distancia quedan 25 min de separación entre el
cierre de una ventana y la apertura de la siguiente (antes 30). La regla general quedó en el
comentario: apertura + cierre < 120 para que no se solapen.

**Sin cambios de front:** el `.obs` recibe `nextCheckInStartIso` del servidor; no tiene el valor quemado.

**Despliegue:** solo `Rock.Blocks.dll`. Se separó a propósito de la migración a `PersonAliasId`
(ver `Dev Tools/Sql/QREVENT_SundayService_PersonAlias_Step1.sql`), que quedó como parche
(`..._Step1_Blocks.patch`) para que este hotfix pudiera salir solo.

## SundayServiceCapacityAdmin: contador de ingresos y pestaña de métricas (2026-09-06)

**Pedido:** la vista de configuración mostraba reservas y holds por slot pero no cuántos
hicieron check-in; además se pidió un dashboard por semana y por horario con barras.

**Backend, dos cambios en `SundayServiceCapacityAdmin.cs`:**

1. `GetSlots` devuelve `checkedInCount` por slot: `SUM(Quantity) WHERE Status = 3`. Es un
   subconjunto de `ReservedCount` (que cuenta `Status IN (1,3)`); se muestra como "X ingresaron"
   junto a Reservados.
2. Nueva acción `GetWeeklyMetrics(campusId, startDate, endDate)`. Agrupa los slots del rango por
   semana (lunes a domingo, etiquetada por el domingo: "Dom 7 sep") y dentro de cada semana por
   horario, en el orden del atributo `Allowed Schedule Ids`. Por cada nivel: `capacity`,
   `reserved` (Status IN 1,3), `checkedIn` (Status 3), `noShow`, `pending`, `isPast`.

**Regla de no-show:** un slot es pasado si `OccurrenceDate < hoy`. Solo entonces
`reserved − checkedIn` se reporta como `noShow`; para hoy y el futuro esa diferencia es `pending`
(todavía pueden llegar). Nadie marca Status 4 en el sistema, así que este es hoy el único lugar
donde el no-show existe como número. Todo en PERSONAS (`SUM(Quantity)`), comparable con
`ReservedCount`.

**Sin cambios de esquema ni de SPs:** dos subconsultas correlacionadas sobre
`SundayServiceReservation`, entran por `IX_SundayServiceReservation_SlotPersonStatus`.

**DTOs nuevos:** `MetricsSlotRow` (privado), `ScheduleMetricsBag`, `WeekMetricsBag`,
`WeeklyMetricsResponseBag`. `SlotBag` gana `checkedInCount`.

**Regresión detectada y corregida en la revisión, antes de desplegar:** la primera versión
agregó `CheckedInCount` directamente a `SlotRow`. Pero `Generate` y `UpdateSlot` también
materializan `SlotRow` con un `SELECT` que no trae esa columna, y EF6 exige que toda propiedad
del tipo tenga su columna en el reader ("The data reader is incompatible with the specified
type"). Habría roto **Generar plantilla** y **Guardar capacidad / Desactivar**. Se resolvió con un
tipo derivado `SlotListRow : SlotRow` que solo usa `GetSlots`. Lección: en este archivo un mismo
Row se materializa desde varios SELECT distintos; nunca agregar propiedades a `SlotRow`.

## Reservas dominicales: identidad por PersonAliasId (2026-09-06, en produccion)

**Problema:** `SundayServiceReservation` y `SundayServiceHold` guardaban `PersonId` sin FK. Al
fusionar dos personas, el merge de Rock repunta los `PersonAlias`, actualiza solo tablas con FK
a `Person.Id`, y borra la persona absorbida: la reserva quedaba apuntando a un Id inexistente.
La página busca «mi reserva» por `PersonId`, así que la persona dejaba de verla, sacaba otra, y
quedaban dos cupos ocupados. Verificado en producción el 04-sep: cero casos hasta hoy, pero
1 009 fusiones desde febrero y la dedup de GPS (~700 merges de gente que sí reserva) lo iba a
disparar.

**Cambio en los bloques:** `SundayServiceRegistration` pasa `@PersonAliasId =
currentPerson.PrimaryAliasId` a los tres SPs (además de `@PersonId`, mientras dure la
transición) y `GetActiveReservationInternal` busca por **conjunto de alias**:
`r.PersonAliasId IN (SELECT Id FROM PersonAlias WHERE PersonId = @PersonId)`. Eso es lo que la
hace inmune al merge: el alias del absorbido sigue existiendo y ahora apunta al superviviente.
`ReservationScanner` resuelve el nombre por `PersonAliasId` con respaldo a `PersonId`, y
`CheckInResultRow` gana `PersonAliasId`.

**Cambio en BD (aparte, `Dev Tools/Sql/…Step1.sql` y `…Step2.sql`):** columna `PersonAliasId`
en ambas tablas, backfill, FK a `PersonAlias` (nunca a `Person`: activaría el UPDATE del merge y
chocaría con el índice único), índices espejo, y los 4 SPs en doble escritura. `Confirm` ahora
cancela **todas** las activas del conjunto de alias antes de insertar, no `TOP 1`: tras un merge
la persona puede tener dos, y cancelar una dejaba dos cupos. Step2 contrae una semana después.

**Orden obligatorio:** Step1 → DLL → un domingo → Step2. El DLL nuevo contra los SPs viejos
falla (parámetro desconocido); los SPs nuevos con el DLL viejo funcionan. Kit y checklist en
`Dev Tools/Deploy/SundayService_PersonAlias/README.md`.

**Sin cambios de front.** Ningún `.obs` conoce `PersonId`.

**Desplegado el 2026-09-06**, no una semana después: Step1 a las 22:20, DLL y bundles con
reinicio, Step2 —tras el fallo de su v1 a las 22:34— a las 22:44, y el ciclo manual de reserva →
cambio → cancelación → escaneo a las 22:48. Se adelantó porque el pipeline estaba vacío (domingo después de los servicios: 0 reservas futuras,
0 holds), así que los caminos de escritura se pudieron ejercitar a mano en lugar de esperar un
domingo real.

**Step2 falló en el primer intento** con `Msg 5074`: SQL Server no permite `ALTER COLUMN` sobre
una columna que participa en índices o FK, y Step1 crea tres índices y dos FK sobre
`PersonAliasId`. La transacción hizo rollback completo, prod no quedó a medias. La v2 suelta
índices y FK, aplica el `NOT NULL`, y los recrea en la misma transacción; se probó antes de la
segunda corrida contra una base local con el DDL exacto de prod y una persona fusionada. Detalle
del incidente en el README del kit.

**Verificado en prod el 2026-09-07:** columnas `NOT NULL`, los índices y las dos FK como se
esperaba (las viejas por `PersonId` eliminadas, las FK confiables), 0 filas sin alias, 0 alias
con dos reservas activas, contadores de slot cuadrados, y ninguna excepción del módulo en el
log. Con esto la precondición de la dedup de GPS (`docs/gps-custom/ETL.md` §3.1) queda cumplida.

## «Bienvenido» en el teléfono al escanear: RealTime (2026-09-06)

**Pedido:** que al escanear el QR en el kiosko, a la persona le aparezca «Bienvenido» en su
teléfono. La app es un WebView de `SundayServiceRegistration.obs`, en primer plano, mostrando
el QR: el caso ideal para push por SignalR. Sin webhook ni backend externo.

**Topic propio en Rock.Blocks:** `QREVENT/RealTime/SundayServiceTopic.cs` —
`SundayServiceTopic : Topic<ISundayServiceClient>` con `[RealTimeTopic]`. Vive aquí y no en
`Rock.dll` porque `Reflection.GetPluginAssemblies()` escanea todos los DLL de Bin: se descubre
solo y el despliegue sigue siendo DLL + bundle. Un canal por reserva
(`sundayservice:reservation:{CODE}`). Patrón de `CheckInTopic` + `CheckInKiosk.SubscribeToRealTime`.

**Suscripción autorizada en el servidor:** nueva acción `SubscribeToReservation(connectionId)`
en `SundayServiceRegistration`. El cliente nunca elige canal: el bloque resuelve la reserva
activa de la persona **por conjunto de alias** y une esa conexión a ese canal. Sin reserva
activa no une a nada.

**Emisión:** en `ReservationScanner.ProcessScan`, **solo con `ResultCode = 1`** (el 0 «ya tenía
check-in» y los rechazos no avisan), después del SP, fire-and-forget con `Task.Run` + try/catch
(mismo patrón que `CheckInDirector.SendRefreshKioskConfiguration`). Nunca retrasa ni hace
fallar la respuesta al escáner. Costo: un envío en proceso, microsegundos; cero consultas.

**Respaldo para cuando el socket no estaba vivo:** nueva acción `GetTodayCheckIn` (Status 3 de
hoy, por conjunto de alias) y `InitBag.todayCheckIn`. La página la usa al cargar, al volver a
primer plano y al reconectar. Así el «Bienvenido» también aparece si la persona reabre la app
después. `GetActiveReservation` **no cambia** (sigue siendo Status 1): una reserva ya ingresada
no bloquea reservar el próximo servicio.

**Compatibilidad de despliegue:** bundle nuevo con DLL viejo → `getTopic` falla y se captura,
las acciones faltantes se capturan; DLL nuevo con bundle viejo → acciones extra sin usar. Cualquier
orden funciona; lo ideal es juntos.

**Verificar en prod antes de confiar:** que el motor RealTime responda desde el WebView
(petición a `/rock-rt` en las herramientas de red). Si un proxy lo bloquea, SignalR cae a
long-polling; si ni eso, la página sigue funcionando sin el aviso en vivo.

## La tarjeta «Bienvenido» solo dura 10 minutos (2026-09-07)

**Pedido:** la primera versión mostraba la tarjeta todo el día del servicio —era a propósito,
para cubrir el caso de escanear con el teléfono bloqueado— y además reaparecía en cada recarga.
Se pidió acotarla a unos diez minutos.

**Una sola constante:** `SundayServiceTopic.WelcomeVisibleMinutes = 10`. Vive en el topic porque
la usan los dos lados: el aviso RealTime y la consulta de respaldo.

**Servidor:** `GetTodayCheckInInternal` agrega `AND r.CheckedInDateTime >= @Since` con
`@Since = ahora − 10 min`, así que una recarga tardía ya no la resucita. Ambos bags
(`TodayCheckInBag` y `ReservationCheckedInBag`) llevan ahora `visibleForSeconds`: los segundos
que le quedan de vida, calculados con el reloj del **servidor**. El aviso en vivo manda 600; la
consulta de respaldo manda lo que reste. Que el conteo salga del servidor evita depender del
reloj del teléfono, que en la práctica va corrido.

**Compatibilidad:** el bundle viejo ignora el campo y se comporta como antes (tarjeta todo el
día); el bundle nuevo con el DLL viejo no muestra la tarjeta, porque trata `visibleForSeconds`
ausente como 0. Lo correcto es subir los dos juntos.

## La ventana «Bienvenido» pasa a 30 minutos y bloquea reservas nuevas (2026-09-10)

Commiteado en `ab11c9d250` (2026-09-24). **En producción** (confirmado por Rodolfo, 2026-10-15).

**Decision de negocio:** `SundayServiceTopic.WelcomeVisibleMinutes` pasa de 10 a **30**, y deja de
ser solo UI: durante esos 30 minutos tras el check-in la persona **no puede apartar ni confirmar**
otra reserva.

**Servidor (`SundayServiceRegistration.cs`):** nuevo `HasRecentCheckIn(rockContext, personId)`
(check-in con `CheckedInDateTime >= ahora - WelcomeVisibleMinutes`). `HoldUpsert` y
`ConfirmReservation` lo revisan y devuelven el nuevo **`resultCode = -5`** («ya tiene check-in
dentro de la ventana de bienvenida»). `ConfirmReservation` lo vuelve a validar aunque el cliente
ignore el `-5` de `HoldUpsert`.

**Front (`SundayServiceRegistration.obs`):** maneja el `-5`; la tarjeta perdio su boton de salida
(quien acaba de entrar espera los 30 min); los horarios llenos se listan deshabilitados con
«Lleno» / «Solo N» en vez de desaparecer; saludo en primer nombre + primer apellido para que
quepa en una linea de movil; se quito el CTA «Reservar otro servicio».

**Tabla de resultCodes de reserva al dia:** 1 ok · 0 / -1 / -2 / -3 (ver secciones previas) ·
-4 horario ya cerro (2026-09-01) · **-5 ventana de bienvenida (2026-09-10)**.

## Servicios especiales de una sola fecha (2026-11-20)

> **Actualizado 2026-11-23** (sección siguiente): ya **no** hay bloqueo por «choque» de horarios (el escáner
> valida cada QR contra su propio cupo), la pantalla se rehízo en pestañas y el despliegue ahora lleva el script
> `QREVENT_SundayService_SlotSettings.sql`. Lo de abajo sobre choques y despliegue queda como historia.

**Pedido:** poder habilitar desde la pantalla Configuración Domingos (página 862) un servicio que no
es de la plantilla semanal (Nochebuena el 24 de diciembre, un domingo con un solo servicio o con otro
horario), con reservas y escaneo en la puerta, **sin tocar horarios de Rock ni atributos de bloques**
el día del evento.

**Por qué no alcanzaba lo que había:** la plantilla (`Generate`) solo entiende Schedules semanales con
`BYDAY` (los de una sola fecha salen «sin día» y se omiten), y el escáner solo acepta los ScheduleIds
de su atributo `AllowedScheduleIds`. Un horario especial exigía crear el Schedule semanal a mano,
agregarlo a los atributos de los bloques 862 y 863 y generar el slot con un rango de un día.

**Rama:** `reservas-servicios-especiales`, sale de `hotfix-18.1` (`81ed172522`). El código de QREVENT
es idéntico en `hotfix-18.1` y en la rama de la 19 (`Produccion_RockRMS_VidaReal_v19.8.1`), así que el mismo
cambio aplica en las dos (verificado: el parche se aplica limpio y compila contra 19.8.1, ver abajo).

### Cómo funciona

- **Categoría propia de Schedule:** «Servicios especiales (Reservas)», Guid
  `8d391e10-1d7e-40cd-bf57-05f4d63fa89f` (`SundayServiceCapacityAdmin.SpecialServiceCategoryGuid`).
  Se crea sola la primera vez que se usa (`GetOrCreateSpecialCategory`). **No mover** sus horarios a
  otra categoría: el escáner los reconoce por ella.
- **`CreateSpecialService(campusId, date, time, name, capacity)`** crea, en una transacción, un
  Schedule de **una sola fecha** (iCal sin `RRULE`, `DTSTART` sin zona horaria, `DTEND` = +90 min) en
  esa categoría y su slot activo. Nombre = `<nombre> H:mm h` (por omisión «Servicio especial»). La hora
  va en el nombre porque la app de reservas ordena los horarios por la hora que encuentra en el
  nombre (`parseTimeFromScheduleName` en `SundayServiceRegistration.obs`); por eso se rechaza un nombre
  que ya traiga una hora.
  Validaciones: sede válida, fecha y hora, capacidad 1–100 000, nombre ≤ 50 con la hora, no en el
  pasado (inicio + 80 min > ahora), ≤ 400 días.
- **Choques de horario:** dos slots **activos** del mismo día cuyas horas de inicio estén a menos de
  **95 min** (15 de apertura + 80 de cierre de la puerta) solapan las ventanas del escáner y hacen que
  rechace reservas válidas del otro (`other_schedule`). Se valida solo cuando participa un especial:
  - `CreateSpecialService` rechaza (resultCode 0 con mensaje) si choca con cualquier slot activo.
  - `UpdateSlot` no reactiva un slot que choque (especial contra cualquiera, normal contra especial).
- **Plantilla (`Generate`):** en un día con un servicio especial **activo** no crea ni reactiva slots
  normales (ni por «Sobrescribir capacidad», que también pone `IsActive = 1`); los cuenta en
  `skippedSpecialDay` con una advertencia por fecha. Ajustar la capacidad de un slot normal ya activo
  sí se hace. «Desactivar horarios fuera de la plantilla» nunca desactiva un especial.
- **`GetSlots`:** cada slot trae `isSpecial` y `timeText` (HH:mm del `DTSTART`). `SlotListRow` ganó
  `IsSpecial` e `ICalendarContent`; `SlotRow` no se tocó (ver la advertencia de la sección del
  2026-09-06).
- **`GetUpcomingSpecialServices(campusId)`:** los especiales de la sede desde hoy (activos e
  inactivos, máx. 100) para la lista «Próximos servicios especiales».
- **Escáner (`ReservationScanner`):** `BuildScheduleFilter` = `slot.ScheduleId IN (<atributo>) OR
  sch.CategoryId = categoría especial`, en el slot activo y en el «Próximo». Sigue exigiendo que el
  atributo tenga al menos un Id (si está vacío, el bloque sigue mostrando el error de configuración).
- **Sin cambios:** `SundayServiceRegistration` (C# y `.obs`), los SPs y el esquema. La app muestra el
  especial en su ventana normal (próximos 7 días) y el correo de confirmación usa el nombre del
  Schedule. Para quitar un especial: Desactivar (solo sin reservas ni holds); el Schedule queda en Rock.

### Verificación (2026-11-20)

- Local 18.1: worktree `Rock18Reservas-wt`, sitio `localhost:6231`, BD `Rock18Reservas` (import del
  bacpac de prod del 19-nov, aislada con `dev-isolation\aislar_dev_Rock18Reservas.sql`: segunda
  corrida todo 0, 0 jobs).
- Build: `Rock.Blocks` 0 errores, sin advertencias en QREVENT; `npm run build` con el tsconfig de
  QREVENT sin errores; bundle `SundayServiceCapacityAdmin.obs.js` nuevo (102 141 B).
- Prueba manual (Fredy): crear «Prueba 13:44 h» con capacidad 400 → aparece en «Lo que ya hay» y en la
  lista con la etiqueta Especial → reserva en la 860 → el escáner 863 abre «Prueba 13:44 h · 13:44» →
  escaneo → «¡Bienvenido!» en la app → Métricas lo cuenta. En BD: categoría 424 (EntityType 54 =
  Schedule), Schedule 62 con `EffectiveStartDate/EndDate` = 2026-11-20, slot 557 (400, ReservedCount 1),
  reserva `Status = 3`. `ExceptionLog`: solo el ruido de arranque conocido y el correo de confirmación
  que no sale (SMTP aislado en `localhost:25`).
- **Contra la 19 (sin tocar la carpeta de la 19):** worktree temporal de `Produccion_RockRMS_VidaReal_v19.8.1`
  (`7fbc965239`) con los artefactos de compilación copiados; `git apply --check` limpio; `Rock.Blocks`
  compila **0 errores** contra `Rock.dll` 19.8.1 sin advertencias en QREVENT; tipos del `.obs` sin
  errores contra el framework de la 19; en `Rock19Test` existen todas las columnas usadas (`Category`,
  `Schedule`) y `Rock.Model.Schedule` también es EntityType 54. El worktree temporal se borró.

### Despliegue (cuando se apruebe)

- **Artefactos:** `Rock.Blocks.dll` + `RockWeb/Obsidian/Blocks/QREVENT/SundayServiceCapacityAdmin.obs.js`
  **juntos** (el bundle nuevo llama a acciones que el DLL viejo no tiene). Sin SQL, sin migraciones:
  la categoría se crea sola al primer uso. `ReservationScanner.obs.js` y `SundayServiceRegistration.obs.js`
  no cambian.
- `Rock.Blocks.dll` lleva **todos** los módulos de `Rock.Blocks` (Eventos, QR, Dar, …): compilarlo desde
  `hotfix-18.1` + esta rama, nunca desde otro árbol. Comparar antes con `Get-FileHash` el `Rock.dll` de
  prod con el del build (trampa 8 de `CLAUDE.md`).
- Copiar la DLL reinicia el sitio (primera carga 2+ min): hacerlo fuera de horario de reservas.
- Smoke test en prod: crear un especial de prueba para hoy, ver que aparece en la app, desactivarlo
  (sin reservas) y confirmar que desaparece.
- **Llevar a la 19:** cherry-pick del commit de esta rama sobre `Produccion_RockRMS_VidaReal_v19.8.1` (se aplica
  limpio), recompilar y probar en 6229. Pendiente de aprobación.

## Ajustes por cupo: horario de la puerta, visibilidad en la app y validación por reserva (2026-11-20 / 2026-11-23)

Rama `reservas-servicios-especiales`. **No desplegado.** Pedido de Fredy: configurar desde la pantalla a qué
hora abre y cierra la puerta de cada servicio (Nochebuena, un servicio largo), decidir si un horario
aparece en la página de reservas, y que el escáner reconozca el servicio de cada reserva.

### Datos

Script `Dev Tools/Sql/QREVENT_SundayService_SlotSettings.sql` (idempotente; trae cómo revertir). Agrega a
`SundayServiceSlot`:

| Columna | NULL = | Uso |
|---|---|---|
| `CheckInOpensMinutesBefore` INT (CHECK 0–240) | 15 | Minutos antes del inicio en que la puerta empieza a aceptar QR del cupo |
| `CheckInClosesMinutesAfter` INT (CHECK 0–720) | 80 | Minutos después del inicio en que cierran la puerta **y** la reserva |
| `ShowInApp` BIT | visible | 0 = no aparece en la app ni se puede reservar; las reservas existentes valen en la puerta |

NULL en las tres = comportamiento de siempre. Un valor igual al de omisión se guarda como NULL.
**El DLL funciona con y sin las columnas:** `SundayServiceCapacityAdmin.SlotSettingsColumnsExist` las detecta
(un «sí» se recuerda; un «no» se vuelve a consultar cada minuto) y, sin ellas, las expresiones
`DoorOpensSqlExpression` / `DoorClosesSqlExpression` / `ShowInAppSqlExpression` devuelven 15 / 80 / 1 y la
pantalla avisa que falta el script. Valores de omisión y rangos de pantalla (0–180 apertura, 15–360 cierre)
en `SundayServiceCapacityAdmin` (`DefaultDoorOpensMinutesBefore`, `DefaultDoorClosesMinutesAfter`, …).

### Escáner (`ReservationScanner`)

- **Cada QR se valida contra la ventana de SU propio cupo** (`ResolveReservationSlot`): antes había un único
  cupo «activo» y `sp_SundayServiceCheckIn` rechazaba (`-2`) las reservas de cualquier otro, así que dos
  ventanas cruzadas rechazaban en la puerta a gente con reserva válida. El SP no cambió: se le pasa el cupo de
  la propia reserva, ya validado; si cambiara entre la lectura y el SP, devuelve `-2` y se rechaza como antes.
- Mensajes (`other_schedule`, ámbar): «Esta reserva es del servicio de las 18:00. La puerta abre a las 17:45.»,
  «El ingreso para el servicio de las 13:00 cerró a las 14:20.», «Esta reserva no es para hoy.», «Esta reserva
  es de otro horario.» (otra sede, horario no recibido o cupo desactivado). Llegar temprano o tarde con una
  reserva real **no cuenta** para el throttle de intentos inválidos.
- El encabezado nombra todos los servicios con la puerta abierta («A + B») y el «Próximo» es el que **abre
  primero la puerta**. La visibilidad en la app **no** afecta a la puerta (a propósito).
- Sin cambios en el `.obs` del escáner.

### App de reservas (`SundayServiceRegistration`)

- El corte de reserva de cada cupo es su cierre de puerta (`CheckInClosesMinutesAfter`), en los cuatro
  puntos: lista de la semana, «mi reserva activa», `HoldUpsert` (ahora busca el cupo por sede + fecha +
  horario) y `ConfirmReservation` (vía el hold).
- Cupo oculto (`ShowInApp = 0`): no se lista y `HoldUpsert` / `ConfirmReservation` lo tratan como cerrado
  (`-4`). «Mi reserva activa» **no** se filtra: quien ya reservó sigue viendo su QR.
- Sin cambios en el `.obs` ni en los SPs.

### Configuración (`SundayServiceCapacityAdmin`)

- `GetSlots` / `GetUpcomingSpecialServices` devuelven `doorOpensMinutes`, `doorClosesMinutes`, `doorIsCustom`,
  `showInApp`. `UpdateSlot` acepta `doorOpensMinutes`, `doorClosesMinutes`, `resetDoorToDefault`, `showInApp`.
  `CreateSpecialService` acepta `doorOpensMinutes`, `doorClosesMinutes`, `showInApp`.
- `Generate`: cada horario de la plantilla trae `showInApp`; los cupos que **crea** quedan ocultos si se desmarcó.
  No toca la visibilidad de las fechas que ya existían (eso lo hace `SetScheduleVisibility`).
- `SetScheduleVisibility(campusId, scheduleId, startDate, endDate, showInApp)` (2026-11-23): la casilla «Visible
  en la app» de la plantilla se aplica **al instante** a todas las fechas del horario en el rango, de hoy en
  adelante (las pasadas no se tocan). Pedido de Fredy: «solo con un check que ya no salga disponible para
  reservar».
- Se **quitó** el bloqueo por «choque» de horarios al crear y al reactivar (ya no hace falta).
- `InitBag` lleva `doorColumnReady` y los valores/rangos para que la pantalla no los tenga fijos.

### Regresión encontrada y corregida en la prueba (2026-11-23)

El primer formulario guiado listaba también los servicios **ya desactivados** del día con «Se mantiene / No
habrá»; marcar «Se mantiene» en uno desactivado lo **reactivaba** (pasó con Mega Sport Camp del 23 y 24-nov en
`Rock18Reservas`; se devolvieron a desactivados). Ahora el paso 5 solo pregunta por los **activos** («Sí habrá /
No habrá»), los desactivados se muestran como información y el formulario **solo puede desactivar**.

### Verificación (2026-11-23)

- Build 18.1: `Rock.Blocks` 0 errores; `npm run build` con el tsconfig de QREVENT sin errores.
- Script en `Rock18Reservas`: 3 columnas + 2 CHECK; segunda corrida sin cambios.
- Prueba de Fredy en 6231: especiales «Prueba tarde 18:00» (puerta 17:30), «Prueba mañana 10:30» (24-nov,
  10:00–13:00), «Prueba ahora 10:00» (puerta desde 8:30); reserva, cambio de horario (la anterior quedó
  `Status 2`), check-in 09:53 (`Status 3`), «Oculto en la app» visible en la lista. `ExceptionLog`: solo el
  correo de confirmación que no sale (SMTP aislado).
- **Contra la 19.8.1** (worktree temporal, carpeta de la 19 intacta): `git apply` limpio, `Rock.Blocks` 0
  errores sin advertencias en QREVENT, tipos del `.obs` sin errores.

### Despliegue (cuando se apruebe; nada de esto está en producción)

1. `QREVENT_SundayService_SlotSettings.sql` en la BD (segundos, fuera de horario de reservas).
2. `Rock.Blocks.dll` + `RockWeb/Obsidian/Blocks/QREVENT/SundayServiceCapacityAdmin.obs.js` juntos (reinicia el
   sitio). Si el DLL sube antes que el SQL, todo funciona con 15/80/visible y la pantalla avisa.
3. Smoke test: crear un especial de prueba oculto, verlo en «Programados», confirmar que no sale en la app,
   desactivarlo.

---

## 2026-12-02 — Servicios especiales: reserva propia y fecha de aparición en la app

Pedidos de Fredy Ramirez (2026-12-02):
1. Los especiales (Navidad) deben poder aparecer en la app desde una fecha elegida, no solo 6 días antes; los
   normales siguen con la ventana de 7 días.
2. La reserva del domingo normal se mantiene y además se puede reservar un especial: **una reserva activa normal + una
   por cada fecha especial** (decisión del 2-dic). Cambiar de hora dentro del mismo grupo reemplaza.

**BD** (`Dev Tools/Sql/QREVENT_SundayService_ReservasEspeciales.sql`, idempotente; sin él el DLL funciona como antes):
- `SundayServiceSlot.AppVisibleFromDate` (DATE NULL): «Aparece en la app desde». NULL = ventana normal.
- `SundayServiceReservation.SpecialDate` (DATE NULL): fecha del especial; NULL = normal. Backfill de las reservas
  que ya existían en especiales.
- Índice único `UX_SundayServiceReservation_ActivePersonAliasGroup (PersonAliasId, SpecialDate) WHERE Status = 1`
  reemplaza a `UX_..._ActivePersonAlias`. Los NULL cuentan como iguales: una sola normal activa.
- `sp_SundayServiceReservationConfirm`: paso 2b calcula el grupo del cupo destino; el paso 6 solo cancela las activas
  del mismo grupo; el INSERT guarda `SpecialDate`. El resto es idéntico a la versión de `PersonAlias_Step1.sql`.

**`SundayServiceCapacityAdmin`:**
- `SchemaCheck` generaliza la detección de columnas (antes solo `SlotSettingsColumnsExist`, con su propio lock);
  `SpecialReservationsColumnsExist` detecta el script nuevo.
- Una regla para la app: `OfferedInAppSqlCondition` = visible y `COALESCE( AppVisibleFromDate, OccurrenceDate − 6 )
  <= hoy`. `DefaultAppWindowDays = 7` reemplaza a `DefaultWeekDaysWindow` del registro y al `7` fijo del `InitBag`.
- `IsSpecialSqlExpression`: la misma regla de «especial» que el SP, compartida con el registro.
- `GetSlots` / `GetUpcomingSpecialServices` devuelven `occurrenceDate`, `visibleFrom`, `defaultVisibleFrom`; mapeo en
  `ToSlotBag<T>` (antes duplicado). `UpdateSlot` acepta `visibleFrom` (null = no cambia, "" = como siempre) solo en
  especiales; `CreateSpecialService` también. Validación: a más tardar el día del servicio y no más de
  `MaxSpecialServiceDaysAhead` (400) días antes; igual a la fecha de omisión = NULL. `InitBag.specialReservationsReady`.

**`SundayServiceRegistration`:**
- `GetActiveReservationsInternal` devuelve **todas** las activas no cerradas, con `isSpecial`, ordenadas por fecha.
- `GetReservationState` (arranque y `GetActiveReservation`): reservas + `canReserveAnother` (hay un cupo ofrecido,
  abierto y con lugar en un grupo donde no tiene reserva) + `separateSpecialReservations` (script corrido).
- `GetWeekSlotsRows` trae `IsSpecial` y acepta sede null (para `canReserveAnother`). La lista de sedes y las
  revalidaciones al apartar y confirmar usan la misma regla de ventana (nadie aparta antes de la fecha de aparición).
- `SubscribeToReservation`: canales de **todas** las reservas activas de hoy (antes TOP 1).

**Primera versión descartada el mismo día:** la fecha de aparición se guardó primero como atributo de Rock en el
Schedule, para no tocar la BD. Al decidirse que la regla de reservas sí exige script, se pasó a la columna del cupo:
quedó sin la creación del atributo en tiempo de ejecución, su caché, la transacción ni la concurrencia (la revisión
independiente había encontrado riesgos justamente ahí; ver `GUIA_PROXIMO_UPGRADE.md`, lección 43).

### Verificación (2026-12-02, rama `Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0`, 6229 + `Rock19Test`)

- Script corrido dos veces: la segunda no cambia nada (1, 1, 1, 0, 1).
- `Rock.Blocks` 0 errores sin advertencias en QREVENT; `vue-tsc` de QREVENT sin errores; bundles regenerados.
- App (860), como usuario: sin reservas lista todo; reserva domingo 9:00 → «Reservar otro servicio» lista solo los
  especiales → reserva Navidad 13:00 → «Tus reservas» con selector; «Cambiar horario» en Navidad lista solo el 24-dic y
  avisa «reemplaza la de … 13:00»; al confirmar 17:00 la de 13:00 queda Status 2 y **la del domingo sigue activa**;
  «Cambiar horario» en el domingo lista solo normales; cancelar Navidad deja el domingo. Contadores de cupo correctos.
- BD: insertar a mano una segunda normal activa → rechazada por el índice; una especial junto a la normal → aceptada
  (transacción revertida).
- Peticiones a mano: apartar un especial antes de su fecha → `-4`; un normal fuera de la ventana → `-4`; `UpdateSlot`
  con fecha en un normal, posterior al servicio, mal formada o 400+ días antes → 400.
- `ExceptionLog`: solo los correos de confirmación que no salen (SMTP aislado). Datos de prueba cancelados o
  desactivados (solo BD local).
- Compatibilidad: las APIs de Rock que usa el módulo son las mismas en 19.8.1, 19.9.0, `upstream/hotfix-19.10` y
  `upstream/develop` (2026-12-02). El cambio solo toca archivos propios.

### Revisión independiente (2026-12-02) y correcciones

Un segundo agente revisó el cambio completo sin conocer las conclusiones propias. Cada hallazgo se verificó en el
código o en la BD antes de aceptarlo:

| # | Hallazgo | Qué se hizo |
|---|---|---|
| 1 | **Importante.** Con el selector de reservas la tarjeta ya no se desmonta; el traductor congela los textos que tradujo (trampa 4) y podía mostrar el horario de una reserva junto al QR de otra | `:key="activeReservation.reservationId"` en la tarjeta: se vuelve a montar al cambiar. Probado: cada pestaña muestra su horario y su QR |
| 2 | Si fallaba el lote del índice, el lote siguiente instalaba igual el SP nuevo (sqlcmd sin `-b` e `Invoke-SqlDesdeWeb` siguen) | Lote «candado» antes del SP con `SET NOEXEC ON`; `-b` en la línea de comando del encabezado |
| 3 | Volver a correr `PersonAlias_Step1`, `Hardening` o `StoredProcedures_DB` reinstala el SP viejo | Aviso en el encabezado del script y en `Dev Tools/Sql/CHANGES.md` |
| 4 | El C# decidía el grupo de una reserva por la categoría actual del horario; el SP, por `SpecialDate` guardado | Con el script, `isSpecial` de una reserva sale de `r.SpecialDate IS NOT NULL` |
| 5 | «Reservar otro servicio nunca reemplaza» solo lo garantizaba la pantalla (dos dispositivos, lista vieja) | `ConfirmReservation`: con `esReemplazo = false`, si el cupo del hold es del grupo de una reserva vigente → `-3` (`HoldReplacesActiveReservation`, misma regla `ReplaceGroupKey` que la pantalla). Probado: `-3`; como reemplazo → `1` |
| 6 | La reversa recreaba el índice viejo, que falla con las reservas pasadas en Status 1 | Reversa nueva **sin tocar datos**: volver a DLL y bundles anteriores y al SP viejo; columnas e índice nuevo se quedan. (Una primera corrección proponía cerrar las reservas pasadas: se descartó porque cambiaría los «No vinieron» de las métricas) |
| 7 | En «Reservar otro servicio» una sede sin otros servicios decía «No hay horarios esta semana» | Mensaje propio: «Esta sede no tiene otros servicios para reservar». El costo de `GetReservationState` se aceptó (tablas chicas) |
| — | Preexistentes, sin cambio: posible deadlock si una persona confirma dos veces a la vez en el mismo grupo cruzando cupos (`-99`, reintentar); el `-5` tras el check-in también frena reservar otro servicio durante la bienvenida | Anotados |

Re-verificación: script con el candado corrido de nuevo (sin cambios); `Rock.Blocks`, `vue-tsc` y bundles sin errores;
reservas por las acciones del bloque: especial nueva `1`, normal nueva `1`, misma fecha especial sin marcar reemplazo
`-3`, como reemplazo `1` (la del domingo sigue); pestañas con horario y QR correctos; datos de prueba limpios.

### Pendiente

- **Despliegue** (con aprobación): 1) el SQL (fuera de horario de reservas), 2) `Rock.Blocks.dll` + los dos bundles
  (`SundayServiceCapacityAdmin.obs.js`, `SundayServiceRegistration.obs.js`) juntos.

## 2026-12-03 — Pruebas automáticas y reversa parcial de las reservas especiales

- `SpecialReservationsSchema` (`SchemaCheck`) exige además que `sp_SundayServiceReservationConfirm` sea el nuevo
  (`@SpecialDate` en su definición). Con las columnas pero el SP viejo (alguien volvió a correr Step1, Hardening o
  StoredProcedures_DB, o se aplicó la reversa parcial) el DLL vuelve solo a una reserva por persona en vez de ofrecer
  «Reservar otro servicio» con un SP que cancelaría la del domingo. Hallazgo del agente de pruebas. `SchemaCheck` acepta
  una condición extra.
- `TryParseVisibleFrom`: solo espacios = vacío («como siempre»).
- Pruebas: integración SQL `Dev Tools/Sql/Tests/QREVENT_ReservasEspeciales_Pruebas.sql` (43/43), unitarias
  `Rock.Tests.VidaReal` (47/47 sobre el DLL anterior; repetir tras el próximo build, que incluye estos dos cambios) y
  humo `Dev Tools/Upgrade/19.9.0_humo*.`.
- Reversa parcial sin pérdida de datos: `Dev Tools/Sql/QREVENT_SundayService_ReservasEspeciales_REVERSA.sql` (ensayada).
  Plan completo: `docs/HANDOFF/upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md`.

## 2026-12-03 — Plantilla de horarios guardada por sede (editor) y un solo día por horario

Contraparte de pantalla: `Rock.JavaScript.Obsidian.Blocks/src/QREVENT/CHANGES.md`, sección del 2026-12-03. Para quien
configura: `docs/qrevent/MANUAL_RESERVAS_DOMINGOS.md` §3.1 y §4.10. **Sin cambios de base de datos** (ni tablas, ni
columnas, ni SP, ni scripts): no hay nada que correr.

**Problema.** La plantilla de «Configuración de Domingos» salía del atributo `Allowed Schedule Ids` del bloque: una
sola lista para todas las sedes, que solo TI podía cambiar, y la capacidad se adivinaba del cupo más reciente. Además
`Generate` creaba cupos en **todos** los días (BYDAY) del horario: «Domingo 7:00 h», que en la copia local de prueba tiene los siete días
(modificado el 2026-11-20; falta revisar cómo está en prod), habría creado cupos de lunes a sábado.

**`SundayServiceTemplateStore.cs` (nuevo, estático y público para que lo reutilice un job).**
- Guarda la plantilla en el System Setting `com.vidareal.QREVENT.SundayServiceTemplate` (Guid fijo
  `041f8116-8136-4178-8c88-95ab73abf38b`), un JSON con todas las sedes:
  `{ "version":1, "campuses": { "<CampusId>": { "items":[ { "scheduleId", "dayOfWeek", "capacity", "showInApp" } ],
  "modifiedDateTime", "modifiedByPersonAliasId" } } }`.
- `Parse`: tolerante. JSON ilegible = sin plantillas; descarta sede u horario sin Id positivo, día fuera de 0–6,
  capacidad fuera de 0–100000, horario repetido y sedes que quedan sin horarios (esas vuelven a la lista del bloque).
- `GetCampus` / `GetScheduleIds( campusId )`: lectura desde la caché de System Settings.
- `UnionScheduleIds`: une dos listas sin repetir y solo con enteros positivos.
- `Save( campusId, expectedStamp, personAliasId, buildItems )`: un guardado a la vez (`lock` del proceso; el sitio corre
  en un solo servidor) y solo si el sello (`modifiedDateTime` de la sede) es el que leyó quien guarda; si no, devuelve
  `null` y no escribe. `buildItems` se llama dentro del lock y solo si el sello coincide.

**`SundayServiceCapacityAdmin.cs`.**
- `GetTemplateItems( campusId, out saved )` es el **único** punto que dice qué horarios son de la plantilla de una
  sede: la guardada o, si la sede nunca guardó, el atributo `Allowed Schedule Ids` (respaldo). Lo usan `GetTemplate`,
  `SaveTemplate`, `Generate`, `SetScheduleVisibility` y `GetWeeklyMetrics` (orden de los horarios).
- `ResolveTemplateDay`: el único día en que la plantilla crea un horario = el guardado en la plantilla o, sin él, el
  **primer** BYDAY del horario en Rock. `Generate` ya no recorre todos los BYDAY; sin día, omite el horario con aviso.
- Acción nueva `GetTemplate( campusId )` → `TemplateBag`: `isSaved`, `stamp`, `rows` (nombre, día, hora, capacidad,
  `showInApp`, `warning` si en Rock el horario tiene varios días, otro día o ninguno) y `availableSchedules` (activos
  de «Service Times», semanales con día y hora; los especiales viven en otra categoría). Sin plantilla guardada la
  capacidad sale del cupo más reciente (consulta que antes hacía `GetSlots`).
- Acción nueva `SaveTemplate( campusId, stamp, items )`. Valida sede activa, 1–30 horarios, día 0–6, capacidad
  0–100000, hora `HH:mm` en los nuevos y sin repetidos (`ValidateTemplateItems`); que cada horario exista, no sea un
  servicio especial, que uno que entra a la plantilla sea de los que la pantalla ofrece y que el día enviado sea el
  que resuelve el servidor (no lo elige la pantalla). Un ítem con `scheduleId` 0 pide un horario nuevo: se
  **reutiliza** el activo de «Service Times» de ese mismo día y hora o se **crea** uno («Domingo 9:30 h»,
  `RRULE:FREQ=WEEKLY;BYDAY=SU`, 90 min, sin datos de check-in). Sello distinto → HTTP 409 con «Otra persona guardó…».
- **Nunca** modifica ni borra un `Schedule` existente y **nunca** borra cupos ni reservas: quitar un horario de la
  plantilla solo hace que «Aplicar plantilla» deje de crearle fechas.
- `SetScheduleVisibility` ahora rechaza un horario que no esté en la plantilla de la sede (antes no lo revisaba).
- `GetSlots` ya no devuelve `templateCapacities`; `InitBag` ya no trae `schedules` ni `configError` (un atributo vacío
  ya no bloquea la página: la sede aparece sin horarios y se le agregan con «Editar plantilla»).
- Limpieza: `BuildSingleDateICal` → `BuildICal( …, rrule = null )` (lo usan los especiales y los horarios nuevos);
  `IcalDayToDayOfWeek` → `ICalDayTokens` + `GetICalDays`; `TryParseTime` compartido con `CreateSpecialService`.

**`ReservationScanner.cs`.** `GetAllowedScheduleIds( campusId )` = atributo `Allowed Schedule Ids` del escáner **más**
los horarios de la plantilla guardada de su sede (`UnionScheduleIds`). Un horario agregado desde la pantalla ya no
obliga a editar el bloque del escáner. Sin plantilla guardada, igual que antes. `SundayServiceRegistration` (la app)
no filtra por lista de horarios: no cambió.

**Decisiones y límites.**
- El System Setting se escribe por otra conexión (`SystemSettings.SetValue`), así que no entra en la transacción de
  los horarios nuevos: primero se crean los horarios (todos o ninguno) y después se escribe la plantilla, dentro del
  mismo lock. Si lo segundo fallara, los horarios quedan creados y el siguiente «Guardar» los reutiliza por día y hora.
- El `lock` es del proceso: con más de un servidor web haría falta otro mecanismo (hoy hay uno).
- El día guardado manda aunque después alguien cambie los días del horario en Rock; la fila lo avisa.
- Las filas van de lunes a domingo (como Métricas), ya no en el orden de `DayOfWeek`.
- Un horario inactivo no se reactiva ni se reutiliza: se crea uno nuevo (puede quedar un nombre repetido en Rock).
- Pendiente (fase siguiente): job que genere solo las fechas de las próximas semanas leyendo este mismo almacén.

**Pruebas.** `Rock.Tests.VidaReal/Blocks/QREVENT/SundayServiceTemplateTests.cs` (lectura tolerante, unión de horarios
del escáner, un solo día, nombre e iCal del horario nuevo, validación). Sin BD. Comandos en el `.csproj` del proyecto;
necesita un `Rock.Blocks.dll` con este cambio en `RockWeb\Bin`.

**Despliegue.** `Rock.Blocks.dll` y `SundayServiceCapacityAdmin.obs.js` van **juntos** (la pantalla anterior espera
`schedules` en la configuración inicial y la nueva llama a `GetTemplate`). Nada cambia para una sede hasta que alguien
pulsa «Guardar plantilla».

## 2026-12-03 (b) — Plantilla de horarios: pantalla más clara (textos, capacidad mínima 1, sin visibilidad en la plantilla)

Contraparte de pantalla: `Rock.JavaScript.Obsidian.Blocks/src/QREVENT/CHANGES.md`, sección 2026-12-03 (b). Ajustes de
claridad sobre el editor de la sección anterior. **No cambia cómo se generan los cupos, las reservas, la puerta ni el
check-in**: `Generate`, `SetScheduleVisibility`, `ReservationScanner` y los SP quedan igual. Sin cambios de base de datos.

**`SundayServiceCapacityAdmin.cs`.**
- `BuildDayWarning`, textos nuevos (la pantalla los muestra como nota, solo al editar):
  «En Rock este horario también tiene otros días; aquí solo se usa el {día}.», «En Rock este horario ya no es de {día};
  aquí se sigue usando el {día}.» y «Este horario no tiene día en Rock: quítalo de la plantilla.». Además ahora
  distingue el caso «varios días en Rock y ninguno es el de la plantilla»: antes decía «tiene varios días», ahora dice
  «ya no es de {día}» (solo cambia el texto; el día que se usa es el mismo).
- `ValidateTemplateItems`: la capacidad mínima al **guardar la plantilla** pasa de 0 a **1** («Pon cuántos lugares tiene
  cada horario (mínimo 1). Para no ofrecer un horario, quítalo.»); el tope (100000) tiene su propio mensaje.
  `SundayServiceTemplateStore.Parse` sigue aceptando 0 (un JSON ya guardado con 0 se lee igual) y `Generate` sigue
  aceptando capacidad 0 o más, como antes.
- **La plantilla ya no guarda visibilidad.** `SaveTemplateItemBag` y `TemplateRowBag` pierden `showInApp`; `SaveTemplate`
  guarda cada ítem con `showInApp = true`. La visibilidad vuelve a manejarse solo con la casilla «Visible en la app»
  del modo normal (`SetScheduleVisibility`, al instante), como antes del 2026-12-03. Un cliente que todavía mande
  `showInApp` no rompe nada: el campo se ignora. `TemplateItem.showInApp` sigue en el JSON por compatibilidad, pero
  nadie lo lee.
- Mensajes sin términos técnicos: el aviso de `Generate` para un horario sin día ya no nombra «BYDAY» (ahora: «no tiene
  día en Rock; se omitió.»); el rechazo de un horario que ya no se puede agregar ya no nombra «Service Times» y dice
  qué hacer («Pulsa «Cancelar» y vuelve a abrir la plantilla.»). El de la categoría faltante agrega «Avisa a TI.».
- La lógica de `SaveTemplate` para reutilizar o crear un horario (día + hora) **no cambió**: la pantalla ahora manda el
  `scheduleId` del horario que ya existe o, si no hay, pide uno nuevo por ese mismo camino.

**`SundayServiceTemplateStore.cs`.** Solo el comentario de `TemplateItem.showInApp` (sin uso; se conserva por el JSON).

**Pruebas.** `SundayServiceTemplateTests.cs`: textos de `BuildDayWarning` (y el caso «varios días sin el de la
plantilla»), capacidad 0 y -1 rechazadas con el mensaje nuevo, tope con su mensaje, `SaveTemplateItemBag` sin
`showInApp`. 107 pruebas en el proyecto: 107/107 correctas desde el repo contra el `Rock.Blocks.dll` nuevo de
`RockWeb\Bin` (`SpecialServiceCategoryGuid_EsElDelScriptDeReservas` se omite sola si el DLL de pruebas corre fuera del
repo, porque no encuentra el `.sql`).

**Prueba en el sitio local (2026-12-03, Claude, BD `Rock19Test`, sede 2).** Sin línea «día · hora» repetida; la nota de
capacidad aparece al cambiarla en el modo normal y se va al regresarla; «Editar plantilla» parte de la capacidad de la
plantilla (900) aunque en pantalla se haya tecleado otra; sin casillas de visibilidad al editar; «Guardar plantilla»
apagado con «Sin cambios»; «Agregar» con domingo 9:00 (ya en la plantilla: error y botón apagado), 16:00 («Se usará el
horario «Domingo 16:00 h»») y 9:30 («Se creará…»); la fila nueva entra con 900; capacidad 0 apaga «Guardar» con el
mensaje nuevo; «Cancelar» con cambios pide confirmación y «Cancelar» del diálogo sigue editando; guardado real con
16:00 a 500 → «Plantilla guardada.». Por la API: `SaveTemplate` con capacidad 0 → 400 con el mensaje nuevo; con
`showInApp:false` en todos → 200 y el JSON guardado queda con `showInApp:true`; el mismo sello otra vez → 409. La
plantilla de la sede 2 quedó como estaba (6 horarios, 900).

**Despliegue.** `Rock.Blocks.dll` y `SundayServiceCapacityAdmin.obs.js` juntos, como la sección anterior.

## 2026-12-03 (d) — Job «Reservas: crear cupos de las próximas semanas» (`SundayServiceSlotAutoGenerateJob`)

Fase 2 de la plantilla guardada (el pendiente anotado en la sección del 2026-12-03). Para quien configura:
`docs/qrevent/MANUAL_RESERVAS_DOMINGOS.md` §4.11. Pasos de producción: `docs/HANDOFF/upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md`,
paso F3b. **Sin cambios de base de datos** (ni tablas, ni columnas, ni SP, ni scripts) y **sin cambios de pantalla**: no
hay bundle nuevo. `Generate` y las demás acciones del bloque, la app de reservas, el escáner y el check-in **no cambian**.

**Qué hace.** Un `RockJob` nocturno que crea **solo los cupos que faltan** de las próximas N semanas (atributo «Semanas
adelante», por omisión 8, acotado a 1–26) según la plantilla guardada de cada sede. Comportamiento aprobado por Fredy:

1. **Sedes:** solo las que tienen plantilla guardada en `SundayServiceTemplateStore`. **Nunca** usa el respaldo del
   atributo `Allowed Schedule Ids` del bloque (es una sola lista para todas las sedes): una sede sin plantilla guardada
   no se toca. Una sede inactiva en Rock tampoco (sale en el resultado como «sede inactiva»).
2. **Rango:** de mañana (`RockDateTime.Today + 1`) a hoy + N×7 días, ambos inclusive.
3. **Por cada horario de la plantilla:** un solo día, con la misma regla que `Generate`
   (`ResolveTemplateDay( día de la plantilla, GetICalDays( iCal ) )` y `GetDaysInclusive`). Se **omite con aviso**: horario
   que ya no existe en Rock, horario **inactivo** en Rock, horario sin día y capacidad menor que 1 en la plantilla.
4. **Solo INSERT** de la (sede, fecha, horario) que no exista en `dbo.SundayServiceSlot`, esté activa o inactiva.
   Nunca cambia la capacidad de un cupo que existe, nunca reactiva (un cupo desactivado a mano se queda así) y nunca
   desactiva ni borra. El archivo no tiene ninguna sentencia de cambio o borrado (lo vigila una prueba).
5. **Días con un servicio especial activo:** no crea horarios normales ese día (misma detección que `Generate`:
   `LoadSlotTimes` + `IsSpecial && IsActive`). No es un aviso: el resultado lo dice en la línea de la sede.
6. **Valores del cupo nuevo**, iguales a los de `Generate`: capacidad de la plantilla, `ReservedCount` y `HoldCount` 0,
   `IsActive` 1, fechas con `GETDATE()`; puerta (`CheckInOpensMinutesBefore` / `CheckInClosesMinutesAfter`) y
   `AppVisibleFromDate` en NULL (valores de omisión). **`ShowInApp`:** se copia de la fecha más reciente que ya exista de
   ese (sede, horario), activa o no: si está oculta (`ShowInApp = 0`) el cupo nace oculto; si no, o si el horario no
   tiene ninguna fecha, queda en NULL (visible). Solo si existen las columnas (`SlotSettingsColumnsExist`).
7. **Una transacción por sede.** Si una sede falla se deshace completa, se registra (`ExceptionLog`) y se sigue con las
   demás.
8. **Resultado** (`Result` / «Last Status Message»): una línea por sede («Punto X: 48 cupos creados (del 04/12 al
   28/01).» o «Punto X: sin cambios, 0 cupos creados (…).»), después «Avisos:» y «Errores:». Sin plantillas guardadas:
   «Ninguna sede tiene plantilla guardada: no se creó nada.». Con errores el job termina con excepción (estado
   «Exception»; el mensaje es el resumen completo); solo con avisos lanza `RockJobWarningException` (estado «Warning»;
   Rock muestra `Result`). Los mensajes solo nombran sedes, horarios y fechas: ningún dato de personas.

**Archivos.**
- `SundayServiceSlotAutoGenerateJob.cs` (nuevo, namespace `Rock.Blocks.QREVENT`). `Execute` lee las plantillas y, por
  sede, `ProcessCampus` consulta (horarios de Rock, cupos existentes, días con especial), llama a la función pura
  `PlanMissingSlots` e inserta con `InsertSlotIfMissing`. Lógica pura y probada sin BD: `PlanMissingSlots`,
  `ClampWeeksAhead`, `GetDateRange`, `BuildCampusLine`, `BuildResult`.
- `SundayServiceCapacityAdmin.cs`: **solo visibilidad de miembros**, sin tocar ningún cuerpo: `ResolveTemplateDay`,
  `GetICalDays`, `GetDaysInclusive` y `LoadSlotTimes` pasan de `private static` a `internal static`, y la clase
  `SlotTimeRow` de `private` a `internal`, para que el job use exactamente las mismas reglas que la pantalla.

**Por qué en `Rock.Blocks.dll` y cómo lo ve Rock.** Vive junto al bloque para compartir sus reglas (un plugin tendría
que copiarlas). Rock lo encuentra igual: la lista de clases de «Trabajos programados»
(`ServiceJobService.GetJobTypeOptions`) y la carga del job (`ServiceJob.GetCompiledType`) usan
`Rock.Reflection.FindTypes( typeof( RockJob ) )`, que recorre todos los DLL de `Bin` que referencian a Rock (comprobado
con el DLL compilado: lo encuentra y lo resuelve por nombre). **En esa lista aparece como «Sunday Service Slot Auto
Generate Job (Plugin)»**: Rock arma ese texto con el nombre de la clase, no con `[DisplayName]`. El nombre del trabajo
(«Reservas: crear cupos de las próximas semanas») se escribe al crearlo.

**Decisiones y límites.**
- **Concurrencia con «Aplicar plantilla».** El INSERT lleva `WHERE NOT EXISTS (…)` y además está el índice único
  `UX_SundayServiceSlot_Unique (CampusId, OccurrenceDate, ScheduleId)`: no puede haber duplicados. Si aun así el índice
  rechaza una fila (otro proceso la creó en ese instante; errores 2601/2627), el job la cuenta como «ya existe» y sigue.
  No se usan `UPDLOCK`/`HOLDLOCK` a propósito, para no tomar bloqueos de rango sobre una tabla que usan la app y la
  puerta. Límite conocido: si el job inserta primero y un «Aplicar plantilla» del mismo instante intenta la misma fecha,
  quien recibe el error de llave duplicada es «Aplicar plantilla» (basta repetirlo); `Generate` no se tocó.
- **«Fecha más reciente»** para copiar la visibilidad = la mayor `OccurrenceDate` que exista de ese (sede, horario), sin
  importar si es pasada, futura, activa o inactiva. Si alguien ocultó solo la última fecha creada de un horario, las
  nuevas nacen ocultas: se corrige con «Visible en la app» de la plantilla.
- **Un día con servicio especial** no genera aviso ni estado «Warning» (es lo esperado y se repetiría cada noche
  durante semanas); los horarios omitidos de la plantilla sí, para que alguien la corrija.
- Una sede que ya no existe en Rock pero sigue en el JSON: aviso y se omite.
- El job no crea su `ServiceJob`: se crea a mano (inactivo, «Ejecutar ahora», revisar, activar). No hay migración.
- `[DisallowConcurrentExecution]` viene de `RockJob`: no corren dos a la vez.
- Lee las plantillas de la caché de System Settings, como el bloque (mismo proceso, un solo servidor web).
- Si se vuelve a un `Rock.Blocks.dll` anterior, el `ServiceJob` queda apuntando a una clase que no existe: desactivarlo
  o borrarlo antes.

**Pruebas.** `Rock.Tests.VidaReal/Blocks/QREVENT/SundayServiceSlotAutoGenerateJobTests.cs` (por reflexión, sin BD): la
clase es un `RockJob` con su atributo; rango de mañana a +N semanas inclusive y N acotado; plan con huecos (solo lo que
falta); lo que ya existe no se planea; idempotencia; día con especial; un solo día por horario; horario inexistente,
inactivo, sin día y capacidad 0 o negativa (aviso y nada); visibilidad copiada de la fecha más reciente; textos del
resultado; y una prueba sobre el fuente (un solo `INSERT`, ningún cambio ni borrado, sin el atributo del bloque), que se
omite sola fuera del repo. **153 pruebas en el proyecto** (107 + 46): 153/153 corriendo desde una carpeta dentro del
repo y 151 correctas + 2 omitidas desde una carpeta temporal, contra un `Rock.Blocks.dll` Release compilado a una
carpeta temporal (`-p:CopyToRockWeb=False`, sin tocar `RockWeb\Bin`).

**Comprobado además (2026-12-03, solo lectura sobre `Rock19Test`).** La consulta de cupos existentes corre; el INSERT
compila (`SET NOEXEC ON`: no se ejecutó); `PlanMissingSlots` con la plantilla, los horarios y los cupos reales de la sede
2 da, con 8 semanas, 0 cupos (ya existen hasta el 2027-03-07) y, con 26 semanas, 72 (6 horarios × 12 semanas, desde el
2027-03-13).

**De punta a punta (2026-12-03, Claude, sitio local + `Rock19Test`).** Con el DLL en `RockWeb\Bin` (153/153
unitarias), el trabajo aparece en «Trabajos programados» como «Sunday Service Slot Auto Generate Job (Plugin)» con su
atributo «Semanas adelante»; se creó **inactivo** y se corrió con «Run Now» (con 26 semanas, para tener huecos):
1. «Punto Ilumina Z.10: 72 cupos creados (del 04/12 al 03/06).» Solo la sede 2 (la 19, sin plantilla guardada, siguió
   con sus 34); cada horario en su día, capacidad 900, puerta y «Aparece en la app desde» en NULL. Estado Success.
2. Otra vez: «sin cambios, 0 cupos creados». Success.
3. Con un cupo de prueba desactivado, un domingo con servicio especial activo y sus normales borrados, el último 11:00
   oculto y dos cupos borrados: «2 cupos creados … Con servicio especial …: 16/05.». El 11:00 recreado nació oculto, el
   13:00 visible, el desactivado siguió desactivado y el domingo especial no se rellenó.
4. Con «Domingo 18:00 h» inactivo en Rock por un momento: estado **Warning** con «'Domingo 18:00 h' está inactivo en
   Rock; se omitió.» y nada creado.

Después se borraron los cupos de prueba (`Rock19Test` volvió a 560: 526 y 34), el horario volvió a activo y el trabajo
quedó en la BD local **inactivo** con 8 semanas. No se probó el estado «Exception» (no hay cómo provocarlo sin dañar
datos); es el mismo `try/catch` por sede.

**Despliegue.** Solo `Rock.Blocks.dll` (con los demás DLL del fork del mismo build). Después se crea el trabajo a mano:
`PLAN_ACTUALIZACION_19.9.0.md`, paso F3b. Mientras el trabajo no exista o esté inactivo, nada cambia.

## 2026-12-04 — Revisión P7: el escáner recibe los horarios de «Service Times» y textos dinámicos con `notranslate`

**Escáner (`ReservationScanner.cs`, `BuildScheduleFilter`).** Si se quita un horario de la plantilla, sus fechas ya
creadas siguen activas y la app las sigue ofreciendo (la pantalla lo dice: «Quitar no borra fechas ni reservas»), pero
la puerta solo recibía los horarios del atributo, los de la plantilla guardada y los especiales: a esas personas les
decía que el código no era de esta puerta. Ahora el filtro acepta también los horarios de la categoría de Rock «Service
Times» (`Rock.SystemGuid.Category.SCHEDULE_SERVICE_TIMES`), que es donde «Editar plantilla» crea los horarios nuevos.
Sigue siempre junto con `slot.CampusId = @CampusId`: solo cupos de la sede de la puerta. La GUID es la constante de Rock
(se concatena; no viene del usuario). Lo usan las tres consultas del escáner (cupo activo, próximo horario y la reserva
escaneada).

Comprobado en `Rock19Test` (2026-12-04): con la lista del bloque 1606 sin el 60, el filtro nuevo solo agrega el horario
60 «Mega Sport Camp» (96 cupos viejos, ninguno futuro: sin efecto). Ese horario sale de las listas de reservas en el paso
A7 del plan (es del check-in de VidAventura sin reserva). P3 153/153; P4 HTTP 14/14 y BD sin errores nuevos de reservas.

**Bundles.** `<span class="notranslate">` en los textos dinámicos que faltaban (trampa 4 del CLAUDE.md):
`SundayServiceCapacityAdmin.obs` (aviso flotante, texto de la vista previa, resumen y advertencias de «Generar»),
`ReservationScanner.obs`, `CelebremosQrCheckIn.obs`, `qrScanner.obs` (dos) y `Eventos/ticketScanner.obs` (error).

**Despliegue.** Con el kit de la 19.9.0 (`Rock.Blocks.dll` + los 5 bundles del mismo build).

## 2026-12-09 — Dos páginas de reserva: la 860 solo domingos y una página nueva para los servicios especiales

**Pedido.** La 860 queda solo para las reservas del domingo y los servicios especiales (Navidad, Año Nuevo) se reservan
en otra página parecida, sin perder las reservas que ya hay; la 862 sigue configurando todo y la puerta 863 es la misma.
Decisiones de Fredy Ramirez (2026-12-09): un especial en **sábado o domingo** se reserva en la 860 («un domingo
distinto»); los de **lunes a viernes**, en la página nueva «Registro Servicios Especiales App» (copia de la 860).
Plan, toques en prod y reversa: `docs/qrevent/PLAN_PAGINA_SERVICIOS_ESPECIALES.md`.

**`SundayServiceRegistration.cs`.**
- Atributo de bloque nuevo **«Qué servicios muestra»** (`ReservationMode`): `All` (Todos, por omisión = lo de antes),
  `Sunday` (Solo domingos) y `Special` (Solo servicios especiales). Regla en la clase anidada `ReservationModes`
  (`Normalize`, `IsForSpecialPage`, `Includes`): especial y de lunes a viernes = página de especiales; todo lo demás =
  domingos. El cupo se clasifica por la categoría de su horario (`IsSpecialSqlExpression`) y la reserva por su
  `SpecialDate`.
- Sin el script de reservas especiales (`SpecialReservationsColumnsExist` falso) el modo vale siempre `All`: con un solo
  grupo de reemplazo, una página de un solo tipo dejaría a la persona sin salida o reemplazaría la reserva de la otra.
- `GetWeekSlotsRows` filtra por modo (lista de horarios y `canReserveAnother`). En los modos nuevos la lista de sedes
  solo trae las que tienen un horario disponible en esa página. En `All` nada de esto corre.
- «Tus reservas» sigue trayendo todas las reservas activas; cada una lleva `fromOtherPage` para que la pantalla oculte
  «Cambiar horario» en las de la otra página. El `InitBag` lleva `reservationMode`.
- Servidor: `HoldUpsert` y `ConfirmReservation` devuelven el código nuevo **`-6`** si el cupo (o el hold) es de la otra
  página (`IsSlotFromOtherPage`, `IsHoldSlotFromOtherPage`). Con los grupos de reemplazo del script, un reemplazo nunca
  cruza de una página a la otra (el grupo de domingos es "" o una fecha de fin de semana; el de especiales, una fecha
  de lunes a viernes).

**Sin cambios:** escáner 863 (valida por código de reserva), 862, Wallet, correo de confirmación, base de datos (sin
script). Las reservas existentes no guardan desde qué página se hicieron.

**Pruebas.** `Rock.Tests.VidaReal`: `SundayServiceRegistrationModeTests` (26 casos de la regla); 179/179. Sitio local
(`Rock19Test`): página 1082 copiada de la 860 en «Solo servicios especiales» y la 860 en «Solo domingos», con un
especial de prueba el viernes 11-dic y otro el sábado 12-dic: en «Todos» la 860 mostraba los dos y los normales (igual
que antes); en «Solo servicios especiales» solo el del viernes; en «Solo domingos» el del sábado y los normales. Reserva
del viernes en la 1082 y del domingo en la 860: las dos conviven y salen en las dos páginas, con la nota en vez de
«Cambiar horario» en la de la otra página. `HoldUpsert` armado a mano desde la 860 con el cupo del viernes y desde la
1082 con el del sábado: `-6` en los dos. Revisión independiente del diff: sin hallazgos en modo «Todos»; se corrigieron
la traducción del botón, el modo sin script, el mensaje del `-6` y el texto «abiertos» → «disponibles».

**Despliegue.** `Rock.Blocks.dll` + `SundayServiceRegistration.obs.js` juntos (trampa 8). Sin SQL: Rock registra el
atributo nuevo solo. Mientras nadie cambie el ajuste, todo sigue igual. Pasos en prod: el plan, §5.

**Ajuste de la revisión con Fredy (2026-12-09, tarde): una sola reserva por persona en la 860.** En «Solo domingos» la
860 seguía ofreciendo «Reservar otro servicio» a quien ya tenía su reserva del domingo, porque un especial de sábado o
domingo es otro grupo de reemplazo en la BD. Fredy: en la 860 cada persona tiene **una** reserva del fin de semana.
`HasSundayPageReservation`: en modo `Sunday`, con una reserva activa de esta página, `canReserveAnother` = false, y
`ConfirmReservation` con `esReemplazo = false` devuelve `-3` («Ya tenés una reserva activa…»). Para cambiar está
«Cambiar horario». Quien solo tiene reservas de la otra página (Navidad) sí puede reservar su domingo. La página de
especiales no cambia: Navidad y Año Nuevo son fechas distintas y se pueden tener las dos. Límite conocido: «Cambiar
horario» sigue cambiando dentro del mismo grupo (un normal por otro normal); para pasar de un normal a un especial de
fin de semana hay que cancelar y reservar (normalmente ese día los normales no hay: «No habrá»).
Comprobado en local: reserva del domingo en la 860 → solo «Cambiar horario» y «Cancelar reserva»; `HoldUpsert` +
`ConfirmReservation` armados a mano con el especial del sábado → `-3`; en la 1082 la misma persona ve «Reservar un
servicio especial». 179/179.

**Segundo ajuste de la revisión con Fredy (2026-12-09, tarde): cada página muestra solo sus propias reservas.** Fredy no
quiere que se mezclen: la 860 no muestra el QR de Navidad ni la de especiales el del domingo, y cada reserva se cancela
en su propia página. Reemplaza a lo de arriba («Tus reservas» con todas y `fromOtherPage`, que se quitó del bag):
- `GetActiveReservationsInternal` filtra por `ReservationModes.Includes` (lista, QR, «Cambiar horario»,
  `canReserveAnother`, `HoldReplacesActiveReservation`, `HasSundayPageReservation`). Seguro para el reemplazo: con el
  script los grupos nunca cruzan de página; sin el script el modo es siempre `All`.
- `CancelReservation`: `IsReservationFromOtherPage` → `-6` antes del SP.
- `GetTodayCheckInInternal` («¡Bienvenido!») y `SubscribeToReservation` (aviso en vivo): solo reservas de esta página.
  `HasRecentCheckIn` (bloqueo de 30 min) **no** se filtra: es de la persona, vale en las dos páginas.
- La clasificación de una reserva (su `SpecialDate`, o la categoría del horario sin el script) quedó en un solo lugar:
  `ReservationIsSpecialSqlExpression`.
Comprobado en local con una reserva del viernes y una del domingo: la 860 muestra solo la del domingo y la 1082 solo la
del viernes; `GetActiveReservation` de cada página devuelve solo la suya; `CancelReservation` cruzado (1082 → domingo,
860 → viernes) → `-6` y las dos siguen con `Status = 1`. 179/179; `vue-tsc` sin errores.

**En producción desde el 2026-12-09 (14:41).** Kit, guion y resultado en
`Dev Tools/Deploy/ReservasPaginas_2026-12/README.md`. Prod: la 860 (bloque 1600) en «Solo domingos» y la página nueva
**1100** «Registro Servicios Especiales App» (bloque 2278) en «Solo servicios especiales». La entrada de la app
hacia la 1100 la agregó Fredy el mismo día.
