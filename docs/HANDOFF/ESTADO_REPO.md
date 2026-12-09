# Estado del repositorio al 2026-10-15 (con actualizaciones fechadas; la más reciente arriba)

> **Actualización 2026-12-09 — la rama de producción avanza con un despliegue chico.** Ese día se desplegó en prod el
> cambio de las páginas de reserva (la 860 solo domingos y la 1100 para los servicios especiales; ver
> `Dev Tools/Deploy/ReservasPaginas_2026-12/README.md`), hecho en la rama `Reservas_PaginaServiciosEspeciales`. Con el
> despliegue terminado y verificado, Fredy Ramirez aprobó llevarlo a **`Produccion_RockRMS_VidaReal_v19.9.0`** por
> avance directo (la rama de producción era ancestro: sin merge ni conflictos), para que siga siendo «lo que corre en
> prod» y el próximo upgrade no pierda el cambio.
> - Regla para despliegues chicos dentro de la misma versión de Rock: se trabajan en su propia rama (creada desde la de
>   producción) y **solo después de desplegarlos con éxito y con aprobación** se adelanta la rama de producción. Nunca se
>   trabaja directo en ella.
> - El estado anterior de prod sigue en el tag **`vidareal-prod-20261207`** (`c85d493004`), para volver atrás.
> - `Reservas_PaginaServiciosEspeciales` queda como historia, sin cambios.

> **Actualización 2026-12-07 — producción corre Rock 19.9.0.** En la ventana del lunes 2026-12-07 (Fredy Ramirez,
> 08:28–08:51; verificación hasta las 10:38) se desplegó el kit `kit_19.9.0_2026-12-04_P7`, armado desde `55439dcdcf`
> de la rama **`Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0`**, + el script de reservas especiales. Resultados en
> `upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md` §6 y §7. Volver a la 19.8.1 ya no es solo cambiar archivos: la BD
> tiene los hotfixes 297–307 y el procedimiento nuevo de reservas (ver §8 del plan).
>
> **2026-12-07 (tarde) — paso F4: rama de producción nueva `Produccion_RockRMS_VidaReal_v19.9.0`** (decisión de Fredy
> Ramirez: una rama de producción por versión, en vez de adelantar la de la 19.8.1). Se creó desde la rama de la
> actualización (avance directo: la de la 19.8.1 es ancestro, sin merge ni conflictos) y lleva el tag
> **`vidareal-prod-20261207`**. Su código es el del kit (`55439dcdcf`); lo posterior son solo documentos y la frase
> final de `19.9.0_humo_bd.sql`. Trae todo lo necesario para empezar el siguiente upgrade: `GUIA_PROXIMO_UPGRADE.md`
> con el historial (§0), `upgrade-19.8.1/`, `upgrade-19.9.0/` y `Dev Tools/Upgrade/`.
> - **Rama de producción vigente: `Produccion_RockRMS_VidaReal_v19.9.0`. No se toca** (es el respaldo de lo que corre).
> - `Produccion_RockRMS_VidaReal_v19.8.1` y `Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0` quedan como historia,
>   sin cambios (no se borran).
> - Siguiente upgrade: `Actualizacion_RockRMS_VidaReal_v19.9.0_a_v<nueva>` desde `Produccion_RockRMS_VidaReal_v19.9.0`.
> - Rama por defecto en GitHub: la cambia Fredy en *Settings → General → Default branch* (ver el bloque de abajo del
>   2026-11-30). Anotar aquí cuando esté hecho.

> **Actualización 2026-11-27 — producción corre Rock 19.8.1.** Desde la ventana del 2026-11-27 (Fredy Ramirez), lo
> desplegado en prod sale de la rama **`Produccion_RockRMS_VidaReal_v19.8.1`** (kit `c190618011` + ajustes de la noche
> documentados en `upgrade-19.8.1/CHECKLIST_PRODUCCION_19.8.1.md`). **`hotfix-18.1` quedó atrás**: no desplegar desde
> ella ni hacer cambios ahí que vayan a prod hasta unir la rama del upgrade (paso F5 de la checklist, con aprobación).

> **Actualización 2026-11-30 — `Produccion_RockRMS_VidaReal_v19.8.1` es la rama de producción y de trabajo (rama por defecto en GitHub desde el 2026-11-30; el repo sigue público).**
>
> - Decisión de Fredy Ramirez: **todo lo propio va en `Produccion_RockRMS_VidaReal_v19.8.1`** (no se crean ramas nuevas de
>   producción). Esa rama = lo que corre en prod + documentación. Las demás ramas del remoto vienen del fork de Rock y
>   **no se tocan**.
> - **Nombre:** la rama se llamaba `Test_Update_18.1_a_19.8.1`; el 2026-11-30 se renombró a **`Produccion_RockRMS_VidaReal_v19.8.1`**
>   para que se entienda cuál es (la de producción: Rock RMS de Vida Real, versión 19.8.1). Mismo contenido e historia. En un clon
>   viejo: `git fetch origin`, `git branch -m Test_Update_18.1_a_19.8.1 Produccion_RockRMS_VidaReal_v19.8.1` y
>   `git branch -u origin/Produccion_RockRMS_VidaReal_v19.8.1`.
> - **Es la rama por defecto en GitHub desde el 2026-11-30** (la cambió Fredy Ramirez en Settings → General → Default
>   branch, después de recibir permisos de administrador del repo). Un `git clone` ya sale en esta rama.
> - **El repo se queda público (decisión de Fredy Ramirez, 2026-11-30).** Se intentó hacerlo privado: GitHub no deja
>   cambiar la visibilidad de un fork («For security reasons, you cannot change the visibility of a fork») y el botón
>   «Leave fork network» está deshabilitado porque el repo pesa más de 1 GB («Can't detach forks larger than 1 GB»).
>   Las dos salidas son pedir a GitHub Support que lo desligue (un dueño de la organización; se conserva todo) o crear
>   un repo privado nuevo y pasarle todo. Se decidió no hacer ninguna por ahora. **Consecuencia: nunca subir
>   secretos, datos de miembros, IPs, nombres de servidores ni usuarios**; lo privado va en el paquete de handoff.
>   Respaldo completo del repo (todas las ramas y tags, `git bundle` verificado) del 2026-11-30 en ese paquete.
> - Tag **`vidareal-prod-20261127`** en `4a8d263dc4`: el código que corre en prod desde la ventana.
> - `hotfix-18.1` (`81ed172522`, Rock 18.1) queda como historia; no se borró.
> - Verificado: la rama trae todos los desarrollos propios (módulos del core, bloques Obsidian, los 8 plugins,
>   `Rock.WhatsApp`, webhooks, `RockWeb/Plugins`, tema del kiosco, reservas de servicios especiales, `Dev Tools`).
>   Las únicas ramas remotas con commits propios fuera de ella son `hotfix-1.15.5` (histórica, ver §2).
> - Trabajo nuevo: rama propia desde `Produccion_RockRMS_VidaReal_v19.8.1` y PR hacia ella. Próximo upgrade:
>   `Actualizacion_RockRMS_VidaReal_v<versión actual>_a_v<versión nueva>` desde `Produccion_RockRMS_VidaReal_v19.8.1`.
>
> **2026-12-02 — actualización a 19.9.0 en curso:** rama `Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0` = rama de prod
> (`464d447ba4`) + tag upstream `19.9.0` (merge sin conflictos; compila core, 8 plugins y Obsidian). Motivo: el aviso
> «Security Version Notice» de la 19 marca la 19.8.1 como vulnerable; la 19.9.0 trae 115 arreglos de seguridad, 0
> migraciones del core y 11 hotfixes. Falta: pruebas en local, kit, fase A y ventana (ver `GUIA_PROXIMO_UPGRADE.md`).
>
> **2026-12-03 — REGLA: la rama de producción NO se toca** (Fredy Ramirez): `Produccion_RockRMS_VidaReal_v19.8.1` es lo
> que corre en prod y el respaldo para hacer rollback. Todo lo nuevo va en la rama de la actualización en curso
> (`Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0`) y se une a la de producción solo después de desplegarlo con
> éxito y con aprobación. Por eso el commit local de reservas que se había hecho en la rama de producción
> (`664449eae8`, nunca subido) se quitó de ella el 2026-12-03 (`git branch -f` al estado de `origin`, `464d447ba4`):
> el mismo commit sigue en la rama de la actualización (merge `4360a1ff90`).
>
> **2026-12-04 — revisión completa de la unión con la 19.9.0** (Fredy: «revisa bien que nada se rompa… revisa las notas
> de la 18.1 a la 19.8»). Lo propio quedó completo (650 de 682 archivos idénticos a prod, 22 cambiados a propósito, 10
> unidos con Rock sin conflictos y revisados), precompilación 0 errores, A1b con lo de prod en verde. Corregido:
> «Agregar por ID» de PersonMerge sin el candado EDIT de la 19.9.0 y los 3 plugins Odoo/Epay/Cybersource que seguían
> compilados contra Rock 19.8.1. El plan suma la fase B (avisar; el iPad de P6 de vuelta a prod), la comprobación de
> que el kit es el código actual, dónde mirar si C10 no levanta, F6 y los jobs durante la ventana: **Fredy
> decidió apagarlos** (False en C7, después del respaldo C4; True en D8; plan §4, criterio 9). Detalle en `upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md`.
> Sigue: fase A en prod (Fredy corre A1–A5).
>
> **2026-12-03 (noche) — dónde quedamos.** Commits **locales sin subir** (push solo con OK de Fredy): `be4aefeeb5`
> (la 19.10 no ha salido: se sigue con la 19.9.0), `40910c44f1` (escáneres: mensaje claro sin https) y `6e4e4958fa`
> (**plan 19.9.0 APROBADO por Fredy el 2026-12-03**), más este. Para retomar:
> 1. ~~Candado contra respaldos viejos en la reversa~~ **Hecho el 2026-12-04** (Fredy: «Sí, hazlos»):
>    `19.9.0_reversa_restaurar_bd.sql` se niega si el respaldo más reciente tiene más de 8 h; además su encabezado ya
>    nombra bien los pasos (E1 parcial, E2.2 total) e `Invoke-SqlDesdeWeb.ps1` guarda el resultado aunque se corte la
>    conexión. Probado en local (T1–T6 en `upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md`).
> 2. Fase A en prod (Fredy ejecuta, Claude revisa): pasos A1–A5 del plan §4. Las 7 herramientas quedaron copiadas en
>    `Desktop\fase_A_19.9.0\herramientas` de la PC de desarrollo; los resultados van al paquete de handoff privado
>    (`05_RESULTADOS_UPGRADE_19.9.0`), nunca al repo. Luego A6 (ir / no ir), kit y ventana antes del 2026-12-18.
>
> **2026-12-03 (cierre del día) — dónde quedamos.** Todo subido con el OK de Fredy: `origin/Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0`
> = `433db802e0` (la rama de producción no se subió ni se cambió: `464d447ba4`). Desarrollo de reservas **terminado y
> probado en local** (`upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md`): servicio normal + una reserva por cada fecha especial
> con «Aparece en la app desde» (`664449eae8`); plantilla de horarios editable y guardada por sede (`4f18aef2a1`,
> `4c726ee552`); pantalla 862 sin partes montadas (`ce0192bc2e`); job nocturno que crea solo los cupos que faltan de
> las próximas 8 semanas (`433db802e0`). Plan, emergencia y pruebas de la 19.9.0: `3486f53baf`.
>
> Lo que falta de reservas va con la ventana de la 19.9.0 (`upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md`):
> 1. En la ventana: script `Dev Tools/Sql/QREVENT_SundayService_ReservasEspeciales.sql` (fuera de horario de reservas,
>    con respaldo antes) y kit (DLLs + bundles juntos).
> 2. Después (F1, F3, F3b): «Aparece en la app desde» a los servicios de Navidad; guardar la plantilla de cada sede que
>    usa reservas (en Punto Ilumina quitar «Mega Sport Camp» y revisar «Domingo 7:00 h», que en la copia repetía los 7
>    días; el preflight bloque 13 lo detecta); crear el job **inactivo**, «Run Now», revisar y activarlo.
>
> Siguiente: procedimientos de la 19.9.0: revisar si salió la 19.10, fase A en prod (diagnóstico, revisión, preflight,
> llaves REST, ensayo de respaldo), go/no-go, kit con `New-KitUpgrade.ps1` y ventana antes del 2026-12-18.
>
> | Ref | Commit | Qué es |
> |---|---|---|
> | `origin/Produccion_RockRMS_VidaReal_v19.8.1` | ver `git log` | **Rama por defecto y de trabajo**: lo que corre en prod (kit `c190618011` + `RockWeb/Themes/VidAventuracheckin/Styles/.nocompile`, aplicado en prod esa noche) + documentación |
> | tag `vidareal-prod-20261127` | `4a8d263dc4` | El código que corre en prod desde la ventana del 2026-11-27 |
> | `origin/hotfix-18.1` | `81ed172522` | Rock 18.1, historia (fue la rama por defecto hasta el 2026-11-30) |
> | tag `vidareal-prod-20261015` | `36fa46789a` | Último estado de prod con la 18.1 |
>
> **No usar el botón «Compare & pull request»** que GitHub ofrece tras un push: como el repo es un fork, puede proponer
> el PR contra el repositorio oficial `SparkDevNetwork/Rock` (público).
>
> El repo en GitHub es **público** (visto 2026-11-28): nada de IPs, nombres de servidores, usuarios ni secretos. Lo
> privado (mapa del servidor, inventario de accesos) va en el paquete de handoff `Handoff_VidaReal_2026-11-28`, que se
> entrega en mano (ver `GUIA_PROXIMO_UPGRADE.md` §2b).

> Foto tomada el día del traspaso. Se generó con comandos de solo lectura (`git status`,
> `git log`, `git for-each-ref`) en `C:\repos\Rock15.5` del dev saliente. **No se ejecutó ninguna
> limpieza**; las recomendaciones de §6 quedan para el dev entrante.

---

## 1. Remotos

| Remoto | URL | Para qué |
|---|---|---|
| `origin` | `https://github.com/Iglesia-Vida-Real/RockRMS-VidaReal.git` | **El fork de Vida Real.** Se llamaba `Rock18.1`; renombrado a `RockRMS-VidaReal` el 2026-11-30 (GitHub redirige la dirección vieja). Público (GitHub lo muestra «Public» al 2026-11-28; este documento decía «Privado»). Aquí se hace push. Organización `Iglesia-Vida-Real` (transferido desde `rodobriones/Rock15.5` el 2026-10-21; la URL vieja redirige). Rama por defecto: `hotfix-18.1`. |
| `upstream` | `https://github.com/SparkDevNetwork/Rock.git` | Rock oficial. Solo lectura, para comparar y traer hotfixes. |

---

## 2. Ramas: cuáles son nuestras

`origin` tiene ~314 ramas, pero **casi todas son copias heredadas de upstream** (se crearon al
hacer el fork: `feature-*`, `bugfix-*`, `hotfix-18.2`, `hotfix-18.3`, `release-*`, `master`,
`pre-alpha-release`, etc.). No tienen ningún commit de Vida Real.

Solo **dos** ramas contienen trabajo propio (57 commits de `rodobriones` en total):

| Rama | Base | Commits propios | Último commit | Estado |
|---|---|---|---|---|
| **`hotfix-18.1`** | Rock **18.1** oficial (`upstream/hotfix-18.1` @ `f8e5bcf161`, 2025-12-08) | 44 (2026-02-10 → 2026-10-15) | `36fa46789a` «Paquete de traspaso» (2026-10-15) | **Rama viva. Es la que corre en producción. Trabajar aquí.** |
| `hotfix-1.15.5` | Rock 15.5 | 14 (2026-01-19 → 2026-02-21) | `4e2b65b1e2` «Workflow y Donation entry» | Histórica. Lo que servía se portó a 18.1 (ver `*_Migration_Context.md` en la raíz). No se usa. |

Otras referencias:

- `develop` (local y `origin/develop`): espejo **viejo** del `develop` de upstream (2026-01-16).
  No tiene nada nuestro. Aunque GitHub la muestre como rama por defecto, **no trabajar en
  `develop`** ni abrir PRs contra ella.
- `upstream/hotfix-18.1` no tiene commits nuevos desde la base (`f8e5bcf161`): no hay hotfixes de
  Rock 18.1 pendientes de traer (al último fetch, 2026-10-15).

---

## 3. Commits sin push

```text
git log origin/hotfix-18.1..hotfix-18.1   -> (vacío)
git log origin/develop..develop           -> (vacío)
git stash list                            -> (vacío)
```

Todo lo commiteado está en `origin`. (Los 3 commits de la restauración de `RockWeb\Plugins` del
2026-08-05 —`1e1efd641f`, `0c380daec6`, `42886af837`— ya están pusheados.)

---

## 4. Cambios sin commitear

**Ninguno.** Working tree limpio al 2026-10-15. El commit `36fa46789a` («Paquete de traspaso»,
pusheado a `origin/hotfix-18.1`) incluyó:

### 4.1 Código del módulo QR (en producción)

| Archivo | Cambio |
|---|---|
| `Rock.Blocks/Qr/QrMetrics.cs` | Filtro por código en «Uso» + tabla «Todos los códigos» |
| `Rock.ViewModels/Blocks/Qr/QrMetrics/QrMetricsBags.cs` | Bags nuevos para lo anterior |
| `Rock.JavaScript.Obsidian.Blocks/src/Qr/qrMetrics.obs` | UI del filtro y la tabla (+373 líneas) |
| `Rock.JavaScript.Obsidian.Blocks/src/Qr/QrMetrics/types.partial.ts` | Tipos |
| `Rock.JavaScript.Obsidian.Blocks/src/Qr/qrCodeList.obs` | Enlace «ver métricas» desde el catálogo |

Total: 5 archivos, +480/−41. Es lo que corre en producción (confirmado por Rodolfo, 2026-10-15), así
que un checkout limpio de `hotfix-18.1` reproduce prod. Detalle en `docs/qr-custom/DEPLOY.md` §G.

### 4.2 Documentación y scripts (paquete de traspaso)

`CLAUDE.md`, `ONBOARDING.md` reescrito, `docs/HANDOFF/`, `Dev Tools/Build/` y la actualización de
~57 `.md` de módulos y plugins. Además `.claude/settings.local.json` dejó de versionarse.

### 4.3 Artefactos locales que no están en git (y está bien)

`RockWeb\Bin\*.dll`, `RockWeb\Obsidian\`, `RockWeb\web.ConnectionStrings.config`,
`node_modules`, `bin/obj`, `PrecompiledWeb\` (artefacto viejo; prod **no** es precompilado),
`Dev Tools\Deploy\**\*.dll|*.js` (kits de deploy locales).

---

## 5. Qué rama usar para trabajar

> **Desde el 2026-11-27 la rama es `Produccion_RockRMS_VidaReal_v19.8.1`.** Lo de abajo es de cuando prod corría la 18.1: donde dice
> `hotfix-18.1`, leer `Produccion_RockRMS_VidaReal_v19.8.1`; para traer hotfixes oficiales, `upstream/hotfix-19.8` o el tag de la versión.

```powershell
git switch hotfix-18.1
git pull
git switch -c feature/<tema>      # recomendado: ramas cortas y merge a hotfix-18.1
```

- Producción se compila desde `hotfix-18.1`.
- No se hace merge hacia upstream: nunca abrir un PR hacia `SparkDevNetwork/Rock` (el repo es un fork público).
- Para traer un hotfix oficial de Rock: `git fetch upstream` y `git merge upstream/hotfix-18.1`
  (o el tag de la versión), resolviendo conflictos en los archivos core que tocamos (lista en
  `CHANGES.md` raíz). Ojo con los parches core documentados: `AddressControl` /
  `ControlsController` (direcciones GT), `Sms.ProcessResponse` + `SmsActionConversations`
  (WhatsApp), `Login.cs`, etc.
- Commits en español. Sin líneas de atribución de IA (`Co-Authored-By: Claude …`).

---

## 6. Recomendaciones de limpieza (NO ejecutadas, salvo §6.1)

### 6.1 Propiedad del repositorio — prioridad alta

- **Hecho 2026-10-21:** el repo se transfirió a la organización `Iglesia-Vida-Real` como
  `Rock18.1` y la rama por defecto ya es `hotfix-18.1`. En clones viejos:
  `git remote set-url origin https://github.com/Iglesia-Vida-Real/RockRMS-VidaReal.git`.

### 6.2 Secretos

- **La historia de `hotfix-1.15.5` contiene una contraseña de SQL** en
  `RockWeb/web.ConnectionStrings.config.example` (commit `fee32c3bb3`, 2026-01-22, usuario
  `RockUser` de una BD local `Rock155`). No está en `hotfix-18.1`. Acción: confirmar con TI si esa
  credencial existe en algún servidor y **rotarla**; si se decide limpiar la historia, hacerlo con
  `git filter-repo` coordinado (reescribe hashes) o simplemente borrar la rama `hotfix-1.15.5` del
  remoto si ya no se necesita.
- **Resuelto 2026-10-15:** `.claude/settings.local.json` y `Rock.Blocks/.claude/settings.local.json`
  dejaron de versionarse (`**/.claude/settings.local.json` en `.gitignore`) y se quitaron las
  rutas personales de `.claude/settings.json`. Las versiones anteriores siguen en la historia de git
  (solo rutas, sin credenciales).

### 6.3 Ramas

- Borrar del remoto las ~312 ramas heredadas de upstream (no aportan y confunden). Se pueden
  recuperar de `upstream` en cualquier momento. Mantener: `hotfix-18.1`, y `hotfix-1.15.5` solo si
  se quiere conservar como archivo (o crear un tag `archivo/rock-15.5` y borrar la rama).
- Borrar la rama local `develop` o dejarla siguiendo `upstream/develop` en vez de `origin/develop`.

### 6.4 Raíz del repo

Hay varios `.md` de contexto de sesiones en la raíz (`AI_HANDOFF_ROCK18_EVENT_CRM.md`,
`QREVENT_*_Migration_Context.md`, `Migration_Context_ReservationScanner_FamilyHub.md`,
`FamilyHub_KnownRelationship_Fix_Context.md`, `EPAY_FLOW_SUMMARY.md`). Están indexados en
`.claude/CONTEXT_INDEX.md`; moverlos a `docs/historico/` sería más ordenado, actualizando el índice
en el mismo commit.

### 6.5 Trampa: `BranchCleanup.bat`

Es de upstream y **borra `RockWeb\Bin\*.dll`**, incluidas las DLLs de terceros del Rock Shop que
ningún build regenera. No correrlo sin antes respaldar esas DLLs (lista en `ONBOARDING.md` §2).

### 6.6 `.gitignore`

Aplicado 2026-10-15: `**/.claude/settings.local.json`.
Lo demás que es local (`RockWeb/web.ConnectionStrings.config`, `RockWeb/Obsidian/`, `RockWeb/Bin/*.dll`,
`PrecompiledWeb/`, `TestResults/`, binarios de `Dev Tools/Deploy/`) ya está ignorado.
