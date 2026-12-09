# Guía para el próximo upgrade de Rock — lo aprendido en 18.1 → 19.8.1 y 19.8.1 → 19.9.0

## 0. Historial de upgrades (leer completo antes de empezar el siguiente)

**Regla (Fredy Ramirez, 2026-12-07):** cada upgrade deja aquí sus notas, **por pequeñas que sean**, y esta guía con
todas las carpetas `docs/HANDOFF/upgrade-<versión>/` viaja en **cada rama** que se cree.

**Ramas (Fredy Ramirez, 2026-12-07): una rama de producción por versión.** El siguiente upgrade empieza así:
1. Crear `Actualizacion_RockRMS_VidaReal_v<actual>_a_v<nueva>` desde la **rama de producción vigente** (hoy
   `Produccion_RockRMS_VidaReal_v19.9.0`) y comprobar que trae esta guía con todas las filas de la tabla y sus carpetas.
2. Trabajar, probar y desplegar desde esa rama (la de producción no se toca: es el respaldo de lo que corre).
3. Con la ventana terminada y aprobada (paso F4 del plan): crear `Produccion_RockRMS_VidaReal_v<nueva>` desde la rama de
   la actualización, tag `vidareal-prod-<fecha>`, ponerla como rama por defecto en GitHub y agregar su fila aquí.

| Upgrade | Fecha en prod | Rama de la actualización → rama de producción | Documentos | Resultado |
|---|---|---|---|---|
| 18.1 → 19.8.1 | 2026-11-27, 21:52–23:38 | (sobre `hotfix-18.1`) → `Produccion_RockRMS_VidaReal_v19.8.1`, tag `vidareal-prod-20261127` | [`UPGRADE_19.8.1.md`](UPGRADE_19.8.1.md), [`PLAN_PRUEBAS_19.8.1.md`](PLAN_PRUEBAS_19.8.1.md), [`upgrade-19.8.1/`](upgrade-19.8.1/) | Bien; detalle en la CHECKLIST § «Resultado de la ventana» |
| 19.8.1 → 19.9.0 (+ reservas especiales) | 2026-12-07, 08:28–08:51 (verificación hasta las 10:38) | `Actualizacion_RockRMS_VidaReal_v19.8.1_a_v19.9.0` → **`Produccion_RockRMS_VidaReal_v19.9.0`**, tag `vidareal-prod-20261207` | [`upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md`](upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md) (plan + resultado de cada paso), [`upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md`](upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md) | Bien; todo en verde. §1b y lecciones 53–81 |

Escrita el 2026-11-25, con la fase A de producción completa y el upgrade a 19.8.1 listo para su ventana. Ampliada el
2026-12-07 con el upgrade a 19.9.0.
Responsable del upgrade 19.8.1: **Fredy Ramirez**. Para el detalle de cada paso de este upgrade:
[`UPGRADE_19.8.1.md`](UPGRADE_19.8.1.md) (runbook), [`PLAN_PRUEBAS_19.8.1.md`](PLAN_PRUEBAS_19.8.1.md) y
[`upgrade-19.8.1/CHECKLIST_PRODUCCION_19.8.1.md`](upgrade-19.8.1/CHECKLIST_PRODUCCION_19.8.1.md) (el día de prod).

Este documento resume **cómo se hizo, qué sirvió, qué falló y qué hacer distinto** la próxima vez (20.x u otra). El
procedimiento «ideal» de largo plazo (Rock limpio + mover lo propio a plugins) sigue en
[`CAMBIOS_VS_UPSTREAM.md`](CAMBIOS_VS_UPSTREAM.md) § «Cómo actualizar a una nueva versión de Rock».

---

## 1. Cómo se hizo el 19.8.1 (en orden, con tiempos reales)

| Fase | Qué | Dónde | Cuándo |
|---|---|---|---|
| 1. BD de prueba | Copia de la BD de prod (`.bacpac`) restaurada en local (`Rock19Test`, `Rock18Base`) y **aislada** (transportes, gateways en modo prueba, jobs: `Dev Tools/Sql/Aislar_BD_Dev.sql`) | PC de desarrollo | 19-nov |
| 2. Merge | Rama `Produccion_RockRMS_VidaReal_v19.8.1` = `hotfix-18.1` + tag upstream `19.8.1` (merge de 3 vías; conflictos resueltos archivo por archivo) | repo | 19-nov |
| 3. Build y arranque | `build-all.ps1 -FullObsidian`; Rock corre las migraciones solo al arrancar (~2 min) | local, sitio 6229 | 19-nov |
| 4. Pruebas | `PLAN_PRUEBAS_19.8.1.md` C1–C20 comparando 18.1 (sitio 6230) y 19 (6229) lado a lado; jobs post-actualización ensayados; pagos con gateway de prueba | local | 19 al 24-nov |
| 5. Kit | `New-KitUpgrade.ps1`: copia lo que va a prod + manifiesto SHA256 + lista de retiro + `herramientas\` | fuera del repo | 23-nov |
| 6. Fase A en prod | Diagnóstico, inventario, muestras, preflight de BD, `web.config` fusionado, ensayo de respaldo — **todo sin cortar el servicio** | servidor web de prod | 24 y 25-nov |
| 7. Ventana | Revisión final (R1–R3), respaldo BD + RockWeb, retirar lo que la 19 quitó, copiar kit, `web.config`, arrancar (migraciones), jobs, verificación (páginas, check-in, Dar), reactivar jobs | prod | **27-nov, 21:52–23:38** (resultado completo en la CHECKLIST, § «Resultado de la ventana») |

Lo que más tiempo ahorró: **probar 18.1 y 19 lado a lado** con la misma copia de BD (cada diferencia es de la 19, no
de los datos) y hacer **todo el análisis de prod antes de la ventana**, con el sitio arriba.

## 1b. Cómo se hizo el 19.9.0 (en orden, con tiempos reales)

Un salto «menor» (0 migraciones del core, 11 hotfixes del plugin «Rock»), pero con un cambio propio de BD (reservas
especiales) en la misma ventana. Responsable y aprobador: Fredy Ramirez. Claude preparó, probó en local y revisó cada
salida de prod; Fredy ejecutó todo en el servidor.

| Fase | Qué | Cuándo | Duración real |
|---|---|---|---|
| Merge | Rama de la actualización = rama de prod + tag upstream `19.9.0` (0 conflictos) | 2-dic | ~1 h con build |
| Pruebas locales | `PRUEBAS_LOCALES_19.9.0.md` (boletería, check-in iPad + etiqueta, reservas, llaves REST, hotfixes) | 2 y 3-dic | 1½ días |
| Plan | `PLAN_ACTUALIZACION_19.9.0.md`; ensayo de respaldo/restauración y de la reversa parcial de reservas en local | 3-dic | 1 día; aprobado por Fredy el 3-dic |
| Revisión de la unión | 650 de 682 archivos propios idénticos a prod; 10 unidos con Rock revisados; precompilación de RockWeb | 4-dic mañana | ~3 h |
| Fase A en prod | A1 diagnóstico, A2/A2b revisión de errores desde la 19.8.1, A3 preflight, A4 llaves REST, A5 ensayo de respaldo (55 s, 1.9 GB) → A6 ir | 4-dic 9:30–10:50 | ~1½ h, sin cortar el servicio |
| P7 | Revisión independiente del diff final: 7 hallazgos corregidos y probados (tabla en el PLAN §3; lección 68) | 4-dic mediodía | ~2 h |
| Kit | `kit_19.9.0_2026-12-04_P7` (de `55439dcdcf`): 3,231 archivos, 530 MB; frente a prod 187 cambian, 15 nuevos, 0 borrados | 4-dic 12:15 | 20 min |
| Fase B | B1 kit al servidor (**47 min** por la unidad del Escritorio remoto), B2 herramientas, B3 horario de VidAventura fuera de los bloques de reservas, B4 aviso al equipo, B5 iPad a prod | 4-dic 13:12–14:00 | ~1 h |
| R + ventana C1–C10 | Revisión final; mantenimiento, respaldo BD (57 s) y RockWeb, copiar kit (~3 min), jobs apagados, script de reservas, línea base, arrancar (~1½ min) | **7-dic 08:28–08:51** | 23 min |
| Verificación D1–D7 | Humo HTTP y BD, migraciones, check-in con etiqueta, Dar Q1, reservas, correo/WhatsApp/eventos, errores | 7-dic 08:54–09:58 | ~1 h |
| D8 | Jobs encendidos; revisión de jobs y errores | 7-dic 10:00–10:38 | ~40 min |

Total con el sitio fuera de línea: **23 min**. Total hasta dar por cerrado: ~2 h 10 min (el aviso al equipo fue de 3 h).

---

## 2. Datos fijos del ambiente de producción (sin secretos)

Comprobados el 2026-11-24/25. Verificarlos de nuevo con `Get-DiagnosticoServidor.ps1` antes de cada upgrade.

| Tema | Valor |
|---|---|
| Servidor web | VM de Azure, Windows Server 2022 Datacenter, IIS 10, .NET 4.8, PowerShell 5.1, zona horaria Central America |
| Sitio de IIS | **Un solo sitio, `Default Web Site`**, pool **`DefaultAppPool`** (CLR v4.0, Integrated, identidad LocalSystem, AlwaysRunning), bindings comodín `*:80` / `*:443` (+ `q.vidareal.tv` en 443). El nombre del sitio **no** contiene «personas» |
| RockWeb de prod | **`C:\inetpub\wwwroot`** (junto hay una `wwwroot_15` vieja: no tocar) |
| Discos del servidor web | `C:` (255 GB) y **«Temporary Storage» `D:`: disco temporal de Azure, SE BORRA** al reiniciar por mantenimiento o mover la VM. Nunca poner kit ni respaldos ahí |
| Servidor SQL | Otra VM de Azure, SQL Server 2022 Standard, BD `Rock18`, compatibilidad 160, recuperación SIMPLE. Archivos en `…\MSSQL16.MSSQLSERVER\MSSQL\DATA`, respaldos por defecto en `…\MSSQL\Backup` |
| Respaldos automáticos | Un respaldo completo diario a las **~12:39** (dispositivo con nombre GUID: servicio externo, probablemente Azure Backup). Restaurarlo requiere acceso a Azure |
| Accesos que **sí** hay | Escritorio remoto al servidor web (cuenta de administrador local) |
| Accesos que **no** se transfirieron (2026-11-25) | Escritorio remoto a la VM SQL, login sysadmin de SQL, suscripción de Azure (`ACCESOS_Y_SECRETOS.md` §2 del paquete de handoff) |
| Cuenta SQL del sitio | Dueña (dbo) de `Rock18`, `db_owner`, **sin** sysadmin/dbcreator/VIEW SERVER STATE. Alcanza para respaldar y restaurar `Rock18` |
| `web.config` de prod | Propio de prod y **distinto** de la plantilla del repo en: llaves (`PasswordKey`, `DataEncryptionKey`, `machineKey`), `RunJobsInIISContext=True`, `customErrors=On`, `compilation debug=true`, **`<globalization culture="es-GT" uiCulture="es">`** y **límites de subida de 500 MB** (`maxRequestLength=512000`, `maxAllowedContentLength=524288000`) |
| Uso | Hay check-ins **también entre semana** (119 abiertos un miércoles a las 9 h): la ventana se elige con quien conoce los horarios |

### 2b. Dónde quedó cada cosa en el servidor (resumen público)

El **mapa detallado** (rutas de respaldos, ubicación de los archivos secretos, usuario del servidor, qué se puede borrar
y cuándo) está en el paquete privado de handoff **`Handoff_VidaReal_2026-11-28`** (`01_PRIVADO\MAPA_SERVIDOR_PROD.md`,
junto a `ACCESOS_Y_SECRETOS.md` y una plantilla de las entradas del gestor de contraseñas). El paquete trae además una
copia de estos documentos, las herramientas de `Dev Tools/Upgrade/`, los resultados de la fase A y de la noche, y las
DLLs del Rock Shop. **No trae contraseñas ni llaves, a propósito**: se piden al titular (Fredy Ramirez) y viven en el
gestor de contraseñas o en el servidor. Lo entrega el titular en mano. No va aquí porque este repo es público.
En resumen:

- **Sitio en vivo:** `C:\inetpub\wwwroot` (Rock 19.9.0 desde el 7-dic; 19.8.1 del 27-nov al 7-dic).
- **De la 19.9.0** (7-dic): kit y herramientas en `C:\upgrade-19.9.0\`; respaldo de RockWeb, `web.config.antes_C7` y
  `.antes_D8`, archivos retirados y log de la copia en `C:\deploy-backup\upgrade-19.9.0\`; el `.bak` de la BD en la
  carpeta de respaldos del servidor SQL; resultados en el paquete privado (`05_RESULTADOS_UPGRADE_19.9.0`). Borrar
  después de 2–4 semanas sin problemas (PLAN 19.9.0 F5). Las carpetas y el `.zip` de versiones
  anteriores que había al lado se borraron el 2026-12-02 (antes se comprobó que IIS solo usa `wwwroot`).
- **Kit y herramientas del upgrade:** en una carpeta de trabajo en `C:` del servidor web (fuera del sitio).
- **Respaldos del 27-nov** (conservar al menos un mes): la BD 18.1 en la carpeta de respaldos del servidor SQL y el
  sitio 18.1 completo en `C:` del servidor web, junto con los archivos retirados y el CSS recompilado del kiosco.
- **Resultados de cada consulta de la noche:** en el paquete privado de handoff (`04_RESULTADOS_UPGRADE_19.8.1`); del
  servidor se borraron el 2026-12-02.
- **Logs de IIS** (`C:\inetpub\logs\LogFiles`): llegaron a 127 GB y dejaron el disco C: con 47 GB libres. El 2026-12-02
  se borraron los de más de 90 días (C: quedó con 172 GB libres). En el preflight del próximo upgrade, revisar el
  espacio libre y el tamaño de esa carpeta.

---

## 3. Herramientas reutilizables (`Dev Tools/Upgrade/`)

Ver la tabla completa en [`Dev Tools/Upgrade/README.md`](../../Dev%20Tools/Upgrade/README.md). Las que se usan en prod
van dentro del kit, en `herramientas\`.

| Herramienta | Para qué | Qué cambiar para la próxima versión |
|---|---|---|
| `Get-DiagnosticoServidor.ps1` | Diagnóstico de solo lectura del servidor web (IIS, .NET, DLLs, hashes de llaves, discos, inventario) | Nada; revisar la lista de DLLs del fork si cambian los plugins |
| `Get-RockWebInventario.ps1` + `Compare-RockWebInventario.ps1` | Qué archivos de prod difieren del repo | Referencia = worktree de la rama que está en prod (`git worktree add ..\Rock-ref-prod hotfix-…`) |
| `Get-MuestrasProd.ps1` | Trae de prod (solo lectura) lo que el inventario marcó, para probarlo en local | Actualizar la lista con lo que salga en el inventario nuevo |
| `New-WebConfigFusionado.ps1` | `web.config` de la versión nueva = plantilla del repo + llaves y ajustes propios de prod; falla si las llaves no quedan idénticas | Nada; pasarle la plantilla vieja con `-WebConfig181` para que aplique lo propio de prod |
| `Invoke-SqlDesdeWeb.ps1` | Corre un `.sql` contra la BD **desde el servidor web** con la conexión del sitio, sin mostrarla | Nada |
| `19.8.1_preflight_bd_prod.sql` | 14 revisiones de la BD de prod (versión SQL, migraciones = copia probada, cifrados V2, bloques sobre `.ascx` retirados, permisos de respaldo/restauración…) | **Copiar con el nombre nuevo** y actualizar los valores esperados: última migración del core, filas de `PluginMigration` por plugin, lista de `.ascx` retirados (de la nueva `quitar_del_servidor.txt`) y sus conteos |
| `19.8.1_respaldo_bd.sql`, `19.8.1_reversa_restaurar_bd.sql`, `19.8.1_linea_base.sql` | Respaldo COPY_ONLY verificado, reversa y línea base, vía `Invoke-SqlDesdeWeb.ps1` | Nombre del `.bak` y, en la reversa, la última migración esperada de la versión vieja |
| `New-KitUpgrade.ps1` | Arma el kit y su manifiesto | `-Base` = la rama de prod; regenerar `quitar_del_servidor.txt` (punto de partida: `git diff --diff-filter=D --name-only <base> <tag> -- RockWeb`, más DLLs y bundles que el build nuevo ya no produce; ver `UPGRADE_19.8.1.md` §7). Desde la 19.9.0: `-Version <nueva>` decide qué herramientas lleva el kit; agregar la versión nueva al script |
| **De la 19.9.0** (usar estas como base, no las de la 19.8.1) | | |
| `19.9.0_preflight_bd_prod.sql` | Ir / no ir: migraciones contra la copia probada, estado de scripts propios, lo que la versión borra (bloque 12b), permisos | Copiar con el nombre nuevo; valores esperados (última migración core, filas «Rock»), bloque 12b con lo que borren los hotfixes nuevos |
| `19.9.0_respaldo_bd.sql` | Respaldo COPY_ONLY con **candado de estado** (se niega si la BD ya está actualizada) | Nombre del `.bak` y los valores del candado (filas «Rock», última migración, marcas de scripts propios) |
| `19.9.0_reversa_restaurar_bd.sql` | Reversa total con candado de antigüedad (`@MaxHoras` = 8) y salida de RESTORING | Nombre del `.bak`; el estado esperado |
| `19.9.0_revision_prod.sql` + `19.9.0_revision_detalle.sql` | Errores, jobs, check-in, reservas, pagos y comunicaciones por día desde la ventana anterior (A2, A2b): la **línea base de ruido** | `@Ventana` y `@Desde` = la ventana anterior |
| `19.9.0_llaves_rest.sql` | Llaves REST que dejarían de funcionar | Revisar si la versión nueva cambia reglas de llaves |
| `19.9.0_humo.ps1` + `19.9.0_humo_bd.sql` | Humo HTTP (14 páginas, versión en el login, bundles) y de BD (scripts propios, migraciones, errores y jobs desde `@Desde`) | Versión esperada, filas «Rock», páginas y bundles nuevos |
| `Invoke-SqlDesdeWeb.ps1` | (Ver arriba.) Desde P7 escribe cada línea al momento, nombra con segundos y sale con código 2 si hay errores SQL | Nada |

---

## 4. Lecciones y trampas (qué pasó y cómo evitarlo)

### Del servidor
1. **El disco `D:` de una VM de Azure es temporal.** El plan original ponía kit y respaldos en `D:`. Siempre en `C:`.
2. **El sitio de IIS se llama `Default Web Site`**, no «personas». Los scripts que buscan el sitio por nombre fallan;
   el diagnóstico ahora toma el único sitio que haya.
3. **Prod tiene cosas que nunca estuvieron en git** y que la prueba local no tuvo: código en `App_Code`
   (`GetMinePass.cs`, `GetMinistryPass.cs`, y un `WhatsAppSms.ashx.cs` más viejo que el del repo), DLLs del Rock
   Shop **más nuevas** que las de dev, y 11 DLLs viejas de instalaciones anteriores (`Rock.MyWell`,
   `Rock.Lava.DotLiquid`, `Rock.Tests.Shared`…). `App_Code` se compila todo junto: si un archivo no compila con la
   versión nueva **se cae el sitio entero**. Por eso existe `Get-MuestrasProd.ps1`: traerlas y arrancar la versión
   nueva local **con todo lo de prod junto** antes de la ventana.
4. **Las DLLs del fork en prod eran de builds distintos** (fechas distintas; trampa 8 de `CLAUDE.md`). El kit las
   reemplaza todas juntas; no desplegar DLLs sueltas.
5. **El `web.config` de prod tenía ajustes que el repo no** (idioma es-GT, límites de subida). La primera versión del
   fusionado los perdía; se vio solo porque se leyó la lista «solo en prod». Leer siempre esa salida, no solo el «OK».
6. **No hay acceso a la VM SQL**: el preflight, el respaldo y la reversa se hacen desde el servidor web con la cuenta
   del sitio (`Invoke-SqlDesdeWeb.ps1`). Antes de confiar en eso: el bloque 14 del preflight dice si alcanza el
   permiso, y se **probó en local** con una cuenta de permisos idénticos (`CREATE LOGIN` + `ALTER AUTHORIZATION ON
   DATABASE` + `EXECUTE AS LOGIN`): respaldo, cambio, restauración y vuelta al estado anterior.
7. **El ensayo del respaldo en prod** (días antes, con el sitio arriba) resolvió lo que el preflight no podía ver
   (espacio en el disco SQL) y dio el tiempo real (52 s, 1.8 GB comprimido para 7.9 GB). Con `INIT, FORMAT` el de la
   ventana reemplaza al del ensayo.
8. **La reversa no se puede ensayar en prod** sin sobrescribirla. Mitigación: probarla en local con los mismos
   permisos y conseguir el acceso a Azure/SQL como segunda vía.

### De los datos
9. **Inventarios: casi todo el «distinto» son saltos de línea** (LF en prod, CRLF en el checkout). Normalizar antes de
   juzgar; de 124 «distintos» solo 27 tenían contenido distinto, y los que el kit pisaba eran idénticos a git.
10. **Bloques sobre `.ascx` que la versión nueva retira** (204 en 88 tipos, 69 de `PageMenu`): las migraciones y los
    jobs «Replace WebForms Blocks» los cambian solos; en local quedaron 0. Contarlos antes y después; los que no tienen
    reemplazo (páginas 327 y 740) necesitan un job propio (`19.8.1_job_reemplazo_bloques_huerfanos.sql`).
11. **Cifrado V2 de la 19**: un valor viejo que termine en `0x5632` se leería vacío. Revisarlo (bloque 12) en cada
    versión que cambie `Encryption.cs`.
12. **Los secretos de prod no se descifran en dev** (llaves distintas): los pagos reales (Dar/Cybersource, ePay) solo
    se prueban en prod. Se dejó una donación de Q1 como verificación del día.

### De PowerShell 5.1 y git (tiempo perdido)
13. `$PSScriptRoot` llega **vacío** en los valores por defecto de `param()` con `-File`: resolverlo en el cuerpo.
14. Scripts con acentos: **UTF-8 con BOM**, o PowerShell 5.1 los lee mal.
15. `H` es alias de `Get-History`: no nombrar funciones con alias existentes.
16. Mensajes de commit: escribirlos a un archivo y `git commit -F`; `Set-Content -Encoding UTF8` mete un BOM que
    termina en el asunto del commit.
17. En T-SQL, `RAISERROR` no acepta funciones como argumento (`DB_NAME()`): usar una variable. Lo encontró la prueba
    local de la reversa: **por eso se prueba todo script que vaya a prod**.
18. Si el código cambia después de armar el kit, hay que rearmarlo. Comprobar con
    `git diff --name-only <commit del kit> HEAD` que solo cambiaron documentos y herramientas.

### De la forma de trabajar
19. En prod **ejecuta una persona** (Fredy) y Claude revisa: capturas y `.txt` de salida. Nunca se pasan contraseñas,
    llaves ni el `web.config` fusionado (es secreto y no sale del servidor). Las salidas con nombres o rutas de
    servidores se quedan **fuera del repo** (es público).
20. Un paso a la vez, explicando qué hace y para qué, y verificando antes de seguir (barra de direcciones: ¿servidor o
    PC? `Windows (C:)` = servidor, `C on DESKTOP-…` / `\\tsclient\C` = PC).
21. Cualquier rojo se manda en captura antes de reintentar: un script que falla al inicio no alcanzó a hacer nada.

### De la noche de la ventana (2026-11-27)
22. **Rock recompila los temas LESS al arrancar si los `Styles` de RockWeb son más nuevos que el `.css`.** El kiosco
    VidAventura perdió ~1,400 clases y se desacomodó. Se arregló con el `.css` de la 18.1 + `Styles/.nocompile`.
    Antes del próximo upgrade: decidir el tema (propuesta B) y probar el kiosco **en tamaño iPad** en la prueba local.
23. **Los Id de los jobs de actualización cambian entre la copia y prod** (aquí +2). Identificarlos por nombre
    (`19.8.1_jobs_postupdate.sql`) y respetar el orden: el «Swap» del File Manager antes del «Chop».
24. **Un pago real puede llegar en cuanto el sitio vuelve** (Q1,200 a las 22:19, 4 minutos después de arrancar). Sirvió
    como prueba de Dar, pero también significa que después de C9 una reversa perdería datos reales: decidirla pronto.
25. Herramientas de la noche, todas solo lectura y probadas antes contra la copia: `19.8.1_verificar_migracion.sql`,
    `19.8.1_jobs_postupdate.sql`, `19.8.1_verificacion_d.sql`, `19.8.1_transacciones_nuevas.sql`,
    `checkins_recientes.sql`. Cuando un archivo nuevo hace falta en el servidor:
    `Copy-Item '\\tsclient\C\…\herramientas\<archivo>' . -Force` desde la carpeta `herramientas` del servidor.

### Del upgrade 19.8.1 → 19.9.0 y del desarrollo en paralelo (2026-11-28 a 2026-12-02)

Cada punto: qué falló → cómo se resolvió. Resultados de las pruebas en `upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md`.

26. **Build desde un clon limpio: `CS0246 'Ical'`** (y avisos MSB3268 de netstandard). Las DLLs que solo llegan por
    archivos `.refresh` no estaban en `RockWeb\Bin` → paso 2b de `SETUP_DESARROLLO.md` §6.0 (copiarlas antes del build).
27. **`npm run build-fast` sale con código −1 después de imprimir «DONE»** aunque generó todo → volver a correr; la
    segunda pasada sale limpia. Verificar siempre fecha y tamaño del `.obs.js` (trampa 9 del `CLAUDE.md`).
28. **`build-fast` no revisa tipos de TypeScript.** Un error de tipos pasa sin aviso → después del build:
    `node_modules\.bin\vue-tsc --noEmit -p src\<Módulo>\tsconfig.json` (desde `Rock.JavaScript.Obsidian.Blocks`).
29. **IIS Express con `/path` + `/port` da «Acceso denegado»** por la reserva de URL `http://*:6229/` → arrancar el
    sitio por nombre: `iisexpress.exe /site:Rock19-6229`.
30. **Después de copiar una DLL a `RockWeb\Bin` la página sale en blanco 1–2 min** (el sitio se reinicia; trampa 10).
    No es un error: esperar y recargar antes de diagnosticar.
31. **SQL con un Guid de Rock escrito de memoria** (el del «REST user») devolvía 0 filas sin error → copiar los Guid
    de `Rock/SystemGuid/*.cs`, nunca de memoria, y probar el script contra la copia local.
32. **Literal de fecha en T-SQL: error de conversión** según el idioma del login → `CONVERT( datetime, '2026-12-02
    00:00:00', 120 )` o un parámetro, nunca `'02/12/2026'`.
33. **`sed` con `\n` en Git Bash pegaba líneas** al editar Markdown, y **no hay Python** en la PC de desarrollo →
    editar con el editor (o la herramienta Edit de Claude) y revisar finales de línea con `git ls-files --eol <archivo>`
    antes del commit (el índice guarda LF; `core.autocrlf=true`).
34. **El primer respaldo `.bundle` del repo no traía una rama** (se creó mientras se armaba) → regenerarlo al final y
    contar ramas y tags del bundle (`git bundle list-heads`) contra el remoto.
35. **Wallet: 404 de prueba no concluyentes en local** (el certificado de Apple está cifrado con las llaves de prod) →
    en local solo `POST /api/vidareal/wallet/v1/log`; el flujo con iPhone se verifica en prod.
36. **Cambios en GitHub que nadie pidió** (una rama, tags `archivo/*`, un push) → se revirtieron. Regla: no crear ni
    borrar ramas o tags, ni hacer push, sin que Fredy lo pida por nombre; no tocar las ramas que vienen de Rock.
37. **Documentar algo antes de que pase** (se escribió «rama por defecto cambiada» cuando aún faltaba el permiso de
    admin) → documentar después de verificarlo en GitHub o en el servidor.
38. **Probar el servidor sin pasar por la pantalla** (2026-12-02): las acciones Obsidian se llaman desde la consola del
    navegador con sesión iniciada: `fetch('/api/v2/BlockActions/<Guid página>/<Guid bloque>/<Acción>', { method: 'POST',
    headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ __context: { pageParameters: {} }, bag: {…} }) })`.
    Los Guid salen de la pestaña Red al usar la pantalla. Así se prueba que el servidor valida lo mismo que la
    pantalla (p. ej. que no deje apartar un servicio que la app no muestra). Solo en local.
39. **Revisar contra versiones futuras de Rock antes de hacer commit** (2026-12-02): `git fetch upstream hotfix-19.10
    develop --no-tags` (solo lectura) y `git grep` de cada API de Rock que use el cambio en las cuatro referencias
    (rama de prod, rama del upgrade, `upstream/hotfix-19.10`, `upstream/develop`); leer con `git diff` los archivos de
    Rock que cambien. Lo que se vio en `develop` (20.x): sigue en EF6 y `new RockContext()` sigue valiendo, pero Spark
    está pasando a `RockApp.Current.CreateRockContext()` y al prefijo `#if NETFRAMEWORK`. El módulo QREVENT usa
    `new RockContext()` y `Database.SqlQuery` en todos sus bloques: revisarlo en el upgrade a la 20.
40. **Holds vencidos que no se limpian en la BD de desarrollo.** En prod, el job 122 «Limpiar Hold reservas» (cada
    5 min, `EXEC sp_SundayServiceCleanupExpiredHolds`) los borra; en una BD de dev **aislada** los jobs están
    apagados y solo se borran cuando alguien vuelve a apartar en el mismo cupo. Síntoma en dev: «No puedes desactivar:
    tiene N holds» o «Holds 1» que no baja. Solución en dev: correr ese SP a mano (`sqlcmd -I`). Primero se creyó
    que era un defecto de prod: **verificar los jobs de prod antes de dar por buena una conclusión sacada de dev**.
41. **El traductor puede cambiar etiquetas del bloque de configuración**: en local (idioma ES) «Holds» de la lista de
    la semana se vio como «Reservas»; en prod se ve «Holds». Es la trampa 4 del `CLAUDE.md`: al leer capturas o
    textos de prueba, no confundir la etiqueta traducida con un dato; marcarla con `notranslate` si confunde al
    ministerio.
42. **`sqlcmd` sin `-I` no puede borrar ni actualizar tablas con índices filtrados** («incorrect settings:
    'QUOTED_IDENTIFIER'», p. ej. `AttributeValue`, `SundayServiceReservation`) → usar siempre `sqlcmd -I`.
43. **Una revisión independiente antes del commit encontró lo que la primera no vio** (2026-12-02): un choque con la
    regla de negocio «una reserva activa por persona» y un riesgo de caché de Rock si se crea un atributo dentro de
    una transacción que se revierte. Para cambios de producción: pedir a un segundo agente (o persona) que revise el
    `git diff` **sin** darle las conclusiones propias, verificar cada hallazgo en el código antes de aceptarlo y
    volver a probar después de corregir. Regla técnica que salió de ahí: crear atributos, categorías y otras
    entidades cacheadas de Rock **fuera** de la transacción del guardado.
44. **Un agente también se equivoca: verificar sus hallazgos en los datos antes de actuar** (2026-12-02). Un análisis
    dijo que el correo «Tu horario fue actualizado» nunca salía porque el Lava compara `EsReemplazo` con `'Yes'` y el
    bloque manda `"True"`. Falso: el atributo es de tipo Sí/No y el filtro `Attribute:'…'` de Lava devuelve el texto
    formateado («Yes»/«No»). Se comprobó con el tipo de campo en la BD y no se tocó nada. Lo mismo pasó con la lección
    40 (holds «que nunca se limpian»): era solo la BD de dev con los jobs apagados.
45. **Cuando un requisito obliga a un script de BD, juntar en él lo que antes se evitó** (2026-12-02). La fecha
    «Aparece en la app desde» se guardó primero como atributo de Rock para no tocar la BD; al decidirse que la regla de
    reservas sí necesitaba columna, índice y SP, la fecha pasó a una columna del cupo en el mismo script y se borró
    todo el manejo del atributo (creación en tiempo de ejecución, caché, transacción, concurrencia). Menos código y
    menos riesgo. Los scripts del módulo siguen el patrón de `QREVENT_SundayService_SlotSettings.sql`: idempotentes,
    con encabezado (qué hace, orden de despliegue, cómo revertir), y el DLL detecta sus columnas (`SchemaCheck`) para
    funcionar antes y después de correrlos.
46. `sqlcmd`: `-W` (quitar espacios) y `-y 0` (columnas largas) no se pueden usar juntos; para ver textos largos (Lava,
    definiciones de SP) usar solo `-y 0` o `OBJECT_DEFINITION` con `-o archivo`.

### De la preparación de la 19.9.0 (2026-12-03)

47. **Medir lo que hará una migración en una copia de ANTES de aplicarla.** El 2-dic se concluyó «0 reglas: el hotfix
    341 no nos afecta» mirando `Rock19Test`, que ya tenía la 19.9.0: el propio hotfix las había borrado. En la copia
    de prod de antes (`Rock18` local) había 3. Regla: para cada migración que borre o cambie datos, contar las filas
    afectadas en una copia sin actualizar (o leer su `WHERE` y correrlo como `SELECT`), y ponerlo en el preflight
    (`19.9.0_preflight_bd_prod.sql`, bloque 12b).
48. **La rama de producción no se toca** (Fredy, 2026-12-03): es el respaldo exacto de prod para volver atrás. Un commit
    local hecho en ella por error se quita con `git branch -f <rama> origin/<rama>` (sin perderlo si ya está en la rama
    de la actualización: comprobar antes con `git merge-base --is-ancestor <commit> <rama-actualización>`).
49. **Cada medio de emergencia se ensaya antes de la ventana, de punta a punta:** respaldo y restauración de una BD de
    7 GB (35 s y 15 s en local), y la reversa parcial de un cambio de BD (aplicar → pruebas → revertir → reaplicar →
    pruebas) sobre una BD restaurada aparte con el estado de prod, que se borra al terminar. Un cambio de BD propio
    lleva su `_REVERSA.sql` sin pérdida de datos, y el DLL detecta el estado (`SchemaCheck`) para funcionar con o sin él.
50. **Probar en red local con un iPad:** el sitio de IIS Express debe escuchar en `*:6229` (con reserva de URL y regla de
    firewall) y la IP de la PC debe estar en los dominios del sitio de Rock (`SiteDomain`); si la IP cambió (DHCP), Rock
    responde 404 hasta agregarla y reiniciar el sitio. iOS solo da cámara (escáner QR) con `https`.
51. **La reversa total debe negarse a restaurar un respaldo viejo** (2026-12-04): el ensayo del respaldo (fase A) y el
    respaldo de la ventana escriben el mismo `.bak`, y que msdb lo registre no dice de cuándo es. Si el de la ventana no
    corrió, la reversa restauraba el del ensayo y se perdían días de datos. El script de reversa revisa la antigüedad
    del más reciente (`@MaxHoras`). Copiar ese candado al script de reversa de la próxima versión (el de la 19.8.1 ya no
    se usa y se dejó como estaba).
52. **Un salto de versión menor repite las mismas revisiones que uno mayor** (2026-12-04): en la 19.9.0 se habían
    olvidado tres que sí se hicieron en la 19.8.1 y salieron en el cruce con estas notas: refrescar
    `Plugin.{OdooEventSale,EpayVisanetGateway,CybersourceInlineRestGateway}\Dependencies\Rock*.dll` (los 3 plugins
    seguían compilados contra la versión anterior), la precompilación completa (`aspnet_compiler`) y la prueba de lo
    que solo existe en prod (A1b). Además, cuando upstream agrega un candado de seguridad a los botones de un bloque,
    revisar los botones **propios** del mismo bloque (pasó con «Agregar por ID» en PersonMerge). Antes de aprobar el
    plan de cualquier upgrade, cruzarlo contra la checklist del anterior.

### De la ventana de la 19.9.0 (2026-12-04 a 2026-12-07) — todas, por pequeñas que sean

**Fecha, hora y avisos**

53. **La hora de la ventana se decide con el calendario de los ministerios, no solo con el de la semana.** La propuesta
    de las 8:30 chocaba con el check-in de VidAventura entre semana del «Mega Sport Camp» (horario 60, lunes a
    viernes). Fredy lo resolvió con el dato que solo él tenía: el camp terminaba el viernes 4-dic, así que el lunes 7
    a las 8:30 no había check-in. Antes de fijar la hora, preguntar qué actividades con check-in hay ese día.
54. **El aviso al equipo fue de 3 h y se usaron 23 min fuera de línea y ~2 h de verificación.** El margen sirvió: la
    verificación a mano (check-in con etiqueta, donación, reservas, correo, WhatsApp, eventos) es lo que más tarda.
55. **El plazo para volver atrás por completo (E2) se anota en voz alta al terminar C3.** La reversa se niega a usar un
    respaldo de más de 8 h; con C3 terminado a las 08:34:38, E2 solo se podía decidir hasta ~16:34. Decirlo en ese
    momento y tenerlo presente al encender los jobs (D8): después de D8 lo enviado no se deshace aunque se use E2.

**Copias y kit**

56. **La unidad del Escritorio remoto (`\\tsclient`) copia a ~13 MB/min**: el kit de 530 MB tardó 47 min (B1). Por eso
    el kit se copia al servidor **días antes** (fase B) y se verifica contra el manifiesto; en la ventana solo se
    copia de un disco local del servidor a otro (C6 tardó ~3 min). Repetir la verificación del kit en R.
57. **Si el kit se rearma (p. ej. después de P7), renombrar el viejo a `…_OBSOLETO_…`** y comprobar en R que
    `git diff --name-only <commit del kit> HEAD` solo lista documentos. El 7-dic solo había cambiado el plan.
58. **Comandos largos para pegar en el servidor: una sola línea con `;`.** Los bloques de varias líneas se pegaron bien
    en PowerShell 5.1, pero una línea es más difícil de cortar a medias. Las here-strings `@' … '@` sí se pueden pegar
    (la consola muestra `>>` en cada línea y está bien).
59. **Al final de la ventana, copiar los resultados del Escritorio del servidor al paquete de handoff con un solo
    comando** (`Copy-Item "$env:USERPROFILE\Desktop\*<yyyyMMdd>*.txt" "\\tsclient\…\05_RESULTADOS_UPGRADE_<versión>\"`).
    `Invoke-SqlDesdeWeb.ps1` y `19.9.0_humo.ps1` ya nombran sus salidas con la fecha.

**Jobs y `web.config`**

60. **Jobs apagados mientras se verifica (C7 `False` después del respaldo C4, D8 `True`) funcionó como se planeó.**
    Durante D no salió ningún correo programado ni recordatorio; los envíos directos de prueba (correo, WhatsApp) sí.
    El script cambia solo esa llave con `XmlDocument` + `PreserveWhitespace` y comprueba los 4 hashes de llaves
    (`Get-DiagnosticoServidor.ps1 -SoloLlaves`). **Guardar el `web.config` reinicia el sitio** (en D8 hay que esperar la
    carga). No usar *System Configuration → Web.Config Settings*: reescribe otros ajustes.
61. **Los 4 hashes de llaves de prod** (`PasswordKey`, `DataEncryptionKey`, `machineKey` validación y descifrado) están
    en `upgrade-19.8.1/CHECKLIST_PRODUCCION_19.8.1.md` (paso de la llave y tabla de criterios). Compararlos contra ese
    documento, no de memoria. Son hashes cortos: no revelan las llaves.
62. **Después de encender los jobs, esperar ~10 min y volver a correr el humo de BD**: su bloque 4 muestra cuántos
    corrieron y si alguno terminó con error (`95|17|0|1|OK` el 7-dic: 17 corrieron, 0 con error, 1 aviso conocido).

**Errores: qué es ruido**

63. **Comparar errores por día contra la revisión de la fase A (A2), no por cantidad absoluta.** Después de D8 salieron
    cientos de errores en minutos, todos de jobs que ya fallaban antes al mismo ritmo: una vista de datos con SQL que
    apunta a una BD fuera de línea (~2,900/día desde el 26-ago) y una integración que llama a un servidor de pruebas de
    Odoo que ya no existe (~860/día). La revisión A2 (`19.9.0_revision_prod.sql`) da la frecuencia de cada error antes
    del upgrade: con ella se descarta en un minuto. Arreglar esos dos antes del próximo upgrade deja el registro limpio.
64. **Ruido conocido del arranque de la 19** (cada vez que el sitio arranca, también en D8): `.ascx` que ya no existen
    (bloques viejos en páginas: `TestCybersource`, `eventos.ascx.cs`, `ReservationEntry` de rocks_pillars,
    `SundayServiceScanner`, `FamilyHub.ascx`, `CheckInOutViews`, `FamilyPreRegistration2`, `SnippetTypeList`,
    `PersistedDataViewList`), el aviso de SendGrid sin llave de verificación y `AIAgentSessionAnchor` (trampa 2 de
    `CLAUDE.md`). Ninguno afecta.
65. **«Invalid viewstate» + «Invalid length for a Base-64» + «client disconnected» a la misma hora = una página abierta
    antes del reinicio** a la que se le dio clic después. No es del upgrade. Pedir al equipo que **recargue las
    páginas** que tenga abiertas cuando el sitio vuelve.
66. **«Nullable object must have a value» en `FinancialPaymentDetail.PostSave`** es del core de Rock (transacciones
    sin lote: `transaction.BatchId.Value`); ya pasaba en la 19.8.1 (~17/día). El pago se guarda. No confundirlo con un
    fallo de Dar: la pila lo dice.
67. **El humo de BD contaba su propia frase final como «REVISAR»** («líneas REVISAR: 1» con todo en verde). Corregido el
    7-dic en `19.9.0_humo_bd.sql`; al copiar herramientas para otra versión, ninguna frase informativa debe llevar la
    palabra de alerta (el ejecutor la cuenta y la colorea sin distinguir mayúsculas).

**Revisiones antes de la ventana**

68. **P7 (revisión independiente del diff final, sin ver las conclusiones propias) encontró 7 problemas reales** que las
    pruebas no vieron (tabla en el PLAN §3): la puerta de reservas rechazaba fechas de horarios quitados de la
    plantilla, textos sin `notranslate`, el respaldo podía pisarse después de actualizar, la reversa no salía de
    RESTORING, el ejecutor de SQL decía «LISTO» con errores, el preflight dejaba errores sin permiso y el kit traía la
    reversa vieja. **Mantener P7 en cada upgrade** y verificar cada hallazgo en los datos antes de corregirlo.
69. **Un horario que solo es de check-in (sin reserva) no debe estar en los bloques de reservas** (A7: el horario 60
    estaba en `AllowedScheduleIds` de los bloques 2032 y 1606). Revisar la configuración de los bloques de reservas
    antes de cada upgrade. Se cambia desde la configuración del bloque, sin tocar el horario.
70. **El iPad de la prueba local queda apuntando a la PC de desarrollo** (P6). Regresarlo a prod antes de la ventana
    (B5) o el check-in real de D3 falla.
71. **Certificados https: revisarlos días antes** (son de Let's Encrypt, gratuitos, 90 días, los renueva *Certify The
    Web* en el servidor; versión Community sin licencia, basta). El job ACME de Rock nunca renovó nada. En R basta
    leer desde la PC la fecha de vencimiento.

**Verificación (fase D)**

72. **Claude puede revisar en la sesión de Fredy, en el navegador integrado, lo que es solo lectura** (Check-in Manager,
    «Editar plantilla» → Cancelar, listas de servicios especiales, Trabajos programados), después de que Fredy inicie
    sesión él mismo. Ahorra capturas. Nunca teclear contraseñas ni datos de pago: la donación de prueba la hace Fredy.
73. **Check-in Manager en el nivel del edificio (p. ej. «CCI. Zona 10») muestra 0**: los check-ins quedan en las salas.
    Que cargue y deje cambiar campus y ubicación sin error es la prueba; para ver el check-in hay que bajar a la sala.
74. **La ventana «Rock Information» (botón de versión) sale en blanco si se entra por `http://localhost`** en el
    servidor: el navegador bloquea el recuadro. Por `personas.vidareal.tv` sí sale. No es un error.
75. **Probar que una reserva de domingo y una especial conviven en prod obliga a hacer visible el especial**: el 7-dic
    se puso Navidad 13:00 «En la app desde hoy», se reservó, se canceló y se regresó al 18-dic. Mientras estuvo así,
    cualquier persona podía verlo y reservar. Si se repite: hacerlo en minutos, cancelar las reservas de prueba,
    regresar la fecha y **verificar en la lista de especiales** que dice 0 reservados y la fecha original.
76. **Las pruebas de D hechas por personas se anotan con quién las hizo** (Fredy, alguien de eventos) y lo que no se
    pudo probar queda como pendiente con nombre (el 7-dic: Wallet con un iPhone). No bloquea si no es crítico
    (check-in, pagos e inicio de sesión sí bloquean).

**Repositorio y comunicación**

77. **Después de la ventana, prod corre la rama de la actualización** hasta el paso F4. En la 19.9.0, F4 se hizo el
    mismo día por la tarde: Fredy eligió **una rama de producción nueva por versión**
    (`Produccion_RockRMS_VidaReal_v19.9.0` desde la rama de la actualización, avance directo sin merge porque la de la
    19.8.1 era ancestro) en vez de adelantar la de la 19.8.1, que habría quedado con un nombre engañoso. Antes de
    crearla: comprobar `git merge-base --is-ancestor <prod vieja> <rama de la actualización>` y que desde el commit del
    kit solo cambiaron documentos (`git diff --stat <kit> HEAD`). Después: tag, rama por defecto en GitHub (Fredy, en
    *Settings*), y cambiar el nombre de la rama en `CLAUDE.md`, `ONBOARDING.md`, `ESTADO_REPO.md`,
    `GUIA_COLABORADORES.md`, `SETUP_DESARROLLO.md`, `CHANGES.md`, `.claude/PROJECT_CONTEXT.md`,
    `.claude/CONTEXT_INDEX.md` y `Dev Tools/Upgrade/README.md` (`git grep -c Produccion_RockRMS_VidaReal_v` los lista;
    las menciones en documentos de upgrades pasados son historia y se dejan).
78. **Todo en español, con palabras sencillas.** Una respuesta en inglés a media ventana obligó a parar y revisar
    (Fredy: «te pasaste a inglés y no entiendo nada»). Los mensajes de error de Rock se citan como salen, pero la
    explicación va en español.
79. **Ir paso a paso: un comando, su captura, la revisión y el siguiente.** Así se hizo toda la ventana; ningún paso se
    adelantó sin ver la salida del anterior. Cada commit y cada `push` llevan el OK de Fredy.
80. **Las notas se escriben el mismo día** (resultado y hora de cada paso en el plan, lecciones aquí). Lo que no se
    anota se olvida para la siguiente versión (pasó con tres revisiones de la 19.8.1; lección 52).
81. **Las herramientas llevan la versión en el nombre (`19.9.0_*.sql`)**: para el siguiente upgrade se copian con el
    nombre nuevo y se actualizan sus valores esperados (§3); no se editan las de una versión ya desplegada, salvo
    correcciones que se anotan (como la frase final de `19.9.0_humo_bd.sql`, lección 67). `New-KitUpgrade.ps1` solo
    acepta las versiones de su `ValidateSet`: agregar la nueva.

### Del despliegue de la página de servicios especiales (2026-12-09)

No fue un upgrade sino un despliegue sobre la 19.9.0 (solo `Rock.Blocks.dll` + un bundle). Kit, guion y resultado:
[`Dev Tools/Deploy/ReservasPaginas_2026-12/README.md`](../../Dev%20Tools/Deploy/ReservasPaginas_2026-12/README.md).
Sirve como plantilla para cualquier despliegue chico entre upgrades.

82. **Un script de despliegue con hashes esperados vale la pena aun para 4 archivos.** `Desplegar-ReservasPaginas.ps1`
    (Revisar / Aplicar / Verificar / Reversa) comprueba que prod es exactamente lo del kit anterior (P7) antes de
    copiar, respalda sin pisar un respaldo ajeno, copia el DLL al final y espera a que el sitio entregue el bundle
    nuevo. Se probó antes en local contra una copia del P7, incluidos los casos de error (con un DLL bloqueado a mitad de
    copia la primera versión no restauraba bien: se corrigió antes de ir a prod). En prod: 0 sorpresas, sitio de vuelta
    en 88 s.
83. **Los datos del plan se vuelven a mirar el día del despliegue.** El plan decía «0 reservas de Navidad» (dato del
    7-dic); la foto de la BD antes de empezar mostró 99. Cambió el orden: la 860 pasa a «Solo domingos» solo con la
    entrada de la app lista. Correr la foto de solo lectura **antes** de tocar nada.
84. **Una foto de la BD puede cambiar por otra persona trabajando en Admin.** Entre dos fotos bajaron los bloques sin que
    nadie del despliegue los tocara: alguien editaba páginas del sitio web. Rock no audita (`EnableAuditing` = false), así
    que un borrado no deja rastro; se encontró por `ModifiedDateTime` de las páginas y por las reglas de seguridad
    huérfanas (`reservas_paginas_bloque_faltante.sql`). Antes de una ventana, avisar al equipo que no edite en Admin.
85. **Copiar resultados del servidor a la PC por `\\tsclient`** (carpeta en el Escritorio de esta PC) es más rápido y
    seguro de revisar que las capturas: Claude lee el `.txt` completo. Copiar el kit al servidor por el mismo camino.
86. **«Copiar Página» de Rock trae marcada «Incluir Páginas Hijas»**: desmarcarla. La copia queda como «<nombre> - Copia»
    con el mismo padre, diseño, bloque (Id nuevo, mismos ajustes) y seguridad; el «Título del Navegador» no cambia solo.
    Antes de guardar los ajustes de un bloque, confirmar el **Id** en el título de «Propiedades del bloque» (1600 = 860,
    2278 = 1100): los dos bloques se llaman igual.
87. **El `ExceptionLog` de prod tiene ruido de cada minuto** (vista persistida «WALLTER SQL LIMITADo» contra una BD
    `Rock` fuera de línea): al revisar errores después de un despliegue, filtrar por el módulo tocado (la foto lo hace
    con `SundayServiceRegistration`). Pendiente arreglar esa vista (§6).

---

## 5. Checklist corta para el próximo upgrade

0. **Leer esta guía completa (§0 a §6) y los documentos de cada upgrade de la tabla del §0.** Comprobar que la rama
   nueva trae todas las carpetas `docs/HANDOFF/upgrade-*/`.
1. Pedir **antes de empezar** los accesos que faltan (VM SQL, Azure) — ver §2.
2. Copia de la BD de prod a local, **aislada**; tag `vidareal-prod-<fecha>` del estado de prod.
3. Rama `Actualizacion_RockRMS_VidaReal_v<actual>_a_v<nueva>` **desde la rama de producción vigente** (§0) + la versión
   nueva (merge o Rock limpio, según `CAMBIOS_VS_UPSTREAM.md`); refrescar las `Dependencies\Rock*.dll` de los 3 plugins
   (lección 52); build; arranque.
4. Pruebas locales (base: `upgrade-19.9.0/PRUEBAS_LOCALES_19.9.0.md`; para un salto mayor, también
   `PLAN_PRUEBAS_19.8.1.md` lado a lado), incluido el check-in real con iPad y etiqueta y la precompilación de RockWeb.
5. Plan de prod (base: `upgrade-19.9.0/PLAN_ACTUALIZACION_19.9.0.md`, que ya trae fases A–F, jobs apagados, R, E1/E2 y
   el resultado de cada paso); cruzarlo contra el plan y la checklist anteriores (lección 52); aprobación de Fredy.
6. Fase A en prod: diagnóstico + inventario → revisión de errores desde la ventana anterior (línea base de ruido) →
   preflight → llaves REST → ensayo de respaldo → ir / no ir.
7. P7: revisión independiente del diff final; corregir lo confirmado; kit con `New-KitUpgrade.ps1`.
8. Fase B días antes: kit al servidor y verificado, herramientas, configuración de bloques, aviso al equipo, iPad a
   prod, certificados. Hora de la ventana con el calendario de check-in (lección 53).
9. Ventana R, C, D con el plan, una salida a la vez; jobs apagados hasta D8.
10. El mismo día: resultado y hora de cada paso en el plan; lecciones nuevas en esta guía (§4) y fila en la tabla del
    §0; `CLAUDE.md` y `ESTADO_REPO.md`; resultados al paquete de handoff. Con aprobación (F4): rama
    `Produccion_RockRMS_VidaReal_v<nueva>` desde la de la actualización, tag y rama por defecto (lección 77).

---

## 6. Pendientes que conviene resolver antes del próximo upgrade

- **Rama de producción en GitHub:** `Produccion_RockRMS_VidaReal_v19.9.0` (tag `vidareal-prod-20261207`) desde el
  2026-12-07; las de la 19.8.1 y de la actualización quedan como historia. Falta que Fredy la ponga como rama por
  defecto en GitHub (*Settings → General → Default branch*; hasta entonces sigue la de la 19.8.1). El repo sigue
  **público**: GitHub no deja hacer privado un fork de más de 1 GB sin pedirlo a soporte (ver `ESTADO_REPO.md`).
- **Pendientes que dejó la ventana de la 19.9.0** (ya pasaban antes; PLAN 19.9.0 F1b): la vista de datos con SQL a una
  BD fuera de línea, la integración que llama a un servidor de pruebas de Odoo, el workflow «Compromiso de Membresía»
  (atributo de persona inválido), Wallet sin probar con iPhone. Los dos primeros llenan el registro de errores (~3,700
  al día) y esconden errores nuevos: arreglarlos antes del próximo upgrade.
- **Reservas (PLAN 19.9.0 F3/F3b):** guardar la plantilla de cada sede y crear el job nocturno de cupos.
- **Accesos no transferidos**: VM SQL, login sysadmin, Azure (sin ellos no se pueden usar los respaldos automáticos).
- **Horario «Domingo 7:00 h» (Schedule 3) en prod:** en la copia local (modificado el 2026-11-20) su regla repite
  **todos los días** (`BYDAY=SU,MO,TU,WE,TH,FR,SA`). Si en prod está igual, «Aplicar plantilla» crearía cupos de 7:00
  de lunes a sábado. Revisarlo en prod antes de aplicar la plantilla y antes de la automatización de horarios.
- ~~**Despliegue de reservas especiales**~~ — **hecho en la ventana de la 19.9.0 (2026-12-07, paso C8)**.
- **Mover el código propio del core a plugins** (recomendación de `CAMBIOS_VS_UPSTREAM.md`): cada upgrade sería mucho
  más corto.
- **`App_Code\WhatsAppSms.ashx.cs`**: prod tiene una versión anterior a la del repo (sin la atribución del remitente
  por wamid). Decidir si se despliega la del repo, en una ventana propia.
- **Archivos solo de prod**: `Blocks\QREVENT\TestCybersource.ascx` se retiró en la 19.9.0 (C5; está en la carpeta de
  respaldo), pero su BlockType sigue en las páginas 850/851 y deja un error al cargarlas: decidir si se borran esas
  páginas o el bloque. Además: plugins Apollos y `Asistencia`, DLLs viejas en
  `Bin`: decidir si se retiran. Ver CHECKLIST § «Resultado de la ventana», punto 4 de los pendientes.
- **Llave de verificación de los webhooks de SendGrid** (aviso nuevo de la 19; sin ella todo funciona como en la 18.1;
  se dejó así a propósito el 2026-11-27).
- **Higiene del servidor web**: hay software y archivos que no tienen que ver con Rock en el Escritorio y en `Downloads`
  del administrador (inventario del 2026-12-02 en el paquete privado: `PENDIENTES_TI_SERVIDOR.md`); revisarlos con TI.
  También falta una tarea programada que borre los logs de IIS de más de 90 días.
- Versiones de los plugins del Rock Shop compatibles con la siguiente versión de Rock. El kit de la 19.8.1 no copió
  ninguna DLL del Rock Shop (prod conservó las suyas). Ojo: prod tiene **otra versión de MinistryPass** que la que hay
  en dev y en el paquete de handoff (`dll-terceros\LEEME.md`); no subir las de dev a prod.
