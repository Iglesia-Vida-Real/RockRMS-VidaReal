# Guía para el próximo upgrade de Rock — lo aprendido en 18.1 → 19.8.1

Escrita el 2026-11-25, con la fase A de producción completa y el upgrade a 19.8.1 listo para su ventana.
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

- **Sitio en vivo:** `C:\inetpub\wwwroot` (Rock 19.8.1 desde el 27-nov). Las carpetas y el `.zip` de versiones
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
| `New-KitUpgrade.ps1` | Arma el kit y su manifiesto | `-Base` = la rama de prod; regenerar `quitar_del_servidor.txt` (punto de partida: `git diff --diff-filter=D --name-only <base> <tag> -- RockWeb`, más DLLs y bundles que el build nuevo ya no produce; ver `UPGRADE_19.8.1.md` §7) |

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
---

## 5. Checklist corta para el próximo upgrade

1. Pedir **antes de empezar** los accesos que faltan (VM SQL, Azure) — ver §2.
2. Copia de la BD de prod a local, **aislada**; tag `vidareal-prod-<fecha>` del estado de prod.
3. Rama de prueba con la versión nueva (merge o Rock limpio, según `CAMBIOS_VS_UPSTREAM.md`); build; arranque.
4. Plan de pruebas lado a lado (copiar `PLAN_PRUEBAS_19.8.1.md` como base), incluido el check-in real.
5. Kit con `New-KitUpgrade.ps1` y lista de retiro regenerada.
6. Fase A en prod: diagnóstico + inventario → muestras probadas en local → preflight actualizado → `web.config`
   fusionado → ensayo de respaldo → ir / no ir.
7. Ventana con la checklist (copiar `CHECKLIST_PRODUCCION_19.8.1.md` y actualizar nombres y valores esperados).
8. Al terminar: registrar resultado en el runbook y `ESTADO_REPO.md`; unir la rama del upgrade a la de prod en un paso
   aparte y aprobado.

---

## 6. Pendientes que conviene resolver antes del próximo upgrade

- **Rama de producción en GitHub:** todo lo propio está en `Produccion_RockRMS_VidaReal_v19.8.1` (tag `vidareal-prod-20261127` = lo que corre en prod). Es la rama por defecto en GitHub desde el 2026-11-30. El repo sigue **público**: GitHub no deja hacer privado un fork de más de 1 GB sin pedirlo a soporte (ver `ESTADO_REPO.md`).
- **Accesos no transferidos**: VM SQL, login sysadmin, Azure (sin ellos no se pueden usar los respaldos automáticos).
- **Horario «Domingo 7:00 h» (Schedule 3) en prod:** en la copia local (modificado el 2026-11-20) su regla repite
  **todos los días** (`BYDAY=SU,MO,TU,WE,TH,FR,SA`). Si en prod está igual, «Aplicar plantilla» crearía cupos de 7:00
  de lunes a sábado. Revisarlo en prod antes de aplicar la plantilla y antes de la automatización de horarios.
- **Despliegue de reservas especiales** (2026-12-02): SQL `QREVENT_SundayService_ReservasEspeciales.sql` y luego
  `Rock.Blocks.dll` + bundles `SundayServiceCapacityAdmin` y `SundayServiceRegistration` (ver `Rock.Blocks/QREVENT/CHANGES.md`).
- **Mover el código propio del core a plugins** (recomendación de `CAMBIOS_VS_UPSTREAM.md`): cada upgrade sería mucho
  más corto.
- **`App_Code\WhatsAppSms.ashx.cs`**: prod tiene una versión anterior a la del repo (sin la atribución del remitente
  por wamid). Decidir si se despliega la del repo, en una ventana propia.
- **Archivos solo de prod**: `Blocks\QREVENT\TestCybersource.ascx` (bloque de prueba de pagos en las páginas 850/851;
  no compila desde la 19; se dejó así a propósito el 2026-11-27), plugins Apollos y `Asistencia`, DLLs viejas en
  `Bin`: decidir si se retiran. Ver CHECKLIST § «Resultado de la ventana», punto 4 de los pendientes.
- **Llave de verificación de los webhooks de SendGrid** (aviso nuevo de la 19; sin ella todo funciona como en la 18.1;
  se dejó así a propósito el 2026-11-27).
- **Higiene del servidor web**: hay software y archivos que no tienen que ver con Rock en el Escritorio y en `Downloads`
  del administrador (inventario del 2026-12-02 en el paquete privado: `PENDIENTES_TI_SERVIDOR.md`); revisarlos con TI.
  También falta una tarea programada que borre los logs de IIS de más de 90 días.
- Versiones de los plugins del Rock Shop compatibles con la siguiente versión de Rock. El kit de la 19.8.1 no copió
  ninguna DLL del Rock Shop (prod conservó las suyas). Ojo: prod tiene **otra versión de MinistryPass** que la que hay
  en dev y en el paquete de handoff (`dll-terceros\LEEME.md`); no subir las de dev a prod.
