# Manual de reservas dominicales: funcionamiento y procedimientos

Para quien configura las reservas de los servicios (administración, ministerio, TI). Cubre lo de siempre y las
funciones nuevas de noviembre de 2026: **servicios especiales**, **horario de la puerta por servicio** y
**visible en la app**; y las de diciembre: la **plantilla de horarios guardada por sede** («Editar plantilla», §3.1 y
§4.10) y el **trabajo nocturno que crea solo las fechas de las próximas semanas** (§4.11). Resumen corto: `GUIA_RESERVAS_DOMINGOS.md`. Detalle técnico: `Rock.Blocks/QREVENT/CHANGES.md`.

---

## 1. Las tres pantallas

| Página | Nombre | Quién la usa | Para qué |
|---|---|---|---|
| **862** | Configuración de Domingos | Administración / ministerio | Crear y ajustar los servicios, la puerta, la visibilidad; ver métricas |
| **860** | Registro Domingos App | La congregación (app y web) | Reservar lugar **los domingos** (y los especiales de sábado o domingo) y mostrar su código QR |
| *(nueva, dic-2026)* | Registro Servicios Especiales App | La congregación (app y web) | Reservar los **especiales de lunes a viernes** (Nochebuena, Año Nuevo) y mostrar su código QR |
| **863** | Domingos Scanner | Equipo de la puerta | Leer los QR al ingresar (de las dos páginas) |

**Dos páginas de reserva (desde diciembre de 2026).** Las dos páginas tienen el mismo bloque. Su ajuste «Qué
servicios muestra» (Propiedades del bloque) decide qué se reserva en cada una:

| Valor | Qué muestra | Dónde |
|---|---|---|
| Todos | Todo (como hasta el 2026-12-09) | Valor por omisión; ninguna página debería quedar así |
| Solo domingos | Los servicios normales y los especiales de **sábado o domingo** | 860 |
| Solo servicios especiales | Los especiales de **lunes a viernes** | Registro Servicios Especiales App |

- En la **860** cada persona tiene **una sola reserva** del fin de semana (normal o especial de sábado o domingo): con
  ella ya no aparece «Reservar otro servicio»; para cambiar usa «Cambiar horario». En la página de especiales puede
  tener una por cada fecha (Navidad y Año Nuevo).
- **Cada página muestra solo sus propias reservas** (decisión de Fredy Ramirez, 2026-12-09): en la 860 la persona
  ve el QR de su domingo y en la de especiales el de Navidad, sin mezclar. Cada reserva se cambia y se cancela en su
  propia página (el servidor rechaza cancelar desde la otra). El «¡Bienvenido!» después de escanear sale en la página
  de esa reserva. El bloqueo de 30 min después de un check-in vale en las dos (es de la persona).
- La regla la aplica también el servidor: si alguien intenta apartar o confirmar un servicio de la otra página (por
  ejemplo, con la pantalla abierta desde antes del cambio), ve «Ese horario se reserva en la página de …».
- Si la base de datos no tiene el script de reservas especiales (solo una BD de desarrollo vieja o después de su
  reversa), las dos páginas se comportan como «Todos».
- La app de la iglesia necesita una entrada para cada página (la de especiales la configura Fredy Ramirez).

---

## 2. Cómo funciona

### 2.1 Horario, servicio (cupo) y reserva

- **Horario**: un horario de Rock, por ejemplo «Domingo 9:00 h» (semanal) o «Nochebuena 20:00 h» (una sola
  fecha).
- **Servicio** (en la pantalla también «cupo»): una **fecha concreta** de un horario, con su número de
  **lugares**. Es lo que la gente reserva y lo que la puerta lee. Los servicios de la semana normal los crea la
  **plantilla**; los especiales, el formulario de **Servicios especiales**.
- **Reserva**: una persona aparta N lugares en un servicio y recibe un **código QR**.

### 2.2 Ciclo de un servicio

```
   La app lo muestra          La gente reserva           La puerta lee los QR
   (7 días antes)      ───►   hasta el cierre     ───►   de la apertura al cierre
```

1. **La app muestra los servicios de los próximos 7 días.** Un servicio del domingo aparece desde el lunes
   anterior; uno del 24 de diciembre, desde el 18.
   - Un **servicio especial** puede tener su propia fecha: «Aparece en la app desde» (al crearlo, paso 4, o con
     **Editar** en «Programados»). Vacío = los 6 días de siempre. Los servicios normales no tienen esta opción.
   - La reserva de un especial **no reemplaza** la del domingo: cada persona tiene su reserva del servicio normal y
     además una por cada fecha especial (§2.5). Así se puede abrir Navidad con semanas de anticipación.
   - La fecha se guarda en el cupo (columna `AppVisibleFromDate`, script
     `Dev Tools/Sql/QREVENT_SundayService_ReservasEspeciales.sql`). Sin el script el campo aparece deshabilitado.
2. **Se puede reservar hasta que cierra la puerta** de ese servicio. Después desaparece de la app.
3. **La puerta** de cada servicio abre y cierra a una hora:
   - **Por omisión** abre **15 min antes** del inicio y cierra **1 h 20 min después**.
   - Cada servicio puede tener **su propio horario de puerta** (por ejemplo, Nochebuena abre 1 hora antes, o un
     servicio largo cierra a las 15:00).
   - La app deja de aceptar reservas **a la misma hora** en que cierra la puerta, para que nunca se emita un QR
     que la puerta vaya a rechazar.
4. **No hay check-out.** Al escanear se marca el ingreso y listo.

### 2.3 Qué hace la puerta con cada QR

El escáner reconoce el servicio **de cada reserva** (no hay un único «servicio activo»):

| Situación | Lo que muestra |
|---|---|
| Reserva de hoy, puerta de su servicio abierta | **Asistencia marcada** (y en el teléfono de la persona aparece «¡Bienvenido!») |
| Ya había ingresado | «Este QR ya fue procesado» (no cuenta dos veces) |
| Llegó antes de que abra su puerta | «Esta reserva es del servicio de las 18:00. La puerta abre a las 17:45.» |
| Llegó después del cierre | «El ingreso para el servicio de las 13:00 cerró a las 14:20.» |
| Reserva de otro día | «Esta reserva no es para hoy.» |
| Otra sede, otro horario o servicio desactivado | «Esta reserva es de otro horario.» |
| Código que no existe o reserva cancelada | «El QR no es válido para este ingreso.» |

Si dos servicios tienen la puerta abierta al mismo tiempo, no hay problema: cada QR entra a su propio servicio.
El encabezado del escáner muestra todos los que están abiertos («A + B»).

### 2.4 Visible en la app, desactivado y oculto

| Estado | ¿Sale en la app? | ¿Se puede reservar? | ¿La puerta lo lee? | ¿Cuándo usarlo? |
|---|---|---|---|---|
| **Activo y visible** (normal) | Sí | Sí | Sí | Siempre, salvo lo de abajo |
| **Oculto en la app** | No | No | **Sí** (quien ya reservó entra) | Preparar un especial con tiempo; dejar de recibir reservas sin afectar a quien ya reservó |
| **Desactivado** | No | No | No | Ese servicio no habrá. Solo se puede si **no tiene reservas** |

### 2.5 Reglas de las reservas

- Una persona tiene **una reserva activa para los servicios normales** y, además, **una por cada fecha de servicio especial** (desde el 2026-12-02). **Desde el 2026-12-09, en la 860 («Solo domingos») solo una**: la del fin de semana, sea normal o especial de sábado o domingo (ver §1). Cambiar de horario reemplaza solo la del mismo grupo: el domingo por otro horario normal, o Navidad 13:00 por Navidad 17:00. En la app, «Reservar otro servicio» nunca reemplaza nada.
- Máximo **8 personas** por reserva.
- Mientras alguien aparta lugares tiene un **apartado temporal** de 2–3 min («Holds» en la pantalla).
- Después de su **check-in**, la persona no puede reservar otro servicio durante **30 minutos**.
- La capacidad nunca puede bajar de lo ya reservado.

---

## 3. La pantalla de configuración (862)

Arriba se elige la **Sede**. Hay tres pestañas:

### 3.1 Semana normal

- **Rango** (Desde / Hasta, o los botones Esta semana, 4 semanas, 3 meses, 6 meses): las fechas con las que se
  trabaja.
- **Plantilla de horarios**: los horarios de una semana normal **de esa sede**, una fila por horario. **Se guarda
  por sede** (desde el 2026-12-03): cada sede tiene sus horarios y sus capacidades, y al cambiar de sede la
  pantalla carga los de esa sede.
  - Casilla de la **izquierda**: a qué horarios se aplica la plantilla al pulsar «Aplicar plantilla». **No oculta
    nada.**
  - **Visible en la app**: se aplica **al instante** a todas las fechas de ese horario dentro del rango (de hoy en
    adelante). Si en el rango hay fechas visibles y ocultas, queda a medias y dice «(N ocultas)».
  - **Capacidad**: lugares para las fechas que se creen o actualicen. Viene de la plantilla guardada; si la
    cambias aquí vale solo para ese «Aplicar plantilla» y la pantalla lo recuerda con una nota bajo la fila (para
    dejarla fija: «Editar plantilla»).
  - **Sobrescribir la capacidad** de las fechas que ya existen y **Desactivar los horarios que no estén en la
    plantilla** (solo sin reservas; nunca toca un servicio especial).
  - **Editar plantilla** (botón arriba a la derecha de la tarjeta): agregar o quitar horarios y fijar su
    capacidad. Ver §4.10. La visibilidad no se edita ahí: es la casilla «Visible en la app» de esta misma fila.
  - **Cada horario crea fechas de un solo día de la semana**: el suyo. El día y la hora se muestran junto al
    nombre solo cuando el nombre no los dice ya («Domingo 7:00 h» no los repite). Si en Rock ese horario tiene
    varios días (pasa con los que también usa el check-in), al editar la plantilla una nota gris lo dice; aquí
    solo se usa el suyo.
  - Una sede que todavía no guardó su plantilla muestra los horarios de siempre y un aviso: abre «Editar
    plantilla», revisa los horarios y pulsa «Guardar plantilla».
- **Disponibilidad del rango**: cada servicio con lugares, reservados, ingresaron, apartados, disponibles y
  «Puerta 8:45 a 10:20». Botones:
  - **Editar**: lugares, «La puerta abre a las», «La puerta cierra a las», «Mostrar en la app de reservas».
    «Puerta normal» vuelve a 15 min antes / 1 h 20 min después (se guarda con «Guardar»).
  - **Desactivar / Reactivar.**

### 3.2 Servicios especiales

- **+ Nuevo servicio especial** abre un formulario por pasos (ver §4.3).
- **Programados**: todos los especiales de hoy en adelante, con **Editar** y **Desactivar / Reactivar**, y la
  etiqueta «Oculto en la app» o «Desactivado» si aplica.
- **¿Cómo funciona?**: resumen plegable de las reglas.

### 3.3 Métricas

Por semana y por horario: lugares, reservados, ingresaron, no vinieron (semanas pasadas) y pendientes. Incluye
los servicios especiales.

---

## 4. Procedimientos paso a paso

### 4.1 Abrir las semanas normales (cada mes o trimestre)

1. 862 → **Semana normal** → Sede → botón **3 meses**.
2. Revisa en la plantilla la **Capacidad** de cada horario y que su casilla de la izquierda esté marcada. Si falta
   o sobra un horario, primero «Editar plantilla» (§4.10).
3. Pulsa **Aplicar plantilla**. El aviso dice cuántos servicios creó o actualizó.
4. Revisa la lista: cada fecha con sus servicios y «Puerta …» como siempre.

Con el trabajo nocturno activo (§4.11), las próximas 8 semanas de las sedes con plantilla guardada se crean solas:
este paso queda para abrir más adelante que eso, para una sede sin plantilla guardada o para aplicar un cambio ya.

### 4.2 Cambiar los lugares o la puerta de un servicio de una fecha

1. 862 → **Semana normal** → rango que incluya la fecha.
2. En la lista, el servicio → **Editar**.
3. Cambia **Lugares** y/o **La puerta abre / cierra a las**. Si algo no es válido sale un mensaje en rojo y
   «Guardar» queda deshabilitado (por ejemplo, abrir después del inicio).
4. **Guardar.** Para volver a lo de siempre: **Puerta normal** → **Guardar**.

### 4.3 Crear un servicio especial (Nochebuena, Año Nuevo, un evento)

1. 862 → **Servicios especiales** → **+ Nuevo servicio especial**.
2. **¿Cuándo es?** Fecha y hora de inicio.
3. **¿Cómo se llama y cuántos lugares hay?** El nombre es opcional y **sin la hora**: se agrega sola
   («Nochebuena 20:00 h»).
4. **¿A qué hora abre y cierra la puerta?** Viene con lo normal; cámbialo si hace falta. La puerta se mueve sola
   si después cambias la hora de inicio.
5. **¿Se muestra en la página de reservas?** Desmárcalo si aún no quieres publicarlo.
6. **Ese día ya hay otros servicios. ¿Siguen ese día?** (solo si los hay): «Sí habrá» / «No habrá» para cada
   servicio **activo**. Los que tienen reservas no se pueden quitar. Los ya desactivados aparecen como
   información y no cambian.
7. Revisa **«Así quedará la puerta ese día»** (línea de tiempo) y el **Resumen**.
8. **Crear servicio especial.** Aparece en **Programados**.

### 4.4 Domingo con un solo servicio (o con otro horario)

**Hazlo antes de que abra la reserva de ese domingo** (el lunes anterior), porque un servicio con reservas no se
puede quitar.

1. Sigue §4.3 con la fecha del domingo y la hora del servicio único.
2. En el paso «¿Siguen ese día?», marca **No habrá** en los servicios normales que no habrá.
3. Crear. Esos servicios quedan desactivados ese día y **«Aplicar plantilla» no los vuelve a activar** mientras
   ese domingo tenga un servicio especial.
4. Si alguno ya tenía reservas: ocúltalo de la app (§4.6) y avisa a quienes reservaron.

### 4.5 Preparar un especial con tiempo y publicarlo después

1. Créalo (§4.3) con **«Mostrar en la app»** desmarcado.
2. El día que quieras publicarlo: **Servicios especiales → Programados → Editar** → marca «Mostrar en la app de
   reservas» → **Guardar**.

### 4.6 Dejar de recibir reservas en un servicio (sin cancelar las que ya hay)

- **Una fecha**: lista → **Editar** → desmarca «Mostrar en la app de reservas» → **Guardar**.
- **Todas las fechas de un horario** (por ejemplo, ningún sábado en las próximas semanas): **Semana normal** →
  rango (por ejemplo, 3 meses) → desmarca **Visible en la app** en la fila de ese horario. Se aplica al instante y
  sale un aviso con cuántas fechas cambió.
- Quien ya reservó **sigue entrando** con su QR.

### 4.7 Quitar un servicio o un especial

- **Desactivar** (lista o Programados). Solo si no tiene reservas ni apartados.
- Si tiene reservas: ocúltalo de la app (§4.6), avisa a quienes reservaron y, cuando ya no tenga reservas
  activas, desactívalo.
- **Nunca** borrarlo desde Administración → Horarios de Rock.

### 4.8 Abrir la puerta más temprano o cerrarla más tarde

- **Un servicio**: Editar (§4.2) o, si es especial, Programados → Editar.
- Ejemplo: servicio de 13:00 a 15:00 que debe recibir gente hasta las 15:00 → «La puerta cierra a las» **15:00**.
  La app también acepta reservas hasta las 15:00.

### 4.9 Cerrar la puerta de un servicio ahora mismo

Editar → «La puerta cierra a las» con la hora actual → Guardar. (Ocultarlo de la app **no** cierra la puerta.)

### 4.10 Agregar, quitar o cambiar un horario de la semana normal (Editar plantilla)

Para cuando una sede abre un servicio nuevo cada semana, deja de tener uno o cambia su capacidad de siempre.

1. 862 → **Semana normal** → elige la **Sede** → en «Plantilla de horarios», **Editar plantilla**.
2. En cada fila puedes cambiar la **Capacidad** (mínimo 1 lugar; para no ofrecer un horario, quítalo). El día y la
   hora no se cambian. La visibilidad no se edita aquí: se maneja con «Visible en la app», fuera de la edición.
3. **Quitar** saca el horario de la plantilla. **No borra sus fechas ni sus reservas**: solo deja de crear fechas
   nuevas. Si ya hay fechas creadas que no habrá, ocúltalas o desactívalas (§4.6 y §4.7).
4. **Agregar horario**: elige el **día** (por omisión, domingo) y la **hora de inicio** y pulsa **Agregar**. Debajo
   la pantalla dice qué pasará: «Se usará el horario «…» que ya existe en Rock» (si Rock ya tiene uno activo de
   ese día y hora) o «Se creará el horario «Domingo 9:30 h» al guardar». La fila nueva entra con la capacidad
   más usada en la plantilla; revísala.
5. **Guardar plantilla** se habilita cuando hay cambios (si no, dice «Sin cambios»); en una sede que aún no
   guardó su plantilla se puede guardar tal cual. El aviso verde confirma y dice si se creó un horario en Rock.
   **Cancelar** descarta los cambios; si los hay, pide confirmación.
6. Para que el horario nuevo tenga fechas: elige el rango y pulsa **Aplicar plantilla** (§4.1). Guardar la
   plantilla **no** crea fechas por sí solo. Con el trabajo nocturno activo (§4.11) las fechas de las próximas 8
   semanas aparecen solas a la mañana siguiente; «Aplicar plantilla» sirve si las quieres ya.

Notas:

- **Cambiar la hora de un servicio** (por ejemplo, de 9:00 a 9:30): quita el horario y agrega uno con la nueva hora.
  Las fechas ya creadas del anterior siguen existiendo: desactívalas si no tienen reservas, u ocúltalas y avisa.
- **La puerta no necesita ajustes**: el escáner de la sede acepta solo los horarios de su plantilla guardada.
- Si dos personas editan la misma sede a la vez, a la segunda le sale «Otra persona guardó la plantilla…»:
  **Cancelar** (carga la versión nueva) y volver a hacer el cambio.
- Si cambias de sede con la edición abierta, los cambios sin guardar se descartan (sale un aviso).
- Un horario creado así queda en Rock en Administración → General → Horarios, categoría «Service Times». No
  borrarlo ni cambiarle el día o la hora desde ahí (§7).

### 4.11 Las fechas de las próximas semanas se crean solas (trabajo nocturno)

Desde diciembre de 2026 hay un trabajo programado de Rock, «Reservas: crear cupos de las próximas semanas», que
corre cada noche (3:00). **Funciona cuando TI lo crea y lo activa** (Administración → Trabajos programados); hasta
entonces todo sigue como antes.

**Qué hace.** Para cada sede **con plantilla guardada**, revisa las próximas **8 semanas** (de mañana en adelante) y
crea las fechas que falten de cada horario de la plantilla, con la capacidad de la plantilla y la puerta normal.

**Qué no hace.**

- **No toca una sede que no ha guardado su plantilla.** Para que entre: «Editar plantilla» → «Guardar plantilla»
  (§4.10).
- **No cambia nada que ya exista**: no cambia la capacidad ni la puerta de una fecha creada, **no reactiva** una
  fecha que desactivaste (se queda desactivada) y nunca desactiva ni borra.
- **No crea horarios normales en un día que tiene un servicio especial activo** (igual que «Aplicar plantilla»).
- No crea servicios especiales: esos se siguen creando a mano (§4.3).

**Visible en la app.** La fecha nueva nace como la **fecha más reciente** de ese horario: si esa está oculta, la
nueva nace oculta; si no, visible. Si quieres un horario oculto «hasta nuevo aviso», ocúltalo con un rango que
llegue hasta su última fecha creada (botón 3 meses).

**«Aplicar plantilla» sigue para los cambios:** cambiar la capacidad de fechas que ya existen («Sobrescribir la
capacidad»), reactivar, desactivar lo que ya no está en la plantilla, abrir más de 8 semanas o no esperar a la noche.

**Cómo saber qué hizo (TI).** Administración → Trabajos programados → el trabajo → último resultado: una línea por
sede («Punto X: 12 cupos creados (del 04/12 al 28/01).» o «sin cambios»). Si queda en **Warning**, el resultado
dice qué horario de la plantilla se omitió y por qué (ya no existe o está inactivo en Rock, no tiene día, o su
capacidad es 0): se corrige en «Editar plantilla». Si queda en **Exception**, una sede falló y no se le creó nada
esa noche (las demás sí): avisar a TI. El número de semanas es el ajuste «Semanas adelante» del trabajo (1 a 26).

---

## 5. Ejemplo: Navidad 2026

| Fecha | Qué hacer | Hasta cuándo |
|---|---|---|
| Jueves 24-dic, Nochebuena | Servicios especiales → nuevo: 24/12, hora, «Nochebuena», lugares, puerta (por ejemplo, abre 1 h antes) | Se puede reservar desde el viernes 18-dic |
| Domingo 27-dic con un solo servicio | Nuevo especial el 27/12 y «No habrá» en los normales | Antes del lunes 21-dic |
| Domingo 3-ene normal | Nada | — |

---

## 6. Preguntas frecuentes y problemas

| Pregunta / síntoma | Respuesta |
|---|---|
| Desmarqué la casilla de la izquierda y el horario sigue saliendo | Esa casilla solo elige a qué horarios se aplica la plantilla. Usa **Visible en la app** |
| Oculté un horario y la puerta lo sigue leyendo | Es a propósito: quien ya reservó debe entrar. Para cerrarla, §4.9 |
| Oculté los sábados pero la semana siguiente siguen saliendo | «Visible en la app» de la plantilla solo cambia las fechas del **rango** elegido. Usa un rango más largo (3 o 6 meses) |
| «No puedes desactivar este horario: tiene N reservados» | Ocúltalo de la app y avisa (§4.7) |
| Alguien llega y la puerta dice «abre a las…» | Llegó antes. Espera a esa hora o, si hace falta, adelanta la apertura (§4.8) |
| Una persona no puede reservar justo después de entrar | Regla de los 30 minutos después del check-in |
| El escáner dice «Sin horario activo» | Ningún servicio tiene la puerta abierta ahora; abajo dice cuál es el próximo y en cuánto abre |
| Sale un aviso azul «falta preparar la base de datos» | TI debe correr `Dev Tools/Sql/QREVENT_SundayService_SlotSettings.sql`. Mientras tanto todo funciona con lo normal (15 min / 1 h 20 min, todo visible) |
| El nombre del especial no acepta una hora | La hora se agrega sola; escribe solo el nombre |
| «La puerta no puede abrir después de la hora de inicio» | La apertura debe ser a la hora de inicio o antes (hasta 3 h antes) |
| Agregué un horario a la plantilla y no sale en la app | Guardar la plantilla no crea fechas: elige el rango y pulsa **Aplicar plantilla** (§4.10, paso 6), o espera a la mañana siguiente si el trabajo nocturno está activo (§4.11) |
| Desactivé una fecha y tengo miedo de que el trabajo nocturno la vuelva a crear | No lo hace: lo que ya existe, activo o desactivado, no se toca (§4.11) |
| Cambié la capacidad en la plantilla y las fechas ya creadas siguen con la anterior | El trabajo nocturno solo usa la capacidad nueva en las fechas que crea. Para las que ya existen: **Aplicar plantilla** con «Sobrescribir la capacidad» |
| Las fechas nuevas de un horario aparecen ocultas (o visibles) sin que nadie las tocara | Nacen como la fecha más reciente de ese horario. Corrígelo con «Visible en la app» y un rango que llegue hasta la última fecha (§4.11) |
| Una sede no recibe fechas nuevas por la noche | Esa sede no ha guardado su plantilla (§4.10), o el trabajo está inactivo o en error: que TI revise Trabajos programados (§4.11) |
| Quité un horario de la plantilla y sus fechas siguen saliendo | Quitar solo deja de crear fechas nuevas. Las que ya existen se ocultan o desactivan (§4.6, §4.7) |
| Al editar, la fila dice «En Rock este horario también tiene otros días…» o «…ya no es de domingo…» | Es una nota, no un error: aquí solo se usa el día que dice la nota |
| La fila dice «Este horario no tiene día en Rock: quítalo de la plantilla» | Ese horario no es semanal y no deja guardar: quítalo y agrega uno con su día y hora |
| «El día de … cambió» o «Otra persona guardó la plantilla…» al guardar | Pulsa **Cancelar** (carga la versión actual) y repite el cambio |
| «Pon cuántos lugares tiene cada horario (mínimo 1)…» | Alguna fila tiene la capacidad vacía o en 0. Escríbela, o quita el horario si no se va a ofrecer |
| «Guardar plantilla» está apagado y dice «Sin cambios» | No cambiaste horarios ni capacidades: no hay nada que guardar |
| Agregué un día y hora y la pantalla usó un horario con otro nombre | Rock ya tenía un horario activo de ese día y hora y se usa ese (lo dice antes de agregar). Con varios iguales se toma el más antiguo |
| Cambié la capacidad en la plantilla y al volver a entrar está la anterior | Fuera de «Editar plantilla» la capacidad vale solo para ese «Aplicar plantilla» (lo dice la nota bajo la fila). Para dejarla fija: Editar plantilla → Guardar plantilla |
| ¿Dónde se oculta un horario de la app? | Con «Visible en la app» en la fila de la plantilla (fuera de la edición); se aplica al instante. Al editar la plantilla no hay casilla de visibilidad |
| ¿Dónde se guarda la plantilla? (TI) | En Rock, System Setting `com.vidareal.QREVENT.SundayServiceTemplate` (un JSON con todas las sedes). No editarlo a mano |

---

## 7. Lo que no se debe hacer

- No borrar servicios especiales desde Horarios de Rock ni moverlos de la categoría «Servicios especiales
  (Reservas)». Si un especial que ya tiene reservas sale de esa categoría, sus reservas siguen en la página de
  especiales pero su horario pasa a la 860: esas personas ya no podrían cambiar de horario (solo cancelar).
- No dejar en «Todos» el ajuste «Qué servicios muestra» de la 860 ni de la página de especiales: los especiales
  saldrían en las dos.
- No llenar «Enable Check-in / Close Check-in» de esos horarios ni ligarlos a grupos (eso es del check-in de
  niños, no de las reservas).
- No editar las listas de horarios de los bloques (atributos de bloque) para un especial ni para un horario
  semanal nuevo: ya no hace falta (los especiales se reconocen solos y los semanales se agregan con «Editar
  plantilla»). Esas listas solo siguen valiendo para las sedes que aún no guardaron su plantilla.
- No borrar ni desactivar desde Horarios de Rock un horario que esté en una plantilla, ni cambiarle el día o la
  hora: sus fechas y reservas quedarían apuntando a otra cosa. Para cambiar la hora, ver §4.10.
- No desplegar el DLL sin la pantalla (o al revés): van juntos (ver `DESPLIEGUE_RESERVAS_SERVICIOS_ESPECIALES.md`).
