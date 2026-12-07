# Plan de actualización de producción: Rock 19.8.1 → 19.9.0 + reservas especiales

**Responsable y aprobador:** Fredy Ramirez. **Estado:** **HECHO EN PRODUCCIÓN el lunes 2026-12-07** (ventana 08:28–08:51,
verificación hasta las 10:38; jobs encendidos a las 10:00). Producción corre **Rock 19.9.0** + reservas especiales con el
kit `kit_19.9.0_2026-12-04_P7`. Resultados en §6 y §7. F4 hecho el mismo día: rama de producción nueva
**`Produccion_RockRMS_VidaReal_v19.9.0`** (tag `vidareal-prod-20261207`). Pendiente: el resto de la fase F (§9).
(Aprobado por Fredy Ramirez el 2026-12-03; fase A completa con A6 = ir; fase B hecha el 2026-12-04.)

**Rama:** `Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0`. **La rama `Produccion_RockRMS_VidaReal_v19.8.1` NO se toca**
(decisión de Fredy, 2026-12-03): era exactamente lo que corría en prod y el respaldo para volver atrás. Después de la
ventana exitosa, con su aprobación, la rama de la actualización pasó a ser la rama de producción de la 19.9.0 (F4).

**Forma de trabajo (igual que el 27-nov):** Fredy ejecuta en los servidores; Claude prepara, revisa cada salida y dice si se
sigue. Nunca se pasan contraseñas, llaves ni `web.config`. Las salidas con nombres o rutas de servidores no van al repo.

**¿Salió la 19.10? (revisado 2026-12-03, Claude):** no. Último tag estable de upstream: `19.9.0` (2026-11-24); la rama
`hotfix-19.9` no tiene nada después del tag (no hay 19.9.1). `hotfix-19.10` está en desarrollo activo (458 commits
desde la 19.9.0, 40 solo el 3-dic) y todavía sin el commit de «alpha packaging», que en la 19.9 llegó el mismo día del
tag. Por el ritmo de upstream (19.7.0 → 19.8.1 → 19.9.0: 13-oct, 30-oct, 24-nov) se espera para la segunda quincena de
diciembre o enero. **Se sigue con la 19.9.0**: la ventana tiene que ser antes de que abran las reservas de Navidad
(18-dic). La 19.10 será su propia actualización: trae 3 hotfixes más (355–357: llaves de Power BI y Google API pasan a
texto cifrado), más correcciones de seguridad y **toca archivos nuestros** (check-in de VidAventura en `RockWeb/Blocks/CheckIn/`,
`RegistrationEntry`, `Login`, `RegistrationService`, `TransactionList`, `ControlsController`), así que pide su propio
merge y pruebas de check-in. Volver a revisar justo antes de armar el kit (paso del §5).

Base probada: la checklist de la 19.8.1 (`../upgrade-19.8.1/CHECKLIST_PRODUCCION_19.8.1.md`), que funcionó, y sus
lecciones (`../GUIA_PROXIMO_UPGRADE.md` §4).

---

## 1. Qué cambia en producción

| Pieza | Qué hace | Riesgo |
|---|---|---|
| **Rock 19.9.0** | 115 correcciones de seguridad. **0 migraciones del core**; 11 hotfixes del plugin «Rock» (296 → 307 filas) que corren solos al arrancar. No borra archivos de `RockWeb` respecto de la 19.8.1. No trae paquetes NuGet nuevos | Bajo (ver pruebas locales) |
| `web.config` | **No cambia**: la plantilla de la 19.9.0 es idéntica a la de la 19.8.1. Se queda el de prod | Ninguno |
| **Reservas especiales** (commit `664449eae8`) | Reserva normal + una por cada fecha especial; «Aparece en la app desde» | Medio: toca la BD (abajo) |
| **Plantilla de horarios guardada** (2026-12-03) | «Editar plantilla» en Configuración Domingos → Semana normal (agregar/quitar horarios, capacidad, visible en la app), guardada por sede; un solo día por horario al aplicar; la puerta acepta sola los horarios de la plantilla | Bajo: sin script. Hasta que alguien pulse «Guardar plantilla» todo sigue con la lista del bloque |
| **Trabajo nocturno de cupos** (2026-12-03, dentro de `Rock.Blocks.dll`) | Job «Reservas: crear cupos de las próximas semanas»: cada noche crea **solo los cupos que faltan** de las próximas 8 semanas, y solo en las sedes con plantilla guardada. No cambia capacidades, no reactiva, no desactiva ni borra | Bajo: sin script. **No existe ni corre hasta que se crea a mano después de la ventana (F3b)**; se crea inactivo y se prueba con «Ejecutar ahora» |
| `TestCybersource.ascx` | Bloque de prueba de pagos (páginas 850/851) que no compila desde la 19: se **mueve** a la carpeta de respaldo, no se borra | Bajo |

### Qué cambia en la BD de producción (nada de datos de personas se borra)

| Cambio | Origen | Detalle |
|---|---|---|
| 2 columnas nuevas (`SundayServiceSlot.AppVisibleFromDate`, `SundayServiceReservation.SpecialDate`) | Script de reservas | NULL en todo lo existente; no reescribe la tabla |
| `SpecialDate` en las reservas de servicios especiales que ya existan | Script de reservas | Solo pone la fecha; no cambia ni borra reservas |
| Índice único de reservas activas: `(PersonAliasId)` → `(PersonAliasId, SpecialDate)` | Script de reservas | Es un **índice**, no datos. Se crea el nuevo antes de quitar el viejo |
| `sp_SundayServiceReservationConfirm` | Script de reservas | Reemplaza solo dentro del mismo grupo; el resto idéntico al actual |
| Ajuste `com.vidareal.QREVENT.SundayServiceTemplate` (1 fila nueva en `Attribute`) y, si se crea un horario desde la pantalla, 1 fila nueva en `Schedule` | El primer «Guardar plantilla» (después de la ventana, no en ella) | Solo inserta. Nunca modifica ni borra horarios, cupos ni reservas |
| 1 fila nueva en `Attribute` («Semanas adelante» del trabajo de cupos) | Rock, sola, la primera vez que alguien abre el detalle de un trabajo programado con el DLL nuevo (lo hace con los atributos de todas las clases de trabajo) | Solo inserta la definición del ajuste; sin el trabajo creado no tiene efecto |
| 1 fila nueva en `ServiceJob` (y su valor de atributo) y, cada noche, filas nuevas en `SundayServiceSlot` | El trabajo nocturno de cupos, creado a mano en F3b (después de la ventana, no en ella) | Solo inserta cupos que no existen (hay índice único y guarda `NOT EXISTS`). Nunca modifica ni borra cupos ni reservas |
| 11 hotfixes de Rock | Rock 19.9.0 | Corrigen permisos y plantillas Lava de Rock. **El único que borra filas es el 341:** quita hasta 3 reglas de permiso «All Users» que Rock sembró en la API de etiquetas (corrección de seguridad de Spark; nada propio usa esa API). El preflight las cuenta antes |

Todo queda en el respaldo completo del paso C3.

---

## 2. Medios de emergencia (todos probados en local el 2026-12-03)

| Nivel | Cuándo | Qué se hace | Pérdida de datos | Tiempo | Probado |
|---|---|---|---|---|---|
| **E1 — Reversa parcial de reservas** | Solo fallan las reservas nuevas | `QREVENT_SundayService_ReservasEspeciales_REVERSA.sql` (vuelve el SP anterior) + reciclar el app pool. El DLL detecta el SP viejo y vuelve solo a «una reserva por persona» | **Ninguna** | 5 min | Sí: aplicar → 43/43 pruebas → reversa → reaplicar → 43/43, sobre una copia de prod |
| **E2 — Volver a la 19.8.1 (archivos + BD)** | Falla la 19.9.0 (check-in, pagos, inicio de sesión) y no se arregla en 30 min | Restaurar `RockWeb` del respaldo C4 **y** la BD del respaldo C3 (`19.9.0_reversa_restaurar_bd.sql`). Siempre juntos | Lo guardado desde C9 | 30–45 min | Sí: respaldo (35 s) y restauración (15 s) de una BD de 7 GB; el estado quedó idéntico |
| Kit anterior de respaldo | — | La rama `Produccion_RockRMS_VidaReal_v19.8.1` + tag `vidareal-prod-20261127` = código de prod actual | — | — | — |

> **Por qué E2 restaura también la BD:** la 19.9.0 aplica hotfixes a la BD y no se ha probado la 19.8.1 corriendo sobre
> una BD con esos hotfixes. Mientras no se pruebe en local (pendiente P5), la vuelta atrás es siempre archivos + BD.

---

## 3. Fase P — Pruebas en local (antes de todo)

| # | Prueba | Estado |
|---|---|---|
| P1 | Pruebas locales de la 19.9.0 (boletería, inscripción, check-in iPad + etiquetas, Check-in Manager, reservas, páginas propias, llaves REST, Wallet) | Hecho 2026-12-02 (`PRUEBAS_LOCALES_19.9.0.md`) |
| P2 | Reservas especiales: integración SQL `Dev Tools/Sql/Tests/QREVENT_ReservasEspeciales_Pruebas.sql` | **43/43** |
| P3 | Unitarias `Rock.Tests.VidaReal` (MSTest, fuera de `Rock.sln`) | **153/153** el 2026-12-03 contra el `Rock.Blocks.dll` de `RockWeb\Bin` (incluye el job de cupos); **153/153 otra vez el 2026-12-04 contra el build del kit** |
| P3b | Trabajo nocturno de cupos en el sitio local (`Rock19Test`): desplegar el DLL, crear el trabajo inactivo, «Ejecutar ahora» y revisar el resultado y los cupos creados (mismos pasos que F3b) | ✅ 2026-12-03 (Claude): ver `PRUEBAS_LOCALES_19.9.0.md` |
| P4 | Humo HTTP `19.9.0_humo.ps1` y de BD `19.9.0_humo_bd.sql` | 14/14 y 12 OK |
| P5 | Ensayos de emergencia: respaldo, restauración, reversa parcial | Hecho 2026-12-03 |
| P6 | **Pruebas manuales de Fredy con iPad e impresora real** contra el sitio local por la red (`http://<IP de la PC>:6229/checkin`; GUIA_PROXIMO_UPGRADE lección 50) | ✅ 2026-12-04 (Fredy: «funcionó bien»), con el código final del día en el sitio local (incluye Check-in Manager y Family Hub) |
| P7 | Revisión de código independiente (segundo agente) | Hecha 2026-12-02; **repetida sobre el diff final el 2026-12-04**: hallazgos corregidos y probados (abajo) |

**P7 sobre el diff final (2026-12-04).** Un segundo agente revisó, sin ver mis conclusiones, todo lo que cambia de
`Produccion_RockRMS_VidaReal_v19.8.1` a la rama y las herramientas de la ventana. Cada hallazgo se comprobó antes de
corregirlo; los que no se confirmaron no se tocaron (p. ej. el índice `UX_SundayServiceSlot_Unique` sí existe en la copia
de prod y `db_owner` alcanza para `OBJECT_DEFINITION`). Corregido y probado en local:

| Dónde | Qué pasaba | Qué se hizo | Prueba |
|---|---|---|---|
| Escáner de reservas (`ReservationScanner.cs`) | Si se quita un horario de la plantilla, sus fechas ya creadas siguen activas y la app las ofrece («Quitar no borra fechas ni reservas»), pero la puerta las rechazaba («no es de esta puerta») | La puerta recibe también los horarios de la categoría «Service Times», donde «Editar plantilla» crea los horarios; siempre solo de su sede | En `Rock19Test` el filtro nuevo solo suma el horario 60 (sin fechas futuras); P3 153/153, P4 14/14 |
| 5 bloques (`SundayServiceCapacityAdmin`, `ReservationScanner`, `CelebremosQrCheckIn`, `qrScanner`, `ticketScanner`) | Mensajes dinámicos sin `notranslate`: el Traductor los congela o los «corrige» (trampa 4) | `<span class="notranslate">` en avisos, resumen de «Generar», advertencias y errores | Bundles regenerados (12-04 11:58) con el `notranslate` |
| `19.9.0_respaldo_bd.sql` | Correrlo otra vez **después** de C8/C10 (flecha arriba, «por si acaso») reemplazaba con `INIT` el único respaldo bueno, y la reversa restauraba el estado ya actualizado diciendo OK | **Candado de estado:** se niega si la BD ya no está como en A5 (migración core posterior, más de 296 de plugin «Rock» o ya con `SpecialDate`) | Se niega en `Rock19Test` (307, «sí») y pasa en BD de antes; respaldo completo OK en una BD desechable |
| `19.9.0_reversa_restaurar_bd.sql` | Si una restauración se cortaba, `Rock18` quedaba en RESTORING y la siguiente corrida fallaba en `ALTER DATABASE` y **no restauraba** | El `ALTER … SINGLE_USER` va aparte y solo si está en línea; el `RESTORE … REPLACE` se intenta siempre; el estado final se lee sin romper la fila de resultado | En una BD desechable: desde RESTORING → «OK … restaurada»; desde ONLINE → igual |
| `Invoke-SqlDesdeWeb.ps1` | La salida se escribía solo al final; dos corridas en el mismo minuto se pisaban; con errores SQL decía «LISTO» en verde y salía con 0 | Escribe cada línea al momento; nombre con segundos; con errores SQL: «TERMINÓ CON ERRORES SQL» en rojo y código 2; `-Salida` relativa se resuelve bien | Archivo leído a mitad de un `WAITFOR` ya con las líneas; candado → código 2 |
| `19.9.0_preflight_bd_prod.sql` | El bloque 4 dejaba 2 errores SQL en prod (sin permiso, ya sabido) y «sesiones» daba 0 aunque hubiera conexiones (sin `VIEW SERVER STATE` solo se ve la propia) | Bloque 4 en `TRY/CATCH` con un aviso; la columna se llama `SesionesVisibles_NoConfiable` | Con un usuario sin permisos el `CATCH` atrapa el fallo y sigue; local en 0 errores |
| `New-KitUpgrade.ps1` | El kit 19.9.0 llevaba la reversa de la 19.8.1 (sin candado: restauraría la BD del 27-nov); si `git diff` fallaba armaba un kit incompleto; un archivo movido dejaba la ruta vieja en el servidor sin aviso | Con `-Version 19.9.0` ya no lleva respaldo, reversa, preflight ni scripts de BD de la 19.8.1 (sí `19.8.1_linea_base.sql`, que usa C9); se detiene si git falla o la base no existe; `--no-renames` (un movido cuenta como borrado y lo detiene) | Kit rearmado (§5) |

Quedan como riesgo aceptado, anotados donde aplican: otra conexión podría tomar la BD entre `SINGLE_USER` y el
`RESTORE` (por eso el sitio va detenido: E2.1); E1 cancela también la reserva especial de quien tenga dos (E1); el
candado de 8 h de la reversa (E2.2).

---

## 4. Fase A — Revisar producción (solo lectura, con el sitio arriba; días antes)

Carpeta de trabajo en el servidor web: `C:\upgrade-19.9.0\` (**nunca** el disco temporal `D:`). Copiar desde
`\\tsclient\C\...` la carpeta `herramientas\` del kit.

- [x] **A1. Diagnóstico del servidor:** `Get-DiagnosticoServidor.ps1 -ConInventario`. Claude compara contra el del 24/27-nov:
      DLLs del fork, plugins, hashes de llaves, espacio en disco, archivos de `App_Code`.
      **Hecho 2026-12-04 09:34 — en verde.** Los 3,556 archivos del kit 19.8.1 idénticos en el servidor; nada de RockWeb
      cambió después del 27-nov 23:36 (`web.config` de F1); `App_Code`, `Plugins`, `Webhooks` y Rock Shop iguales al
      24-nov (A1b sigue valiendo); los 380 archivos que faltan son exactamente los de `quitar_del_servidor.txt`; llaves
      y `web.config` iguales; `C:` 172.3 GB libres (limpieza del 2026-12-02); kiosco VidAventura con su CSS y
      `.nocompile` (el kit 19.9.0 no toca `Themes`). **Errores ASP.NET (Id 1309)**, revisados uno por uno con un resumen
      sin datos personales (30 días, 171): ninguno de código propio. Nuevo desde la 19.8.1: 25 de
      `CheckInContextSetter` (Check-in Manager) — fallo de Rock cuando la dirección trae `CampusId`/`LocationId`/
      `ScheduleId`: redirige y la página carga bien (reproducido en local), pero deja el error; sigue igual en 19.9.0,
      19.10 y 20.1 (Rock lo corrigió solo en develop, `options.Campuses?.Count`; **la misma línea quedó en la rama
      19.9.0 el 2026-12-04**, probada en local: ver `Rock.Blocks/CHANGES.md`). El resto: escaneos de bots (`.env`,
      `trace.axd`, `index.php`), enlaces rotos de `GetImage.ashx` y Lava sin procesar en un enlace (ya estaban antes),
      2 de `RockPage.OnSaveStateComplete` (core, raros; mirarlos en A2), 1 de LMS (core) y 1 de `EditFamily` del kiosco
      (viene de la 18.1, sin arreglo en Rock: la familia sí se guarda, el kiosco muestra error al seguir al check-in).
- [x] **A1b. Lo que solo existe en prod, probado con la 19.9.0 en local** (lección 3; hecho 2026-12-04 con las muestras
      del 24-nov, `muestras_prod_20261124_1513.zip` del paquete privado): `App_Code` de prod (`GetMinePass.cs`,
      `GetMinistryPass.cs`, `WhatsAppSms.ashx.cs` viejo), los 2 `.ashx` de pases, las DLLs del Rock Shop de prod y las
      viejas, y los plugins Apollos, Asistencia y MinistryPass. **El sitio arrancó** (si `App_Code` no compilara, no
      levanta nada), los handlers responden lo esperado sin parámetros, MinistryPass (lista y detalle) y Apollos cargan,
      0 excepciones nuevas. Local restaurado. **Si A1 muestra que algo de `App_Code`, `Plugins` o el Rock Shop cambió
      en prod después del 24-nov**, correr `Get-MuestrasProd.ps1` y repetirlo antes de la ventana.
- [x] **A2. Cómo se ha portado prod desde la 19.8.1:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_revision_prod.sql`
      (errores, jobs, check-ins, reservas, pagos y comunicaciones antes y después del 27-nov). Es la **línea base** para
      comparar después de la 19.9.0. **Hecho 2026-12-04 09:58** (20 s, 0 errores SQL, línea base `MaxExc` 1791608): versión
      y migraciones OK (19.8.1, core 774, plugins iguales); jobs OK (95 a tiempo; 3 ya fallaban antes: Calculate Metrics,
      Update Persisted DataViews y Renew Certificates, más «Tag Padre de Familia» sin su data view); check-in, reservas
      (sin holds colgados, contadores cuadran), pagos y comunicaciones en su ritmo normal. Dos REVISAR: la página 642
      (Room Manager = el error de Check-in Manager de A1, ya corregido en la rama) y 21 tipos de error nuevos, casi todos
      de un solo día y sin página → **A2b**.
- [x] **A2b. De dónde vienen los errores nuevos de A2:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_revision_detalle.sql`
      (solo lectura; copiar el archivo nuevo a `C:\upgrade-19.9.0\herramientas\`). **Hecho 2026-12-04 10:15 — ninguno
      lo causó la actualización ni rompe algo:**
      - `ExcelTableHtml`: workflow «La Bienvenida correos de Seguimiento Ilumina» (lunes 08:00). Con
        `EnableServerModelValidation` = false Rock solo **registra** «may not contain HTML tags» y guarda: la corrida del
        30-nov **terminó** (igual que las 2 anteriores). Si algún día se activa esa validación, antes marcar *Allow HTML*
        en ese atributo Memo o el workflow fallará.
      - Correo inválido (4 → 21): **Family Hub** (página 994 «Actualización Mi Familia», bloque propio) guarda la persona
        sin validar el correo; con uno mal escrito la persona ve un error y el familiar no se guarda. Ya pasaba en la
        18.1; subió con el tráfico de la campaña (124 → 533 visitas/día). **Corregido en la rama el 2026-12-04**
        (valida antes de guardar y avisa en español; `Rock.Blocks/FamilyHub/CHANGES.md` §9, probado en local): llega
        a prod con el kit de la 19.9.0 (DLL + bundle de FamilyHub).
      - Lava del 1-dic (11:14–17:05, `/MyAccount` y el probador de Lava; `{{ row.Date | 'MM/dd/yyyy' }}`, consultas a
        `LearningClass`, `CurrentPerson | Campus`) y el NullReference de Enroll (LMS): alguien armando plantillas y
        cursos ese día; no se repitió.
      - Bloqueos del domingo 29-nov: job «Populate Interaction Session Data» en la hora pico (vuelve a correr solo) y 1
        de concurrencia.
      - Ya estaban antes: «Nullable object» en `FinancialPaymentDetail.PostSave` (core; `transaction.BatchId.Value` con
        transacciones sin lote: el pago se guarda y solo falta la línea del historial del lote, ~1 por transacción),
        `DeletePendingTransaction` de Dar (8 → 6), aviso de Apple Wallet «What changed?» (1 → 4, la noche de la
        ventana), enlaces `GetImage.ashx%3F…` y robots.
- [ ] **Aparte del upgrade (Fredy, en el servidor):** el certificado https de `q.vidareal.tv` (dominio corto de los QR)
      **vence el 2026-12-28**; el de `personas.vidareal.tv` vence el 2027-02-27 (revisado desde la PC el 2026-12-04). Los
      certificados no los renueva Rock: el job «Renew Certificates» del plugin ACME nunca ha tenido éxito (su único
      certificado está mal configurado). Revisar en *Certify The Web* del servidor que `q.vidareal.tv` se renueve.
      **Revisado 2026-12-04 (desde la PC, solo lectura):** los dos son de **Let's Encrypt (gratuito, 90 días; no se
      paga)**. El de `personas` se renovó solo el 2026-11-29; el de `q` es del 2026-09-29.
      **Revisado en Certify The Web con Fredy (2026-12-04 13:35): no hay problema.** El certificado de `q` (último
      2026-09-29, vence 2026-12-28) tiene **renovación automática activa**, sin errores, y Certify la tiene programada
      para el **2026-12-05** (73 % de su vida). Cada certificado sigue su propio calendario; mi suposición de que «ya
      debía» renovarse era equivocada. Certify maneja 3 certificados, los 3 sanos. **El lunes, en R:** comprobar desde
      la PC que `q.vidareal.tv` ya vence en marzo de 2027; si no, ver el motivo en Certify (queda tiempo hasta el 28-dic).
      Aparte: Certify es la «Community Edition» sin licencia; su fabricante pide comprar una clave para uso en
      organizaciones (los certificados de Let's Encrypt siguen siendo gratis). Decisión de Fredy/TI, no urgente. Hay
      una versión nueva del programa (7.5.0, instalada 6.0.13): no actualizar antes de la ventana.
- [x] **A3. Preflight:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_preflight_bd_prod.sql`. Todos los bloques en OK
      (el 12b dice cuántas reglas borrará el hotfix 341: anotarlo). **Hecho 2026-12-04 10:26 — en OK:** SQL Server 2022
      Standard (16.0.4230.2); `Rock18` en compatibilidad 160, SIMPLE, en línea; datos 8,115 MB usados de 20,680, log 67
      de 1,032; respaldo automático diario a las 12:39 (~8.1 GB, no COPY_ONLY); migraciones core 774 y de plugins
      completas; reservas como se espera antes de C8 (sin la tabla de especiales; 880 reservas activas, 0/0/0
      inconsistencias); bloques de TestCybersource en las páginas 850/851; 186 check-ins ese día, 0 holds. **12b: el
      hotfix 341 borrará 3 reglas** (comparar en D). **12: puede respaldar y restaurar** (dbcreator + db_owner).
      **Bloque 4 sin permiso** (`VIEW SERVER PERFORMANCE STATE`, errores SQL 300/297; igual que en la 19.8.1): el
      espacio en disco del servidor SQL no se ve desde aquí, lo confirma el ensayo A5 (desde el 2026-12-04 el bloque 4
      avisa en vez de dar error). Bloque 13: solo el horario 60 «Mega Sport Camp» repite lunes a viernes. **Corregido
      el 2026-12-04 con Fredy:** ese horario es del check-in de VidAventura sin reserva, no de reservas de domingo; no
      debe estar en la lista de reservas → ver **A7**.
- [x] **A4. Llaves REST:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_llaves_rest.sql` (las que la 19.9 dejaría de aceptar).
      **Hecho 2026-12-04 10:27 — en OK:** 4 llaves, 0 sin confirmar, 0 bloqueadas, 0 inactivas: la 19.9 no rechaza ninguna.
- [x] **A5. Ensayo del respaldo:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_respaldo_bd.sql` con el sitio arriba
      (COPY_ONLY: no afecta los respaldos automáticos). Debe decir «OK: respaldo de esta corrida, con checksum». Da el
      tiempo real y confirma espacio y permisos. **Hecho 2026-12-04 10:48 — OK** (hashes de los 2 archivos verificados
      antes): **55 s**, 8,135 MB → **1,946 MB** comprimido, con checksum, no dañado, y esta vez **RESTORE VERIFYONLY sí
      corrió: «el archivo es válido»**. Confirma que hay espacio en la carpeta de respaldos del servidor SQL para el
      `.bak` de la 19.8.1 más este (lo que el bloque 4 de A3 no pudo ver). Estado respaldado: última migración core
      `202605122315282_UpdateExistingToCoreAzureBlobStorageProvider`, 296 migraciones de plugin «Rock», sin el script de
      reservas especiales. El archivo `Rock18_antes_19.9.0.bak` queda en el servidor SQL; C3 lo reemplaza en la ventana
      (la reversa se niega con uno de más de 8 h, así que este ensayo nunca se usará por error).
- [x] **A6. Claude revisa A1–A5 y da el ir / no ir** por escrito. **2026-12-04 — prod: IR.** Criterios 1–4 en verde
      (A1–A5); 6–7 se deciden al fijar la fecha; 9 decidido. **Falta antes de armar el kit:** ~~P6 (pruebas de Fredy con iPad
      e impresora)~~ (hecho 2026-12-04), ~~repetir la precompilación de `RockWeb`~~ (hecho 2026-12-04 después de los cambios de Check-in
      Manager y Family Hub: 0 errores, 45 advertencias, 521 páginas/controles), ~~§5 kit, P3/P4~~ (hecho 2026-12-04), ~~P7 sobre el diff final~~ (hecho 2026-12-04; kit rearmado). Si pasan más de ~7 días
      hasta la ventana o alguien despliega algo en prod, repetir A1 y A3 (la revisión R de la ventana los repite de todos modos).
- [x] **A7. Sacar el horario 60 «Mega Sport Camp» de las reservas** (**hecho 2026-12-04 13:23**, ver B3) (decidido con Fredy el 2026-12-04; se puede hacer
      **ya, en la 19.8.1**, no depende de la ventana). Ese horario es para el **check-in de VidAventura sin reserva**
      (lo usan 33 ubicaciones de check-in), no un servicio de domingo ni un especial; estaba en la lista de horarios de
      los dos bloques de reservas. En la copia local de prod:
      | Bloque | Página | Atributo «Allowed Schedule Ids» hoy | Dejar |
      |---|---|---|---|
      | 2032 «Sunday Service Capacity Admin» | 862 «Configuración Domingos» | `1,3,4,28,30,34,60` | `1,3,4,28,30,34` |
      | 1606 «Reservation Scanner» | 863 «Domingos Scanner» | `1,3,4,28,30,34,35,60` | `1,3,4,28,30,34,35` |
      1. Fredy abre la configuración de cada bloque en prod y **confirma que el valor sea el de la tabla** antes de
         cambiarlo (si no coincide, quitar solo el `60` y avisar). Guardar.
      2. **No tocar el horario 60** (el check-in lo usa) ni borrar sus 96 cupos viejos (24-ago a 27-nov, Punto Ilumina
         Z.10) ni sus 49 reservas: son historia; ninguna fecha futura ni reserva activa.
      3. Comprobar: Configuración Domingos ya no lista «Mega Sport Camp»; el check-in de VidAventura sigue igual.
      Efecto en la 19.9.0: «Editar plantilla» arranca de la lista del bloque, así que el campamento ya no aparece (F3
      solo lo comprueba). El cambio del escáner de P7 (horarios de «Service Times») también incluiría el 60, pero sin
      fechas futuras no tiene efecto.

### Criterios de ir / no ir (todos)

| # | Criterio |
|---|---|
| 1 | Preflight en OK (bloques 6, 7, 8, 9, 12) |
| 2 | Revisión de prod sin errores nuevos sin explicar desde el 27-nov |
| 3 | El ensayo del respaldo dio OK y la cuenta puede respaldar **y restaurar** (bloque 12) |
| 4 | Diagnóstico sin DLLs del fork distintas a las del kit del 27-nov (nadie desplegó algo aparte) |
| 5 | P2–P6 en verde |
| 6 | Fuera de horario: no sábado noche ni domingo; sin check-in ni venta grande en curso. **Antes del 18-dic** (la Navidad abre reservas). **Fecha: lunes 2026-12-07 a las 8:30** (Fredy, 2026-12-04; el Mega Sport Camp terminó el 4-dic, sin check-in ese lunes) |
| 7 | Fredy disponible ~2 h seguidas con acceso al servidor web |
| 8 | Precompilación completa de `RockWeb` con 0 errores y A1b en verde (hechos 2026-12-04; repetir la precompilación si cambia código antes del kit) |
| 9 | Jobs apagados durante la ventana: **decidido por Fredy (2026-12-04), opción (b)** — pasos C7 y D8 |

> **Jobs durante la ventana (decidido por Fredy Ramirez, 2026-12-04: opción b).** En la 19.8.1 el `web.config` nuevo
> traía `RunJobsInIISContext=False` y los jobs no corrieron hasta dar el upgrade por bueno (CHECKLIST 19.8.1, F1). En la
> 19.9.0 el `web.config` no cambia: sin hacer nada quedaría en True y los ~95 jobs (correos, WhatsApp, Odoo,
> recordatorios) correrían desde C10, mientras se verifica, y si después hubiera que usar E2 lo enviado no se deshace.
> Por eso: **False en C7** (sitio detenido y **después** del respaldo C4, para que el respaldo guarde el True original:
> si se usa E2, los jobs vuelven solos a True) y **True en D8**, al dar el upgrade por bueno. Mismo script que F1 de la
> 19.8.1; en los dos cambios se comprueban las 4 llaves.

---

## 5. Kit (en la PC, después del último commit)

0. Revisar otra vez si salió la 19.10 (`git ls-remote --tags upstream` y la página de versiones de Rock). Si salió,
   Fredy decide: seguir con la 19.9.0 en la fecha prevista (recomendado si faltan menos de 2 semanas para el 18-dic) o
   pasar a la 19.10 con su propio merge y pruebas.
1. Repo limpio en la rama de la actualización; `"Dev Tools\Build\build-all.ps1" -FullObsidian` (+ `npm run build` en
   `Rock.JavaScript.Obsidian.Reporting`); P3 y P4 otra vez contra ese build. **`build-all.ps1` no refresca**
   `Plugin.OdooEventSale`, `Plugin.EpayVisanetGateway` y `Plugin.CybersourceInlineRestGateway` `\Dependencies\Rock*.dll`:
   si el core cambió de versión, copiarlas de `RockWeb\Bin` y volver a correr `build-all.ps1 -SkipCore` (hecho para la
   19.9.0 el 2026-12-04; los 8 plugins quedan referenciando Rock 19.9.0).
2. `.\"Dev Tools\Upgrade\New-KitUpgrade.ps1" -Destino ..\kit_19.9.0_<fecha> -Base Produccion_RockRMS_VidaReal_v19.8.1 -Version 19.9.0`
   (sin `-Version 19.9.0` el LEEME diría 19.8.1 y traería la lista de retiro de la 19.8.1, que aquí no aplica)
   (fuera del repo; deja `MANIFIESTO_SHA256.csv`, `LEEME.txt` y `herramientas\` con todo lo de este plan).
3. Claude revisa la lista del kit: solo DLLs del fork y de plugins, bundles y archivos versionados cambiados; **sin**
   `web.config`, connection strings, `Content`, `Cache` ni DLLs del Rock Shop.

**Rearmado 2026-12-04 12:11 después de P7 — `kit_19.9.0_2026-12-04_P7`** (commit del kit **`55439dcdcf`**; **este es
el que va al servidor**). Contra el anterior cambian exactamente 12 archivos: `Rock.Blocks.dll`/`.pdb` y los 5 bundles
de P7 con su `.map`; contra el kit 19.8.1 las mismas cifras de abajo (3,029 iguales, 187 cambian, 15 nuevos, nada se
borra). `herramientas\` con 20 archivos (sin respaldo, reversa, preflight ni scripts de BD de la 19.8.1). Precompilación
de `RockWeb` repetida con este `Rock.Blocks.dll`: 0 errores, 45 advertencias, 521 páginas/controles. El anterior quedó
renombrado `kit_19.9.0_2026-12-04_OBSOLETO_antes_P7` (no usar; se puede borrar).

**Hecho 2026-12-04 11:27 — `kit_19.9.0_2026-12-04`** (en `Documents\GitHub\`, junto al de la 19.8.1), commit del kit
**`c5b563dc05`** (el código es el de `5186d80c62`; el último commit solo tocó el script del kit). 3,231 archivos, 530 MB,
`herramientas\` con 26 archivos.
- Paso 0: no hay 19.10 estable (la línea 19 termina en 19.9.0; existen 20.x/21.x alpha y pre). Se sigue con la 19.9.0.
- Paso 1: core y 8 plugins con 0 errores (11:14–11:17); Obsidian, Obsidian.Blocks y Obsidian.Reporting con 0 errores de
  TypeScript. `build-all.ps1 -FullObsidian` se cortó en el paso 3 solo porque lo lancé con `*>&1` (un aviso de npm en
  stderr + `ErrorActionPreference = Stop` en PowerShell 5.1): los 3 `npm run build` se corrieron luego desde bash.
  `obsidian-core.js` y `obsidian-vendor.js` conservan fecha del 19-nov porque webpack no reescribe un archivo idéntico:
  mismo SHA256 en `dist`, `RockWeb` y el kit 19.8.1 (su fuente no cambió). **P3 153/153** con este `Rock.Blocks.dll`;
  **P4** HTTP 14/14 y BD 12 OK (el único REVISAR es el aviso de la prueba P3b del 3-dic en local).
- Paso 3, comparado contra el manifiesto del kit 19.8.1 (= prod, por A1): **3,029 iguales, 187 cambian, 15 nuevos en el
  kit**. Cambian: 71 de `Bin` (DLLs y pdb del fork y de los 8 plugins, más `DotLiquid` de upstream; ninguna del Rock
  Shop), 52 bundles de `Obsidian`, 59 de `Blocks`, 4 de `App_Code`, `Webhooks\TwilioSms.ashx`. Los 15 «nuevos» ya están
  en el servidor (en git son todos `M`: no cambiaron de la 18.1 a la 19.8.1 y por eso no iban en ese kit). `App_Code`
  compila (precompilación del 4-dic). Los 340 del kit 19.8.1 que no vienen aquí no cambiaron entre prod y la 19.9.0. No
  se borra nada (0 `D` en git); `web.config` idéntico a prod.

---

## 5b. Fase B — Preparar y avisar (antes de la ventana; agregado 2026-12-04 desde la CHECKLIST de la 19.8.1)

**Fecha de la ventana: lunes 2026-12-07** (decidido por Fredy Ramirez el 2026-12-04; cumple el criterio 6: no es fin
de semana y es antes del 18-dic). Hora: la fija Fredy, fuera de horario y sin check-in ni venta grande en curso.
**Hora propuesta por Fredy: 8:30** (2026-12-04). **Choque con el check-in de VidAventura** (revisión A2, solo
conteos): los lunes hay 129–239 check-ins entre ~07:30 y ~14:45 (último: 14:44, 13:59, 14:17), casi todos temprano (el
viernes 4-dic: 189 a las 09:57). Recomendación de Claude: **lunes 15:00** (después del último check-in; ~3 h hasta las
18:00, y E2 se puede decidir el mismo día). Si se queda a las 8:30, el check-in de ese lunes va en papel con el
ministerio avisado. **Decisión final de Fredy (2026-12-04): lunes 2026-12-07 a las 8:30.** Esos check-ins de entre
semana eran del Mega Sport Camp (horario 60, lunes a viernes), que **terminó el viernes 2026-12-04**: el lunes ya no
abre check-in de VidAventura. Igual, en B6 (antes de C1) se confirma que ningún kiosco esté en uso. Con el respaldo C3
hacia las 8:40, el candado de 8 h de la reversa deja decidir E2 hasta ~16:40 de ese día.
Todo lo de esta fase se deja hecho el **viernes 2026-12-04**. **Desde ahora no se cambia código en la rama** (si cambia,
hay que rearmar el kit: lección 18).

- [x] **B1. Copiar el kit al servidor** (no toca `RockWeb` ni el sitio; ~530 MB). En PowerShell del servidor web:
  ```powershell
  robocopy "\\tsclient\C\Users\Servr local Rock RMS\Documents\GitHub\kit_19.9.0_2026-12-04_P7" "C:\upgrade-19.9.0\kit_19.9.0_2026-12-04_P7" /E /R:1 /W:1 /NP
  $k='C:\upgrade-19.9.0\kit_19.9.0_2026-12-04_P7'; $m = Import-Csv "$k\MANIFIESTO_SHA256.csv"
  $mal = $m | Where-Object { (Get-FileHash -LiteralPath (Join-Path "$k\RockWeb" $_.Ruta) -Algorithm SHA256).Hash -ne $_.SHA256 }
  "archivos: $($m.Count)  distintos: $(@($mal).Count)"; $mal | Select-Object -First 20 Ruta
  ```
  `robocopy` con código 0–7 = bien. Debe decir **`archivos: 3231  distintos: 0`**.
  **Hecho 2026-12-04 13:12 — en verde:** robocopy código 1, 3,253 archivos copiados (3,231 de `RockWeb` + 20
  herramientas + manifiesto + LEEME), 0 fallidos; verificación `archivos: 3231  distintos: 0`. **Tardó 47 min** por la
  unidad del Escritorio remoto (~13 MB/min): el lunes ya no se copia nada por ahí.
- [x] **B2. Herramientas del servidor = las del kit** (lo que pedía el paso R; se adelanta):
  ```powershell
  Rename-Item 'C:\upgrade-19.9.0\herramientas' 'herramientas_antes_P7'
  Copy-Item 'C:\upgrade-19.9.0\kit_19.9.0_2026-12-04_P7\herramientas' 'C:\upgrade-19.9.0\herramientas' -Recurse
  $a = Get-ChildItem 'C:\upgrade-19.9.0\kit_19.9.0_2026-12-04_P7\herramientas' -File | Get-FileHash | Select-Object @{n='N';e={Split-Path $_.Path -Leaf}}, Hash
  $b = Get-ChildItem 'C:\upgrade-19.9.0\herramientas' -File | Get-FileHash | Select-Object @{n='N';e={Split-Path $_.Path -Leaf}}, Hash
  "kit: $(@($a).Count)  servidor: $(@($b).Count)"; Compare-Object $a $b -Property N, Hash
  "reversa vieja presente: $(Test-Path 'C:\upgrade-19.9.0\herramientas\19.8.1_reversa_restaurar_bd.sql')"
  ```
  Debe decir `kit: 20  servidor: 20`, ninguna línea de `Compare-Object` y `reversa vieja presente: False`.
  **Hecho 2026-12-04 13:16 — en verde:** exactamente eso. La carpeta anterior quedó como `herramientas_antes_P7`.
- [x] **B3. Paso A7** (horario 60 fuera de los bloques de reservas). **Hecho 2026-12-04 13:20–13:23 por Fredy**, desde
      la configuración de cada bloque: valores de antes confirmados con captura (iguales a la copia local); bloque 2032 →
      `1,3,4,28,30,34` (la plantilla de «Configuración Domingos» ya muestra solo los 6 horarios de siempre, sin «Mega
      Sport Camp»; no se pulsó «Aplicar plantilla») y bloque 1606 → `1,3,4,28,30,34,35` (confirmado
      por Fredy reabriendo la configuración; el escáner sigue con «Próximo: Sábado 19:00 h»).
- [x] **B4.** (Hecho por Fredy el 2026-12-04, aviso para las 8:30.) Avisar al equipo que `personas.vidareal.tv` estará **fuera de línea ~3 h** el lunes a la hora elegida
      (ventana, verificación y una reversa si hiciera falta): no funcionarán check-in, Dar, boletos ni inscripciones.
      El ministerio de check-in con su respaldo en papel si hubiera actividad.
- [x] **B5. El iPad de la prueba P6 apunta otra vez a prod** (hecho por Fredy el 2026-12-04) (la app Rock Check-in quedó apuntando a la PC de
      desarrollo el 2026-12-03): si no, el check-in real del Mostrador falla.
- [x] **B6.** El lunes, antes de C1: confirmar que ningún kiosco de check-in esté en uso. **Hecho 2026-12-07** (Fredy:
      ningún kiosco activo).
- [x] **Aparte (no es parte de la ventana):** certificado de `q.vidareal.tv` (ver A, «Aparte del upgrade»). Es de
      Let's Encrypt, **gratuito**. **Revisado 2026-12-04:** sin problema, Certify lo renueva solo el 2026-12-05; se
      comprueba en R el lunes.

---

## 6. Fase C — Ventana (≈ 1 h; anotar hora de inicio y fin de cada paso)

PowerShell **como administrador** en el servidor web. RockWeb = `C:\inetpub\wwwroot`, sitio `Default Web Site`, pool
`DefaultAppPool`. Respaldo de archivos: `C:\deploy-backup\upgrade-19.9.0\`.

- [x] **R. Revisión final** (justo antes): diagnóstico rápido (sin inventario) y preflight otra vez; el kit íntegro contra
      su manifiesto (`distintos: 0`). **El kit es el código actual:** en la PC, `git diff --name-only <commit del kit>
      HEAD` solo debe listar documentos y herramientas (lección 18); si sale código, rearmar el kit.
      Certificado de `q.vidareal.tv` renovado por Certify el 2026-12-05 (Claude lo lee desde la PC: debe vencer en
      marzo de 2027; si no, no detiene la ventana, se ve aparte antes del 28-dic).
      Kit íntegro: el bloque de verificación de **B1** otra vez (`archivos: 3231  distintos: 0`).
      **Herramientas del servidor = las del kit:** se reemplazan en **B2** (el viernes); aquí solo se comprueba otra vez
      con la comparación de B2 o con esta (`<carpeta del kit>` = `kit_19.9.0_2026-12-04_P7`):
      ```powershell
      $k = '\\tsclient\C\Users\Servr local Rock RMS\Documents\GitHub\<carpeta del kit>\herramientas'; $s = 'C:\upgrade-19.9.0\herramientas'
      Compare-Object (Get-ChildItem $k -File | Get-FileHash | Select-Object @{n='N';e={Split-Path $_.Path -Leaf}}, Hash) `
                     (Get-ChildItem $s -File | Get-FileHash | Select-Object @{n='N';e={Split-Path $_.Path -Leaf}}, Hash) -Property N, Hash
      ```
      Sin salida = iguales. En particular no debe estar `19.8.1_reversa_restaurar_bd.sql` (no tiene candado).
- [x] **C1. Mantenimiento:** copiar `app_offline-template.htm` a `app_offline.htm`; comprobar desde la PC.
- [x] **C2. Detener** sitio y pool.
- [x] **C3. Respaldo de la BD:** `19.9.0_respaldo_bd.sql` → «OK … con checksum». **Sin ese OK no se sigue.** Anotar el
      «Estado respaldado».
- [x] **C4. Respaldo completo de RockWeb:** `robocopy C:\inetpub\wwwroot C:\deploy-backup\upgrade-19.9.0\RockWeb /E /COPY:DAT`
      (códigos 0–7 = bien).
- [x] **C5. Retirar `Blocks\QREVENT\TestCybersource.ascx(.cs)`**: mover a `C:\deploy-backup\upgrade-19.9.0\retirados\`.
- [x] **C6. Copiar el kit encima** (`robocopy` sin `/MIR` ni `/PURGE`) y verificar contra el manifiesto: `distintos: 0`.
      Mismos comandos que la 19.8.1 (C6 de su CHECKLIST), con el kit que dejó B1:
  ```powershell
  robocopy "C:\upgrade-19.9.0\kit_19.9.0_2026-12-04_P7\RockWeb" "C:\inetpub\wwwroot" /E /R:1 /W:1 /NP /LOG:"C:\deploy-backup\upgrade-19.9.0\copia_kit.log"
  $k='C:\upgrade-19.9.0\kit_19.9.0_2026-12-04_P7'; $m = Import-Csv "$k\MANIFIESTO_SHA256.csv"
  $mal = $m | Where-Object { (Get-FileHash -LiteralPath (Join-Path 'C:\inetpub\wwwroot' $_.Ruta) -Algorithm SHA256).Hash -ne $_.SHA256 }
  "archivos: $($m.Count)  distintos: $(@($mal).Count)"; $mal | Select-Object -First 20 Ruta
  ```
      `robocopy` 0–7 = bien; debe decir `archivos: 3231  distintos: 0`.
- [x] **C7. `web.config`: apagar los jobs y comprobar las llaves** (criterio 9). Cambia **solo** `RunJobsInIISContext`
      (guarda antes una copia; el sitio sigue detenido, no reinicia nada):
  ```powershell
  $f = 'C:\inetpub\wwwroot\web.config'; Copy-Item $f 'C:\deploy-backup\upgrade-19.9.0\web.config.antes_C7'
  $x = New-Object Xml.XmlDocument; $x.PreserveWhitespace = $true; $x.Load($f)
  $x.SelectSingleNode("/configuration/appSettings/add[@key='RunJobsInIISContext']").SetAttribute('value', 'False'); $x.Save($f)
  "RunJobsInIISContext = " + $x.SelectSingleNode("/configuration/appSettings/add[@key='RunJobsInIISContext']").GetAttribute('value')
  powershell -NoProfile -ExecutionPolicy Bypass -File C:\upgrade-19.9.0\herramientas\Get-DiagnosticoServidor.ps1 -SoloLlaves -WebConfig $f
  ```
      Debe decir `RunJobsInIISContext = False` y los mismos 4 hashes del 27-nov. (No usar *System Configuration →
      Web.Config Settings*: ese formulario reescribe además zona horaria, límites de subida, timeout y diagnósticos.)
- [x] **C8. Script de reservas especiales:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\QREVENT_SundayService_ReservasEspeciales.sql`
      → verificación `1|1|1|0|1`. Si falla, el candado del script no instala el SP; anotar el error y decidir (sin él,
      el DLL funciona con una reserva por persona, como hoy).
- [x] **C9. Línea base** con el sitio detenido: `19.8.1_linea_base.sql` (MaxTx, MaxExc, MaxOrden).
- [x] **C10. Arrancar:** quitar `app_offline.htm`, iniciar pool y sitio; abrir `http://localhost/` en el servidor. Los 11
      hotfixes corren al arrancar: **esperar; no reiniciar** mientras cargan. Si no levanta: `customErrors` oculta el
      error; verlo en `http://localhost/` desde el servidor, en `C:\inetpub\wwwroot\App_Data\Logs\`
      (`RockExceptions.csv`, `MigrationLog.csv`) y en *Visor de eventos → Aplicación* (runbook `DEPLOY_PRODUCCION.md`
      §4). Si en 30 min no levanta → **E2**.

**Resultado de la ventana (lunes 2026-12-07; Fredy en el servidor, Claude revisando cada salida). Todo en verde:**

| Paso | Hora | Resultado |
|---|---|---|
| R | antes de las 08:28 | Diagnóstico y preflight otra vez sin hallazgos; kit `archivos: 3231  distintos: 0`; herramientas del servidor = las del kit; certificado de `q.vidareal.tv` renovado por Certify (vence 2027-03-05). B6: ningún kiosco activo |
| C1 | 08:28:39 | `app_offline.htm` puesto; mantenimiento visto desde la PC |
| C2 | 08:32:45 | Sitio y pool detenidos |
| C3 | terminó 08:34:38 | Respaldo de la BD **OK con checksum**, 57 s, 1961 MB. La reversa E2 solo acepta un respaldo de menos de 8 h: E2 se podía decidir hasta ~16:34 |
| C4 | 08:38:32 | Respaldo de RockWeb: 11,192 archivos, 0 fallidos |
| C5 | — | `TestCybersource.ascx(.cs)` movidos a `retirados\` |
| C6 | 08:41:48 | robocopy código 3, 0 fallidos; `archivos: 3231  distintos: 0` |
| C7 | — | `RunJobsInIISContext = False`; los 4 hashes de llaves iguales a los del 27-nov |
| C8 | 08:47:38 | Script de reservas especiales: verificación `1|1|1|0|1` |
| C9 | 08:48:41 | Línea base: MaxTx 3727, MaxExc 1823324, MaxOrden 112 |
| C10 | 08:50:02 → 08:51:41 | Arrancó; primera respuesta 200 a las 08:51:41 (~1½ min); el inicio de sesión dice «Rock v19.9.0.0» |

---

## 7. Fase D — Verificación (30–45 min; con el sitio todavía en manos del equipo)

- [x] **D1. Humo:** `19.9.0_humo.ps1` (desde el servidor) y `19.9.0_humo_bd.sql` con `@Desde` = hora de C10.
- [x] **D2. Migraciones:** «Rock» 307 filas, última 353; core igual (774).
- [x] **D3. Check-in real:** iPad del Mostrador, familia de prueba, **etiqueta impresa** en la impresora real; Check-in
      Manager abre. Recargar todos los kioscos.
- [x] **D4. Dar:** donación de Q1 (la teclea Fredy). Boleto con pago + FEL si hay evento de prueba.
- [x] **D5. Reservas:** reservar un domingo; crear o editar un especial con «Aparece en la app desde» y comprobar que
      **las dos reservas conviven**; cancelar las de prueba. En «Semana normal» abrir **Editar plantilla** y
      **Cancelar** (no guardar en la ventana): debe listar los horarios de siempre con su capacidad.
- [x] **D6.** Wallet (un iPhone actualiza su pase), un correo y un WhatsApp de prueba, alguien de eventos abre la
      administración de sus inscripciones (hotfix 352).
- [x] **D7.** `ExceptionLog` desde la línea base de C9: solo el ruido conocido. Comparar con la revisión A2. Ruido
      nuevo esperado: el BlockType de `TestCybersource` (páginas 850/851) sigue en la BD sin su `.ascx` después de C5 y
      da un error al cargarse; no afecta nada (su limpieza es una decisión aparte).
- [x] **D8. Encender los jobs** (solo si D1–D7 dieron el upgrade por bueno; si se va a E2, no hace falta: el respaldo
      C4 trae el True). Mismo script de C7 con `'True'` y la copia a `web.config.antes_D8`; guardar el `web.config`
      reinicia el sitio solo: **esperar la carga**. Debe decir `RunJobsInIISContext = True` y los mismos 4 hashes. En
      *Trabajos programados* (Jobs Administration), a los pocos minutos la «Última ejecución» de los jobs frecuentes
      cambia a la hora de D8. Hasta D8 no corren correos programados ni recordatorios: los envíos directos de D6 sí
      salen; si uno queda «pendiente», sale al encender los jobs.

**Resultado de la verificación (2026-12-07). El upgrade se dio por bueno y se encendieron los jobs a las 10:00:**

| Paso | Resultado |
|---|---|
| D1 | Humo HTTP 08:54: **14/14 OK**, los 3 bundles de reservas del kit (4-dic 11:58). Humo BD 08:55: reservas todo OK (índice, SP con grupos, 0 de 82 cupos con contador distinto); jobs 95 activos, 0 corrieron (apagados). «líneas REVISAR: 1» es la frase final del propio script, no una prueba |
| D2 | Core `202605122315282_…` con 774 filas; «Rock» 307 filas, última 353 |
| D3 | Check-in del Mostrador con **etiqueta impresa** (Fredy). Check-in Manager carga y cambia de campus y ubicación sin error (Claude, con la sesión de Fredy) |
| D4 | Donación de Q1 en Dar: correcta (Fredy) |
| D5 | Plantilla de Punto Ilumina Z.10: los 6 horarios de siempre con capacidad 900, sin «Mega Sport Camp» (Cancelar, sin guardar). Reserva del domingo 13-dic + reserva de Navidad 13:00 del 24-dic **conviven** en la misma cuenta, cada una con su QR; contadores suben (10→11, 0→1) y bajan al cancelar. Para probarlo se puso Navidad 13:00 «En la app desde hoy» y se regresó al **18-dic** (verificado: los 4 de Navidad con 0 de 900 y «desde el 18 de diciembre») |
| D6 | WhatsApp, correo y administración de inscripciones de eventos: bien (Fredy). **Wallet: pendiente de probar con un iPhone** (no crítico) |
| D7 | Solo ruido conocido, 0 errores de reservas. Nuevo respecto del arranque: «Nullable object must have a value» en `FinancialPaymentDetail.PostSave` (core, **ya pasaba antes**: 171 en la revisión A2, ~17/día) y un «Invalid viewstate» en listas de comunicación (página abierta antes del reinicio) |
| D8 | `RunJobsInIISContext = True`, los mismos 4 hashes. Jobs corriendo desde las 10:00–10:01. Humo BD 10:38: `95|17|0|1|OK` (17 corrieron, 0 con error; el aviso es «Update Persisted DataViews», que falla desde el 26-ago). Errores de jobs con la misma frecuencia que antes del upgrade (revisión A2): una vista de datos con SQL apunta a una BD `Rock` fuera de línea (~2,900/día) y una integración llama a un servidor de pruebas de Odoo que ya no existe (~860/día). Los dos son pendientes aparte (§9) |

Si algo **crítico** (check-in, pagos, inicio de sesión) falla y no se arregla en 30 min → **E2**. Si solo fallan las
reservas nuevas → **E1**.

---

## 8. Fase E — Volver atrás

- [ ] **E1 — Solo reservas:** `Invoke-SqlDesdeWeb.ps1 -Archivo .\QREVENT_SundayService_ReservasEspeciales_REVERSA.sql`
      → `SpViejo = 1`; reciclar el pool (`Restart-WebAppPool DefaultAppPool`). La app vuelve a una reserva por persona y
      a la ventana de 6 días. Sin pérdida de datos. Para reactivar: C8 otra vez + reciclar.
      E1 no toca la plantilla guardada: si solo falla «Editar plantilla», no se usa (sin guardar, la página sigue con la
      lista del bloque) y se corrige en un despliegue aparte.
      **Ojo (P7, 2026-12-04):** con el SP viejo, quien ya tenga **dos** reservas activas (la de domingo y una especial
      hechas después de C8) y haga o cambie una reserva pierde **las dos** (el SP viejo cancela todas las activas de la
      persona). Antes de E1, contar cuántas personas tienen dos activas (solo el número; guardar en un `.sql` y correr
      con `Invoke-SqlDesdeWeb.ps1`) y, si hay alguna, decidir con el equipo cómo avisarles:
      `SELECT COUNT(*) AS PersonasConDos FROM (SELECT pa.PersonId FROM dbo.SundayServiceReservation r JOIN dbo.PersonAlias pa ON pa.Id = r.PersonAliasId JOIN dbo.SundayServiceSlot s ON s.Id = r.SlotId WHERE r.Status = 1 AND s.OccurrenceDate >= CAST(GETDATE() AS date) GROUP BY pa.PersonId HAVING COUNT(*) > 1) x;`
- [ ] **E2 — Todo a la 19.8.1** (decidirlo **temprano**: lo guardado desde C10 se pierde):
  1. `app_offline.htm` y detener sitio y pool.
  2. BD: `Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_reversa_restaurar_bd.sql -BaseMaster` → «OK … restaurada», con el
     mismo «Estado respaldado» de C3 (núcleo 774, «Rock» 296, reservas especiales «no»). **Se niega** si el respaldo
     más reciente de ese archivo tiene más de 8 h (sería el del ensayo A5, no el de C3: el mensaje dice su fecha). Si
     de verdad hay que restaurar uno más viejo, Fredy sube `@MaxHoras` en el script sabiendo que se pierde lo guardado
     desde esa fecha. Por lo mismo **E2 se decide el mismo día de la ventana**: al día siguiente el candado se niega
     también con el respaldo bueno de C3. Si una restauración se corta y `Rock18` queda en RESTORING, volver a correr
     el mismo script (desde P7 la saca de ahí). El sitio y el pool **detenidos** (paso 1) son lo que impide que otra
     conexión tome la BD entre `SINGLE_USER` y el `RESTORE`; el número de sesiones del preflight no sirve para
     comprobarlo (sin permiso solo ve la propia).
  3. Archivos: renombrar `C:\inetpub\wwwroot` a `wwwroot_19.9_fallido` y copiar el respaldo C4 a la ruta original.
     (Si por algún motivo hay que correr un `.sql` después de renombrar, `Invoke-SqlDesdeWeb.ps1` necesita
     `-RockWeb C:\inetpub\wwwroot_19.9_fallido`.)
  4. Arrancar y comprobar check-in y Dar.
  5. Anotar qué falló; no reintentar el mismo día.

---

## 9. Fase F — Después

- [x] F1. Fredy pone «Aparece en la app desde» a los 4 servicios de Navidad (Configuración Domingos → Servicios
      especiales → Editar). **Visto 2026-12-07 (Claude):** los 4 de Navidad del 24-dic (13:00, 15:00, 17:00 y 19:00)
      dicen «En la app desde el viernes, 18 de diciembre», 0 de 900 reservados. El 18-dic comprobar que aparecen en la
      app y que una persona con reserva del domingo 20 puede reservar también Navidad.
- [ ] F1b. **Pendientes que salieron en la ventana (no son del upgrade; ya pasaban antes):**
  - Wallet: probar con un iPhone que el pase se actualiza (lo único de D6 que quedó sin probar).
  - Job «Update Persisted DataViews»: una vista de datos con SQL apunta a una BD `Rock` que está fuera de línea; falla
    desde el 2026-08-26 y deja ~2,900 errores al día. Corregir o desactivar el persistido de esa vista.
  - Una integración llama a un servidor de **pruebas** de Odoo que ya no existe (~860 errores al día). Buscar qué
    workflow, job o atributo guarda esa dirección y apuntarlo a la de producción o quitarlo.
  - Workflow «Compromiso de Membresía»: la acción «Actualizar Connection Status a Miembro» falla porque el atributo
    que indica la persona no es válido o no es de tipo Persona. Revisar la configuración del workflow.
  - «Nullable object must have a value» en `FinancialPaymentDetail.PostSave` (core de Rock, transacciones sin lote):
    el pago se guarda; solo falta la línea de historial del lote. Ver si la 19.10 lo corrige antes de parchear.
- [ ] F2. Primera semana: `ExceptionLog` a diario y la revisión A2 otra vez al domingo siguiente para comparar.
- [ ] F3. Revisar en prod el horario «Domingo 7:00 h» (en la copia local repite todos los días; desde el 2026-12-03 la
      plantilla igual crea solo el domingo y lo avisa). Luego **Editar plantilla**: comprobar que **no** aparezca «Mega
      Sport Camp» (A7; si aparece, quitarlo: es del check-in de VidAventura, no de reservas), revisar capacidades y
      **Guardar plantilla**.
      **Visto 2026-12-07 (D5, sin guardar):** la plantilla de Punto Ilumina Z.10 lista sábado 19:00 y domingo 7:00, 9:00,
      11:00, 13:00 y 18:00, capacidad 900, sin «Mega Sport Camp». Aún dice «Esta sede aún no tiene su plantilla
      guardada»: falta revisar y guardar sede por sede.
- [ ] F3b. **Trabajo nocturno de cupos** (después de F3: sin plantilla guardada el trabajo no crea nada). Ya viene dentro
      de `Rock.Blocks.dll`; no lleva script ni archivos aparte. Requisito: P3b hecho en local.
  1. Administración → Trabajos programados (Admin Tools → System Settings → Jobs Administration) → agregar uno nuevo:
     - **Nombre:** «Reservas: crear cupos de las próximas semanas».
     - **Activo: NO.**
     - **Tipo de trabajo (Job Type):** «**Sunday Service Slot Auto Generate Job (Plugin)**». Rock arma ese texto con el
       nombre de la clase (`Rock.Blocks.QREVENT.SundayServiceSlotAutoGenerateJob`), no con el nombre en español.
     - **Cron:** `0 0 3 1/1 * ? *` (todos los días a las 3:00).
     - **Semanas adelante:** 8 (se puede dejar vacío: usa 8).
     - Guardar.
  2. En la lista, **«Ejecutar ahora» (Run Now)** una sola vez (funciona aunque esté inactivo) y esperar a que termine.
  3. **Revisar el resultado** (último mensaje de estado): una línea por sede con plantilla guardada, por ejemplo
     «Punto X: 12 cupos creados (del 04/12 al 28/01).» o «sin cambios». Comprobar en Configuración Domingos → Semana
     normal → 3 meses que las fechas nuevas tienen la capacidad de la plantilla y que ninguna fecha que ya existía
     cambió (capacidad, activo/desactivado). Las sedes sin plantilla guardada no deben aparecer en el resultado.
     - Estado **Warning:** el resultado dice qué horario de la plantilla se omitió (ya no existe o está inactivo en
       Rock, sin día o capacidad 0). Corregir con «Editar plantilla» y volver a ejecutar.
     - Estado **Exception:** dejarlo inactivo, copiar el mensaje (no trae datos de personas) y revisarlo antes de seguir.
     - «Ninguna sede tiene plantilla guardada: no se creó nada.» → falta F3.
  4. Con el resultado correcto: editar el trabajo y marcarlo **Activo**. A la mañana siguiente, comprobar que corrió a
     las 3:00 con estado «Success» (lo normal desde entonces: «sin cambios» casi todas las noches y los cupos de una
     semana nueva una vez por semana).
  - **Volver atrás:** desactivar el trabajo. Los cupos que creó se quedan; los que no tengan reservas se pueden
    desactivar desde la lista de la pantalla. Si se regresa a un `Rock.Blocks.dll` anterior (E2 o un despliegue de
    reversa), desactivar o borrar el trabajo antes: ese DLL no trae la clase.
- [x] F4. Con aprobación de Fredy: unir la rama de la actualización a `Produccion_RockRMS_VidaReal_v19.8.1` (o crear la
      rama de producción de la 19.9.0 con el nombre que él elija) y el tag `vidareal-prod-<fecha>`. Registrar en
      `ESTADO_REPO.md`. Comprobar que la rama resultante trae `GUIA_PROXIMO_UPGRADE.md` con el historial completo
      (§0) y las carpetas `upgrade-19.8.1/` y `upgrade-19.9.0/` (regla de Fredy del 2026-12-07: las notas de todos los
      upgrades van en cada rama).
      **Hecho 2026-12-07 (tarde). Fredy eligió rama nueva:** `Produccion_RockRMS_VidaReal_v19.9.0` desde la rama de la
      actualización (la de la 19.8.1 es ancestro: avance directo, sin merge) + tag `vidareal-prod-20261207`. Antes se
      comprobó que desde el commit del kit (`55439dcdcf`) solo cambiaron documentos y la frase final de
      `19.9.0_humo_bd.sql`. Las ramas de la 19.8.1 y de la actualización quedan sin cambios, como historia. Falta que
      Fredy la ponga como rama por defecto en GitHub (*Settings → General → Default branch*).
- [x] **Lecciones de esta ventana** en `../GUIA_PROXIMO_UPGRADE.md` (§0 historial, §1b tiempos reales, lecciones 53–81,
      herramientas de la 19.9.0 en §3, checklist §5 y pendientes §6). Hecho el 2026-12-07.
- [ ] F5. Después de 2–4 semanas sin problemas: borrar el `.bak` y el respaldo de archivos de la 19.9.0 (y los de la
      19.8.1 que siguen pendientes desde el 27-nov).
- [ ] F6. Cerrar el acceso a `6229` desde la red local en la PC de desarrollo (regla de firewall y reserva de URL de la
      prueba P6; runbook §15.2 de `UPGRADE_19.8.1.md`) cuando ya no haga falta.
