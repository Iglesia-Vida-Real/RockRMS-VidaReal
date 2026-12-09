# Despliegue: la 860 solo domingos y una página para los servicios especiales (2026-12)

Guion de la ventana en producción. Fredy lo ejecuta en el servidor web; Claude revisa cada resultado antes de pasar al
siguiente paso. Plan y decisiones: [`docs/qrevent/PLAN_PAGINA_SERVICIOS_ESPECIALES.md`](../../../docs/qrevent/PLAN_PAGINA_SERVICIOS_ESPECIALES.md).

- **Código:** commit `e4f72930e1`, rama `Reservas_PaginaServiciosEspeciales`. Desde lo que corre en prod (`55439dcdcf`,
  kit 19.9.0 P7) solo cambió el bloque de registro: `SundayServiceRegistration.cs` y `SundayServiceRegistration.obs`.
- **Fecha límite:** antes del **viernes 18-dic** (ese día Navidad aparece en la app).
- **Cuándo:** de lunes a viernes, fuera del check-in de VidAventura y sin servicio en curso. Al copiar el DLL el sitio
  se reinicia y deja de responder entre 1 y 3 minutos.

## Qué se toca en prod (y nada más)

| Se copia | Hoy en prod (P7) | Kit nuevo |
|---|---|---|
| `Bin\Rock.Blocks.dll` | `A25147918A82…` | `C472AF63EA7C…` (6 066 688 B) |
| `Bin\Rock.Blocks.pdb` | `D772B9676C71…` | `63BB873CEE4D…` |
| `Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js` | `48FB15CD2887…` (111 842 B) | `D8BA16432F20…` (113 922 B) |
| `Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js.map` | `22A8F793C62B…` | `38A911760C24…` |

- `Rock.dll`, `Rock.ViewModels.dll` y `Rock.Rest.dll` **no se copian**. Los de esta PC son idénticos (SHA256) a los
  del P7, y el script se detiene si los de prod no lo son (trampa 8: el DLL nuevo se probó con esos).
- **Sin SQL, sin `web.config`, sin IIS.** No cambia ninguna reserva. Rock crea solo el ajuste nuevo del bloque
  («Qué servicios muestra», valor por omisión «Todos») al cargar el DLL: hasta que se configure, la 860 se ve y
  funciona **igual que hoy**.
- La 862 (Configuración Domingos) y la 863 (escáner) no se tocan.

## El kit

Se arma fuera del repo (los binarios no van a git): `Documents\GitHub\kit_reservas_paginas_2026-12-09\`.

```
kit_reservas_paginas_2026-12-09\
  MANIFIESTO_SHA256.csv                    los 4 archivos con su SHA256
  LEEME.txt
  RockWeb\Bin\Rock.Blocks.dll, .pdb
  RockWeb\Obsidian\Blocks\QREVENT\SundayServiceRegistration.obs.js, .map
  herramientas\
    Desplegar-ReservasPaginas.ps1          Revisar / Aplicar / Verificar / Reversa (esta carpeta)
    reservas_paginas_foto.sql              foto de solo lectura de la BD (esta carpeta)
    Invoke-SqlDesdeWeb.ps1                 corre un .sql con la conexión del sitio (Dev Tools/Upgrade)
    19.9.0_humo.ps1                        humo HTTP sin sesión (Dev Tools/Upgrade)
```

Para rearmarlo: compilar `Rock.Blocks` (Release, `-p:CopyToRockWeb=False`) y `npm run build-fast` desde el commit, copiar los
4 archivos con la misma estructura y regenerar el manifiesto (`Ruta`,`Bytes`,`SHA256`). Si cambia algún hash, actualizar
este README; los hashes del P7 están fijos en el script.

### Qué hace `Desplegar-ReservasPaginas.ps1`

Siempre comprueba primero: que el kit coincide con su manifiesto, que `Rock.dll`/`ViewModels`/`Rest` de prod son los del
P7 y en qué estado están los 4 archivos de prod (**ANTES** = P7, **APLICADO** = kit nuevo, **MEZCLADO** = otra cosa).
Guarda todo en el Escritorio (`ReservasPaginas_<Modo>_<fecha>.txt`). Salida 0 = OK, 1 = revisar.

| Modo | Escribe | Qué hace |
|---|---|---|
| `Revisar` | No | Las comprobaciones + que el sitio responde y qué bundle entrega |
| `Aplicar` | Sí | Solo si prod está ANTES y todo salió OK: respalda los 4 en `C:\deploy-backup\reservas-paginas-2026-12\` (verifica el respaldo; nunca pisa uno distinto), copia el kit con el DLL al final, verifica cada hash y espera al sitio con el bundle nuevo. Si una copia falla, restaura solo. Si ya está APLICADO, no copia nada |
| `Verificar` | No | Prod = kit nuevo, el sitio responde y entrega el bundle nuevo |
| `Reversa` | Sí | Solo si el respaldo es exactamente el P7: lo restaura y espera al sitio |

Probado en esta PC (2026-12-09) contra una copia del P7: Revisar → Aplicar → Verificar → Aplicar otra vez (no copia) →
Reversa → Revisar = todo OK; se detiene sin tocar nada con prod MEZCLADO, con un `Rock.dll` distinto, con un respaldo
ajeno en la carpeta y con el kit alterado; con el DLL bloqueado a mitad de copia restaura los otros 3 y termina en
rojo. `Verificar` contra el sitio local (`-BaseUrl http://localhost:6229`) confirmó el bundle nuevo por HTTP.

## Guion

Copiar la carpeta del kit al servidor web, por ejemplo a `C:\upgrade-reservas-paginas\` (igual que el kit P7), y abrir
PowerShell en `herramientas\`:

```powershell
cd C:\upgrade-reservas-paginas\kit_reservas_paginas_2026-12-09\herramientas
```

### A. Antes de la ventana (cualquier día, solo lectura)

- [ ] **A1. Revisar:** `powershell -ExecutionPolicy Bypass -File .\Desplegar-ReservasPaginas.ps1 -Modo Revisar`.
      Esperado: kit íntegro, `Rock.dll`/`ViewModels`/`Rest` = P7, **Estado de prod: ANTES**, el sitio responde y entrega
      el bundle `48FB15CD2887`. Pasarle el `.txt` a Claude.
- [ ] **A2. Foto de la BD:** `powershell -ExecutionPolicy Bypass -File .\Invoke-SqlDesdeWeb.ps1 -Archivo .\reservas_paginas_foto.sql`.
      Esperado: el bloque solo en la 860; sin `ReservationMode`; 0 errores. Pasarle el resultado a Claude.

### B. Ventana (~10 min)

- [ ] **B1.** Avisar al equipo que la app de reservas no responde durante unos 5 minutos. Anotar la hora de inicio.
- [ ] **B2. Revisar otra vez** (igual que A1). Si no sale ANTES y todo OK, **no seguir**.
- [ ] **B3. Aplicar:** `powershell -ExecutionPolicy Bypass -File .\Desplegar-ReservasPaginas.ps1 -Modo Aplicar`.
      Esperado: respaldo de los 4, copiado de los 4 y «El sitio entrega el bundle esperado (D8BA16432F20…)». Puede
      tardar hasta 7 min esperando al sitio. Si termina en rojo, pasarle el `.txt` a Claude antes de hacer nada.
- [ ] **B4. Humo HTTP:** `powershell -ExecutionPolicy Bypass -File .\19.9.0_humo.ps1`. Esperado: todo OK; el bundle
      «app de reservas» con fecha 2026-12-09.
- [ ] **B5. Foto después de copiar** (igual que A2). Esperado: aparece `ReservationMode` (valor por omisión `All`); la
      860 sin valor (= Todos); Page/Block/Auth/PageRoute iguales a A2; reservas iguales salvo el uso normal; 0 errores.
- [ ] **B6. A mano, con sesión** (el DLL es compartido): la **860** se ve igual que antes (horarios, reservas y QR de quien
      ya tenga una); la **862** abre y muestra los cupos; la **863** abre la cámara; Eventos (Mis entradas),
      Dar, Wallet, QR y FamilyHub abren; el check-in de VidAventura imprime una etiqueta de prueba si hay quien lo pruebe.

Si algo de B3–B6 falla y no se entiende en 5 minutos: **Reversa** (abajo).

### C. Configuración en Rock (sin reiniciar nada, con el sitio arriba)

- [ ] **C1. Crear la página nueva copiando la 860:** Admin → CMS → Páginas → «Registro Domingos App» → «Copiar Página»
      (sin páginas hijas). Queda «Registro Domingos App - Copy», con el mismo padre, layout, bloque, ajustes y seguridad.
      Editarla: «Nombre Interno» y «Título del Navegador» = **«Registro Servicios Especiales App»**. Anotar su número.
- [ ] **C2.** En el bloque de la página nueva → Propiedades: «Qué servicios muestra» = **«Solo servicios especiales»**;
      «Confirmation Workflow» = el mismo de la 860.
- [ ] **C3. Probarla** con la cuenta de Fredy en `/page/<número>`: el título dice «Reserva de Servicios Especiales». Si todavía no
      hay ningún especial entre semana visible, dice «Por ahora no hay servicios especiales disponibles para reservar.»
      (si ya hay uno visible, reservarlo, ver el QR y cancelarlo).
- [ ] **C4.** Agregar en la **app** la entrada que abre la página nueva (Fredy).
- [ ] **C5. Solo entonces**, en el bloque de la 860: «Qué servicios muestra» = **«Solo domingos»**. Comprobar en la 860:
      título de siempre, servicios del fin de semana, una sola reserva (sin «Reservar otro servicio» si ya tiene una).
- [ ] **C6. Foto final** (igual que A2). Esperado: Page/Block +1; AttributeValue con los valores del bloque nuevo y
      los dos `ReservationMode`; Auth +2 (las mismas reglas que la 860); la 860 = `Sunday`, la nueva = `Special`;
      reservas iguales; 0 errores.
- [ ] **C7.** Pasarle a Claude todos los `.txt` del Escritorio. Claude agrega el resultado a este README y las lecciones
      a `docs/HANDOFF/GUIA_PROXIMO_UPGRADE.md` el mismo día. Agregar la página nueva a `19.9.0_humo.ps1`.

## Volver atrás

- **De la configuración (al instante, sin reinicio):** la 860 otra vez en «Todos»; quitar la entrada de la app y ocultar
  la página nueva (o quitarle la vista a «Todos los usuarios»). Nadie pierde reservas: siguen en la tabla y la 860 en
  «Todos» las muestra todas.
- **De los archivos:** `powershell -ExecutionPolicy Bypass -File .\Desplegar-ReservasPaginas.ps1 -Modo Reversa`. Solo
  restaura si el respaldo es exactamente el P7. El DLL viejo no conoce «Qué servicios muestra»: la 860 y la página
  nueva vuelven a mostrar todo, así que también hay que quitar la entrada de la app. Los valores del ajuste quedan en la
  BD sin efecto (inofensivos).
- A mano, si el script no pudiera: copiar los 4 archivos de `C:\deploy-backup\reservas-paginas-2026-12\` a
  `C:\inetpub\wwwroot\` (misma estructura, DLL al final) y comprobar los hashes del P7 de la tabla de arriba.

## Resultado

*(pendiente: se llena después de la ventana)*
