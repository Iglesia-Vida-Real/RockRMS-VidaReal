# Guía de reservas dominicales (para quien configura)

Resumen de una página. El manual completo, con el funcionamiento y todos los procedimientos paso a paso, es
**`MANUAL_RESERVAS_DOMINGOS.md`**.

Pantallas (sitio interno):

| Página | Nombre | Para qué |
|---|---|---|
| 862 | Configuración de Domingos | Cupos de la semana, servicios especiales, horario de la puerta, visibilidad, métricas |
| 860 | Registro Domingos App | Donde la gente reserva **los domingos** (la app), incluidos los especiales de sábado o domingo |
| (nueva, dic-2026) | Registro Servicios Especiales App | Donde la gente reserva **los especiales de lunes a viernes** (Nochebuena, Año Nuevo) |
| 863 | Domingos Scanner | Puerta: lee el QR de la reserva (de las dos páginas) |

**Dos páginas de reserva, una sola configuración (desde diciembre de 2026).** Las dos usan el mismo bloque; lo que
cambia es su ajuste «Qué servicios muestra» (Propiedades del bloque): «Solo domingos» en la 860 y «Solo servicios
especiales» en la página nueva. Un especial que cae en **sábado o domingo** se reserva en la 860 (es «un domingo
distinto»); uno de **lunes a viernes**, en la página de especiales. Todo se sigue configurando en la 862 y la puerta
863 lee los QR de las dos. **Cada página muestra solo sus propias reservas**: en la 860 la persona ve el QR de su
domingo y en la de especiales el de Navidad; cada reserva se cambia y se cancela en su propia página.

Detalle técnico: `Rock.Blocks/QREVENT/CHANGES.md` y `Rock.JavaScript.Obsidian.Blocks/src/QREVENT/CHANGES.md`.

## Ideas básicas

- **Horario** (Schedule de Rock): el día de la semana y la hora («Domingo 9:00 h»).
- **Cupo**: una **fecha concreta** de ese horario, con sus lugares. La app y la puerta trabajan con cupos.
- **Puerta**: por omisión abre **15 min antes** y cierra **1 h 20 min después** del inicio. La app deja de aceptar
  reservas a la misma hora en que cierra la puerta. Se puede cambiar en cada cupo.
- **Visible en la app**: si un cupo está oculto, no aparece en la página de reservas y nadie nuevo puede
  reservarlo; **quien ya reservó entra igual** con su QR.
- **Desactivar**: el cupo no existe ese día (ni app ni puerta). Solo se puede si **no tiene reservas**.

## Pestaña «Semana normal»

1. Elige la **Sede** y el rango **Desde / Hasta** (atajos: esta semana, 4 semanas, 3 meses…).
2. **Plantilla de horarios** (los horarios de una semana normal de esa sede; **se guarda por sede**): la casilla
   de la **izquierda** elige a qué horarios se aplica la plantilla (no oculta
   nada). **«Visible en la app»** se aplica **al instante**, sin pulsar «Aplicar plantilla», a todas las fechas de
   ese horario del rango de arriba (de hoy en adelante): desmárcalo y ese horario deja de salir en la página de
   reservas. Si en el rango hay fechas visibles y ocultas, la casilla queda a medias y dice «(N ocultas)».
   La **Capacidad** que cambies aquí vale solo para ese «Aplicar plantilla» (lo dice una nota bajo la fila).
   Para agregar o quitar horarios, o dejar fija una capacidad: **Editar plantilla** (ver abajo).
3. Opciones:
   - **Sobrescribir capacidad y «visible en la app»** de las fechas que ya existen (nunca por debajo de lo tomado).
   - **Desactivar horarios fuera de la plantilla** (solo sin reservas; nunca toca un servicio especial).
4. **Aplicar plantilla.**
5. En la lista, cada servicio muestra lugares, reservas y «Puerta 8:45 a 10:20». Con **Editar** cambias:
   lugares, **a qué hora abre y cierra la puerta** y **Mostrar en la app de reservas**. «Puerta normal» vuelve a
   15 min antes / 1 h 20 min después (y se guarda con «Guardar»).

Mientras un día tenga un servicio especial activo, «Aplicar plantilla» **no** vuelve a activar los servicios
normales de ese día.

### Editar plantilla (agregar o quitar un horario de cada semana)

Cada sede tiene su propia plantilla. Para cambiarla: elige la **Sede** → **Editar plantilla**.

1. En cada fila: **Capacidad** (mínimo 1; para no ofrecer un horario, quítalo). El día y la hora no se cambian.
   «Visible en la app» no se edita aquí: es la casilla de la fila, fuera de la edición.
2. **Quitar** saca el horario de la plantilla. No borra sus fechas ni sus reservas: solo deja de crear fechas.
3. **Agregar horario:** elige **día** y **hora de inicio** y pulsa **Agregar**. Debajo dice qué pasará: se usa el
   horario de Rock de ese día y hora si ya existe o, si no, se crea al guardar (por ejemplo, «Domingo 9:30 h»).
4. **Guardar plantilla** (se habilita cuando hay cambios) o **Cancelar** (si hay cambios, pide confirmación).
5. Después, **Aplicar plantilla** con el rango que quieras: guardar la plantilla no crea fechas por sí solo.

Para saber:

- Para **cambiar la hora** de un servicio: quita el horario y agrega uno con la nueva hora.
- La **puerta** acepta sola los horarios de la plantilla guardada de su sede: no hay que configurar el escáner.
- Cada horario crea fechas de **un solo día de la semana**, el suyo. Si en Rock tiene además otros días, al
  editar lo dice una nota gris: no es un error.
- Una sede que nunca guardó su plantilla muestra los horarios de siempre y un aviso: abre «Editar plantilla»,
  revisa los horarios y pulsa «Guardar plantilla».
- Si sale «Otra persona guardó la plantilla…»: **Cancelar** y repetir el cambio.

### Las próximas semanas se crean solas (trabajo nocturno)

Cuando TI lo activa (Administración → Trabajos programados → «Reservas: crear cupos de las próximas semanas»), cada
noche Rock crea las fechas que falten de las **próximas 8 semanas** según la plantilla guardada de cada sede.

- **Solo actúa en las sedes con plantilla guardada.** Una sede que no ha pulsado «Guardar plantilla» no se toca.
- **Solo crea lo que falta.** No cambia la capacidad ni la puerta de una fecha que ya existe, no reactiva una fecha
  desactivada y nunca desactiva ni borra.
- **No crea horarios normales en un día con servicio especial activo.**
- La fecha nueva nace visible u oculta en la app igual que la **fecha más reciente** de ese horario.
- **«Aplicar plantilla» sigue para los cambios**: sobrescribir capacidades, reactivar, desactivar lo que ya no está
  en la plantilla, abrir más de 8 semanas o no esperar a la noche.

Detalle y cómo leer el resultado del trabajo: manual §4.11.

## Pestaña «Servicios especiales» (Nochebuena, Año Nuevo, un domingo distinto)

Botón **+ Nuevo servicio especial** y responde:

1. **¿Cuándo es?** Fecha y hora de inicio.
2. **¿Cómo se llama y cuántos lugares?** La hora se agrega sola al nombre («Nochebuena 20:00 h»).
3. **¿A qué hora abre y cierra la puerta?** Viene con lo normal; cámbiala si hace falta (por ejemplo, abrir 1 h
   antes o cerrar a las 15:00 en un servicio largo).
4. **¿Se muestra en la página de reservas?** Desmárcalo para prepararlo con tiempo y publicarlo después con
   «Editar».
5. **Los otros servicios de ese día** (solo los activos): «Sí habrá» / «No habrá». Los que tienen reservas no se
   pueden quitar. Los ya desactivados no cambian.

Revisa la **línea de tiempo** «Así quedará la puerta ese día» y el **Resumen**, y pulsa **Crear servicio especial**.
Abajo, en **Programados**, están todos los especiales desde hoy con **Editar** y **Desactivar**.

## Reglas que conviene saber

| Regla | Por qué |
|---|---|
| La app muestra los servicios de los **próximos 7 días** | Un servicio se puede reservar desde 6 días antes |
| Un **especial** puede aparecer antes (o después): «Aparece en la app desde» al crearlo o con **Editar** | Para abrir Nochebuena con semanas de anticipación. Vacío = los 6 días de siempre. Los normales no cambian |
| Cada persona tiene su reserva del domingo **y además** una por cada fecha especial | Reservar Navidad no le quita su domingo. Cambiar de hora solo reemplaza dentro del mismo grupo (domingo por domingo, 24-dic por 24-dic) |
| Si alguien llega antes de que abra la puerta, el escáner le dice a qué hora abre **su** servicio | Cada QR se valida con su propio servicio |
| Dos puertas pueden estar abiertas a la vez | El escáner reconoce el servicio de cada reserva |
| Después de su check-in, una persona no puede reservar otro servicio durante **30 min** | Regla de septiembre, para no apartar dos lugares |
| Un servicio con reservas **no se puede desactivar** | Protege a quien ya reservó: ocúltalo de la app y avisa |
| Un especial de **lunes a viernes** solo aparece en la página de especiales; uno de **sábado o domingo**, solo en la 860 | Así la 860 queda para los domingos. La regla la aplica el servidor, no solo la pantalla |
| En la **860**, **una sola reserva** por persona (normal o especial de fin de semana) | Es la reserva del fin de semana: para cambiarla, «Cambiar horario». En la página de especiales, una por fecha |
| Ocultar en la app **no apaga la puerta** | Para apagarla: desactivar (sin reservas) o cambiar la hora de cierre |

### Un domingo con un solo servicio o con otro horario

**Antes de que abra la reserva** (7 días antes; para el domingo 27, antes del lunes 21): «Servicios especiales»
→ «+ Nuevo servicio especial» con la fecha del domingo → en el paso 5 marca «No habrá» en los normales → Crear.
Si alguno ya tiene reservas, ocúltalo de la app («Semana normal» → Editar) y avisa a quienes reservaron.

### El horario especial en Rock

Los especiales quedan en Rock en la categoría de horarios **«Servicios especiales (Reservas)»**
(Administración → General → Horarios). Es solo el registro de la hora; todo se maneja desde la 862:

- **No moverlos a otra categoría:** la puerta los reconoce por esa categoría.
- **No usar «Eliminar» ahí:** el cupo y las reservas quedarían apuntando a un horario que ya no existe.
- **No llenar «Enable Check-in / Close Check-in» ni ligarlos a grupos:** así el check-in de Rock (VidAventura y
  demás) nunca los ve. El horario de la puerta de reservas se configura en la 862, no ahí.
- Si cambia la **hora de inicio** de un especial con reservas: pedir a TI que cambie en Rock la hora **y el
  nombre** (lleva la hora) y avisar a quienes reservaron. La ventana de la puerta se mueve sola con el inicio.

## Ejemplo: Navidad

| Fecha | Qué hacer en la 862 |
|---|---|
| Jueves 24 dic, Nochebuena | Nuevo servicio especial: 24/12, hora, «Nochebuena», lugares; puerta como se necesite. Se puede reservar desde el viernes 18 |
| Domingo 27 dic con un solo servicio | Antes del lunes 21: nuevo especial el 27/12 y «No habrá» en los normales |
