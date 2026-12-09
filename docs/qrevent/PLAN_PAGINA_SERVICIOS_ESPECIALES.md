# Plan: separar la reserva de domingos (860) y la de servicios especiales (página nueva)

> Borrador del 2026-12-09 para revisar con Fredy Ramirez. Todavía no se tocó código ni producción.
> Análisis hecho con tres agentes de solo lectura (página 860; escáner, Wallet y BD; administración 862 y despliegue)
> y revisado a mano contra el código.

## 1. Qué se pidió

- La **860** queda **solo para reservas dominicales** (la semana normal).
- Una **página nueva**, igual a la 860, **solo para servicios especiales** (Navidad y similares).
- La **862** sigue igual: desde ahí se manejan los dos tipos.
- **El escáner es uno solo** para los dos.
- **No se pierde ninguna reserva.**

## 2. Lo que encontramos

| Pieza | ¿Cambia? | Por qué |
|---|---|---|
| Escáner 863 (bloque y SP de check-in) | **No** | El QR solo lleva el código de la reserva; la puerta busca la reserva y su cupo, sin importar desde qué página se hizo. Ya acepta los especiales (categoría «Servicios especiales (Reservas)») |
| Reservas existentes, contadores de cupo, SP de confirmar y cancelar | **No** | Las reservas no guardan la página de origen. El cambio solo filtra qué se muestra |
| Wallet | **No** | Las reservas no emiten pases de Wallet |
| Tiempo real («Bienvenido» al escanear) | **No** | Va por código de reserva, no por página |
| Correo de confirmación (workflow «EmailReserva») | **No** | No enlaza a la 860; solo lleva el QR. La página nueva debe tener el mismo workflow configurado |
| Administración 862 y trabajo nocturno de cupos | **No** | Fredy: la 862 se queda como está. El trabajo nocturno solo crea cupos normales |
| Base de datos | **No hay script** | Rock registra solo el ajuste nuevo del bloque al cargarlo |
| **Bloque de registro** (`SundayServiceRegistration.cs` + `.obs`) | **Sí** | Es lo único que cambia (detalle en §4) |
| **App móvil (Apollos)** | **Configuración** | ~97 % de las visitas a la 860 llegan desde la app (con token `rckipid`). La app necesita una entrada nueva que abra la página de especiales. Eso se configura fuera de este repo |

Referencias a la 860 en la BD (comunicaciones, short links, HTML, atributos, workflows): **ninguna** (revisado en la copia
local). Los tokens de la app no están atados a una página, así que la página nueva los acepta sin cambios.

## 3. Decisiones de Fredy (2026-12-09)

| Tema | Decisión |
|---|---|
| Domingo con un solo servicio u otro horario | **Opción A:** un especial en **sábado o domingo** se reserva en la **860**; los de entre semana, en la página nueva |
| Nombre de la página nueva | **«Registro Servicios Especiales App»** |
| Entrada en la app (Apollos) | **La configura Fredy** cuando la página nueva esté lista y probada |
| Rama de trabajo | **`Reservas_PaginaServiciosEspeciales`**, desde `Produccion_RockRMS_VidaReal_v19.9.0`; solo local hasta su OK |
| 862 | Se queda igual: maneja los dos tipos |

Opciones que se consideraron:

1. **«Domingo con un solo servicio o con otro horario».** Hoy la guía dice crearlo como *servicio especial* (p. ej. el
   domingo 27-dic). Si la regla fuera solo «especial = página nueva», ese domingo desaparecería de la 860 y la gente
   tendría que buscarlo en la página de especiales. Opciones:
   - **A (recomendada):** un especial que cae en **sábado o domingo** se reserva en la **860** (es un domingo distinto);
     los de entre semana (Navidad 24-dic, Año Nuevo 31-dic) van a la página nueva. Sin cambios en la 862 ni en la BD.
   - B: todo especial va a la página nueva, sin importar el día; la 860 avisa «este domingo el servicio se reserva en
     la página de servicios especiales».
   - C: que la 862 pregunte en cada especial dónde se reserva. Más preciso, pero cambia la 862 y necesita una columna
     nueva en la BD (script en prod).
2. **Nombre de la página nueva** (p. ej. «Registro Servicios Especiales App») y **quién agrega la entrada en la app**.
3. **Nombre de la rama** para este trabajo (sale de `Produccion_RockRMS_VidaReal_v19.9.0`, que no se toca). Propuesta:
   `Reservas_PaginaServiciosEspeciales`.

## 4. Cambio en el código (solo el bloque de registro)

- **Ajuste nuevo del bloque «Qué servicios muestra»:** Todos / Solo domingos / Solo servicios especiales. **Por omisión
  «Todos» = exactamente lo de hoy.** Desplegar el código no cambia nada hasta que alguien configure el ajuste.
- **La regla de qué es «domingo» y qué es «especial» en un solo lugar** (según la decisión 1), usada por:
  - la lista de horarios y la lista de sedes;
  - **la validación del servidor** al apartar y al confirmar: si alguien manda un cupo del otro tipo (p. ej. desde la
    consola del navegador), el servidor lo rechaza. No se confía solo en la pantalla.
- **Cada página muestra solo sus propias reservas** (cambio de Fredy en la revisión, 2026-12-09; la primera versión
  mostraba todas): QR, «Cambiar horario», «Cancelar reserva» y «¡Bienvenido!» de la reserva de esa página. El servidor
  rechaza (`-6`) cancelar desde la otra página. **Quien tenga reserva de Navidad tiene que abrir la página de especiales
  para ver ese QR**: lo resuelve la entrada de la app para esa página.
- **Textos según la página:** título («Registro Servicio Dominical» / «Reserva de Servicios Especiales»), «No hay
  horarios… esta semana», «Reservar otro servicio». Mensaje claro cuando no hay especiales abiertos («Por ahora no hay
  servicios especiales para reservar»). Todo texto que cambia va en `notranslate` (trampa 4).
- **Pruebas:** unitarias nuevas del filtro (los tres modos, valor vacío = Todos, la regla de fin de semana) más las 153
  que ya existen; el SQL de pruebas de reservas especiales no cambia. Prueba completa en local (6229 / `Rock19Test`):
  dos instancias del bloque, reservar domingo y especial, QR en las dos, escáner 863, cancelar, contadores.
- `CHANGES.md` de las dos carpetas y la guía y el manual de reservas, en el mismo commit. La página nueva entra en
  `19.9.0_humo.ps1` cuando exista en prod (su número se conoce al crearla; en local salió la 1082), en el commit de la
  ventana.

## 5. Qué se toca en producción (y nada más)

**Archivos** (una ventana corta, entre semana, fuera del check-in de VidAventura; ~5 min sin servicio):

| Se copia | Respaldo antes en `C:\deploy-backup\<fecha>\` |
|---|---|
| `Bin\Rock.Blocks.dll` (+ `.pdb`) | Sí |
| `Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js` (+ `.map`) | Sí |
| `Rock.dll`, `Rock.ViewModels.dll`, `Rock.Rest.dll` | **Solo si su SHA256 cambió** respecto al kit P7 que corre en prod (trampa 8). Lo esperado es que no cambien |

Nada de SQL, nada de `web.config`, nada en la 862 ni en la 863.

**Kit y guion de la ventana:** [`Dev Tools/Deploy/ReservasPaginas_2026-12/README.md`](../../Dev%20Tools/Deploy/ReservasPaginas_2026-12/README.md)
(script `Desplegar-ReservasPaginas.ps1` con Revisar / Aplicar / Verificar / Reversa, foto SQL de solo lectura, hashes del
P7 y del kit). Verificado el 2026-12-09: `Rock.dll`, `Rock.ViewModels.dll` y `Rock.Rest.dll` son idénticos a los del P7,
así que solo se copian los 4 archivos del bloque.

**Configuración en Rock** (después, sin reiniciar nada, en este orden):

1. Crear la página nueva **copiando la 860**: Admin → CMS → Páginas → «Registro Domingos App» → «Copiar Página» (sin
   páginas hijas). Rock la crea como «Registro Domingos App - Copy», con el mismo padre, layout, bloque, ajustes y
   seguridad (solo con sesión iniciada). Editarla: «Nombre Interno» y «Título del Navegador» = «Registro Servicios
   Especiales App».
   Revisar en su bloque: «Qué servicios muestra» = «Solo servicios especiales» (Propiedades del bloque) y «Confirmation Workflow» = el mismo de la 860.
2. Probarla con la cuenta de Fredy (URL directa).
3. Agregar la entrada en la **app** que abre la página nueva.
4. **Solo entonces** poner la 860 en «Solo domingos».

**Fecha límite:** antes del **viernes 18-dic** (ese día Navidad aparece en la app). Hoy ninguna persona tiene reservas
de Navidad (0 de 900 el 7-dic), así que la separación entra sin reservas especiales vivas.

**Comprobar que nada más cambió:** un `.sql` de solo lectura (con `Invoke-SqlDesdeWeb.ps1`) antes y después: últimos Id
de `Page`, `Block`, `Attribute`, `AttributeValue`, `Auth`, `PageRoute`; filas modificadas desde la hora de inicio;
reservas por estado. Esperado: 1 página, 1 bloque, 1 ajuste nuevo y sus valores; reservas iguales.

**Volver a probar** (comparten `Rock.Blocks.dll`): 860, 862, 863, página nueva, Eventos (compra, escáner, mis
entradas), Dar, Wallet, QR, FamilyHub, check-in de VidAventura (etiqueta), humo HTTP y `ExceptionLog`.

**Volver atrás:**
- De la configuración (al instante): poner la 860 otra vez en «Todos» y ocultar la página nueva.
- De los archivos: restaurar la DLL y el bundle del respaldo y reiniciar el pool. No hay cambios en la BD: no se pierde
  ninguna reserva.

## 6. Orden de trabajo

1. Fredy decide §3 y crea/aprueba la rama.
2. Código + pruebas unitarias en local; revisión independiente del diff (agente que no lo escribió).
3. Prueba en local con Fredy (6229) y ajustes.
4. Commit y, con su OK, push.
5. Kit de despliegue (2 archivos + hashes) y guion paso a paso de la ventana, como en la 19.9.0.
6. Ventana en prod (Fredy ejecuta, Claude revisa cada salida) y configuración de §5.
7. Notas y lecciones en la guía el mismo día; la rama se convierte en la de producción solo después de desplegar con
   éxito y con aprobación.

## 7. Resultado en local (2026-12-09, Claude con Fredy)

Sitio `localhost:6229` con `Rock19Test` (aislada). Nada en prod ni en GitHub.

| Prueba | Resultado |
|---|---|
| Unitarias `Rock.Tests.VidaReal` (26 nuevas de la regla) | ✅ 179/179 |
| `vue-tsc` QREVENT + bundle | ✅ sin errores; `SundayServiceRegistration.obs.js` 114 768 B |
| Revisión independiente del diff (agente que no lo escribió) | ✅ nada en modo «Todos»; 5 ajustes hechos (traducción del botón, modo sin script, código `-6` con su mensaje, «disponibles», aviso en el manual) |
| Especiales de prueba desde la 862: viernes 11-dic 19:00 y sábado 12-dic 10:00 («Sí habrá» el sábado 19:00) | ✅ |
| 860 en «Todos» (como prod hoy) | ✅ muestra el viernes, el sábado y los normales, igual que antes |
| Página nueva por «Copiar Página» (local: 1082), renombrada, bloque en «Solo servicios especiales» | ✅ copió bloque, flujo de confirmación y seguridad (2 reglas, iguales a la 860) |
| 1082: horarios | ✅ solo el especial del viernes; reserva confirmada con QR |
| 860 en «Solo domingos»: horarios | ✅ el especial del sábado y los normales; sin el del viernes |
| Reserva del viernes (1082) + domingo (860) | ✅ conviven. Primera versión: salían en las dos páginas con una nota; **Fredy pidió que cada página muestre solo las suyas** → cambiado y probado: la 860 solo ve el domingo y la 1082 solo el viernes; `CancelReservation` desde la otra página → `-6` y las dos siguen activas |
| `HoldUpsert` armado a mano: 860 con el cupo del viernes y 1082 con el del sábado | ✅ `-6` en los dos |
| Ajuste de Fredy: en la 860 una sola reserva (con la del domingo ya no sale «Reservar otro servicio») | ✅ pantalla sin el botón; confirmar a mano una segunda → `-3`; en la 1082 la misma persona sí puede reservar el especial |
| Escáner 863 | ✅ carga y muestra el especial del viernes como próximo servicio; no se pudo leer un QR (ningún servicio abierto hoy). Su código no cambió y valida por código de reserva |

**DLLs para el kit.** El código de `Rock`, `Rock.ViewModels` y `Rock.Rest` no cambió desde el kit de la 19.9.0
(`git diff 55439dcdcf`): va solo `Rock.Blocks.dll` (el sitio local lo corre con el `Rock.dll` del kit, SHA256
`3c2844394864…`). Al armar el kit, comprobar que ese hash es el de prod; si no, parar y revisar (trampa 8).

**Datos de prueba en `Rock19Test`: limpiados el 2026-12-09** (después del despliegue en prod, con SQL en una
transacción): las 9 reservas de prueba (todas canceladas), 1 hold, los 2 cupos y los 2 horarios especiales de prueba
(Schedule 103 y 104, 11 y 12-dic) y los 9 flujos «EmailReserva» que generaron, con sus 72 valores de atributo. Los
contadores de los cupos reales quedaron iguales. **Se dejó a propósito** la página 1082 en «Solo servicios especiales» y
la 860 en «Solo domingos»: así la BD local queda configurada como prod (allí la página es la 1100).

## 8. Resultado en producción (2026-12-09)

Desplegado el mismo día con el kit y el guion de
[`Dev Tools/Deploy/ReservasPaginas_2026-12/README.md`](../../Dev%20Tools/Deploy/ReservasPaginas_2026-12/README.md)
(tabla con cada paso y su hora). Resumen:

- 14:41 se copiaron los 4 archivos; el sitio volvió en 88 s. Humo 14/14; 0 errores del bloque.
- Página nueva en prod: **1100** «Registro Servicios Especiales App» (bloque 2278, «Solo servicios especiales»). La 860
  (bloque 1600) quedó en «Solo domingos» a las 15:22. Fredy probó en la 1100 reservar, ver el QR y cancelar.
- **Diferencia con este plan:** ya había **99 reservas activas de Navidad** (jueves 24-dic). Siguen intactas; desde que
  la 860 está en «Solo domingos» se ven en la 1100. La entrada de la app hacia `/page/1100` la agregó Fredy esa misma tarde.
- `19.9.0_humo.ps1` ya incluye la 1100.
