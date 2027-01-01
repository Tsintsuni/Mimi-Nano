# Mimi Nano

Un frontend libretro instalable como aplicación web progresiva (PWA) para
Android Chrome y Chromium de escritorio, creado con Godot 4.8 Web export
(un solo hilo, GL Compatibility / WebGL2, sin SharedArrayBuffer/COOP/COEP y
sin GDExtension) y módulos de núcleos Emscripten de un solo hilo que se
ejecutan en un Web Worker.

Sistemas y núcleos compatibles (solo estos cuatro):

| Sistema | Núcleo | Id del módulo | Extensiones |
| --- | --- | --- | --- |
| Game Boy / Game Boy Color | Gambatte | `gambatte` | `.gb`, `.gbc` |
| Game Boy Advance | mGBA | `mgba` | `.gba` |
| NES | Nestopia | `nestopia` | `.nes`, `.unf` |
| SNES | Snes9x (moderno) | `snes9x` | `.sfc`, `.smc` |

También se pueden importar ROM individuales comprimidas en `.zip`. Todos los
datos de las ROM permanecen en el dispositivo (IndexedDB); no se sube nada a
ningún servidor.

## Funciones

- Interfaz táctil adaptable que llena la ventana del teléfono en vertical y
  horizontal (lienzo lógico en píxeles CSS, márgenes de área segura, fuente
  Press Start 2P, paleta naranja Picotron, objetivos táctiles principales de
  >= 48 px CSS). El español de México (`es_MX`) es el idioma predeterminado de
  la interfaz; el inglés está a un toque en Ajustes.
- Inicio táctil al estilo Android: una barra superior compacta (Buscar /
  Agregar / Ajustes), pestañas inferiores (Sistemas / Recientes / Favoritos),
  una cuadrícula 2x2 de sistemas y una cuadrícula de portadas desplazable con
  inercia. Toca una tarjeta de juego para iniciarlo directamente; arrastra en
  vertical para explorar; desliza en horizontal para cambiar de pestaña;
  mantén pulsada una tarjeta para abrir la hoja inferior de acciones (Jugar /
  Añadir o quitar de favoritos / Cancelar). El botón Atrás de Android o del
  navegador cierra la hoja o la búsqueda, o vuelve a Sistemas sin salir de la
  aplicación.
- Icono PWA de tablero naranja (`icon.svg`) rasterizado por
  `scripts/make_icons.py` al conjunto de iconos del manifiesto (144/192/512 +
  maskable) e instalado como WebAPK independiente en Android (orientación
  `any`, barras de sistema negras y pantalla de inicio en tinta oscura).
- Mando en pantalla por sistema (multitáctil, deslizamiento en la cruceta,
  vibración, opacidad/tamaño/área segura configurables, auto/encendido/apagado)
  que nunca tapa la imagen del juego: en vertical el video queda arriba y todos
  los controles en un panel debajo; en horizontal se reserva una franja
  superior para el transporte (hombros, Select/Start, Rebobinar/Menú/Avance
  rápido centrados) y paneles izquierdo/derecho para la cruceta y los botones
  de acción, con el video ajustado en el centro libre de controles. Mantén
  **Rebobinar** para retroceder de forma continua por los fotogramas clave
  capturados (al soltar continúa desde ese punto), toca **Menú** para pausar y
  mantén **Avance rápido** para velocidad 4x (audio silenciado). Los controles
  de transporte quedan a >= 36 px de la cruceta y los botones de acción; los
  toques cortos accidentales se ignoran. Compatible con teclado y mando, con
  reasignación por núcleo.
- Ajustes totalmente táctil por gestos: arrastra o desliza con inercia desde
  cualquier fila sin activarla; toca una opción de dos valores para cambiarla
  directamente; las opciones de tres o más valores abren una hoja inferior de
  selección única; desliza en horizontal sobre una fila para avanzar o
  retroceder su valor; desliza desde el borde izquierdo hacia la derecha para
  volver desde pantallas, subpantallas, paneles y diálogos. Se aplica también a
  Opciones de núcleo, Asignación de controles, Shaders, Gestionar juegos y
  Acerca de / licencias.
- Sincronización de audio y video: los bloques PCM se programan con un pequeño
  margen adaptativo (`interactive` AudioContext) y, cuando el dispositivo
  informa una latencia de salida profunda (moto g34: ~192 ms), los fotogramas
  del juego se retienen para que imagen y sonido lleguen juntos al usuario en
  lugar de dejar el audio atrasado 150-300 ms. Las faltas de datos se
  recuperan con un pequeño margen adaptativo.
- Pestañas de Inicio SISTEMAS / RECIENTES / FAVORITOS, agregar juegos con el
  selector de archivos de Android (varios archivos y ZIP), gestionar/eliminar
  juegos y uso de almacenamiento.
- SRAM y reloj en tiempo real (RTC) por juego (los cartuchos con reloj, como
  Pokémon Oro/Plata o los Zelda Oracle, conservan su hora entre sesiones; el
  RTC también se incluye en las copias de seguridad), 4 ranuras de guardado
  con miniaturas, carrusel de rebobinado con fotogramas clave capturados,
  opciones por núcleo en vivo (definiciones en caché) y shaders WebGL
  apilables (predeterminado "Sin shaders").
- Continuar al volver (quick resume): al salir de un juego o pasar la
  aplicación a segundo plano se guarda una instantánea automática (fuera de
  las 4 ranuras manuales). Al tocar de nuevo la tarjeta del juego aparece una
  hoja inferior con **Continuar / Empezar de nuevo / Cancelar**; una pulsación
  larga sobre la tarjeta continúa directamente. Se puede desactivar en Ajustes.
- Rebobinado configurable (activado/desactivado, detalle de 15/30/60
  fotogramas y memoria de 16/32/64 MB) y modo de latencia de audio
  (**Sincronizado**, **Equilibrado** o **Baja latencia**): en Baja latencia la
  imagen se muestra al instante (respuesta táctil inmediata) a costa de que el
  sonido puede ir retrasado por la latencia de salida del dispositivo; en
  Sincronizado el video se retrasa para que imagen y sonido lleguen juntos.
- Opciones de núcleo en dos alcances: **Todos los juegos (núcleo)** o **Este
  juego** (las opciones por juego tienen prioridad sobre las globales). Las
  etiquetas y descripciones de las opciones de los cuatro núcleos se muestran
  traducidas al español de México (tabla incluida; los nombres propios de
  paletas se conservan).
- Portabilidad de la biblioteca en Ajustes: **Exportar biblioteca** descarga
  un ZIP con las ROM instaladas y sus metadatos (`mimi-library.json` +
  `roms/<sha256>.<ext>`); **Importar biblioteca** valida el ZIP, verifica cada
  ROM por SHA-256, muestra cuántos juegos son nuevos u omitidos y solo escribe
  tras confirmar. Las partidas guardadas siguen teniendo su propia copia
  (Exportar/Importar partidas).
- El worker de emulación duerme cuando el juego está en pausa (sin
  temporizadores de fotogramas ni sondeo de registros) y despierta solo con
  el siguiente plazo de fotograma o al llegar un mensaje, para reducir el
  consumo de batería en el teléfono.
- Interfaz dibujada bajo demanda: el SubViewport de la UI solo se repinta
  cuando hay entrada, foco, un diálogo o un cambio de estado; en reposo
  (Inicio, Ajustes, juego en marcha o en pausa) queda desactivado y no se
  redibuja cada fotograma. El borde arcoíris de la tarjeta seleccionada hace
  un barrido breve (0.8 s) y luego queda en color acento estático.
- **Trucos por juego** desde el menú de pausa (**Trucos**): activa o desactiva
  trucos, elimínalos, añádelos con el teclado en pantalla (nombre opcional +
  código) o importa archivos `.cht` de RetroArch desde el selector de Android.
  Los trucos se guardan por juego y se aplican en vivo al núcleo; funcionan
  con los cuatro núcleos (Game Genie / GameShark / Pro Action Replay según el
  núcleo).
- Copias de seguridad de partidas en Ajustes: **Exportar partidas** descarga un
  ZIP `MimiNano-Saves-AAAAMMDD-HHMM.zip` con las baterías `.srm` y las 4
  ranuras de estados (metadatos y miniaturas) de todos los juegos con datos;
  **Importar partidas** abre el selector de archivos, valida el ZIP, empareja
  los juegos por el SHA-256 de la ROM instalada (sin importar el nombre del
  archivo), muestra cuántas partidas/estados son nuevos o se reemplazarán y
  cuántos juegos se omitirán, y solo escribe tras confirmar. Las ROM, la
  configuración y los núcleos no se incluyen.
- **Protección de destellos** (Flash Guard) activa por omisión en modo
  Estándar: mide cada fotograma en una rejilla 32x18 (luminancia y rojo
  saturado) en el worker y atenúa subidas bruscas de pantalla completa en el
  pase final de video. Ajustes permite Desactivada / Estándar / Fuerte y cada
  juego puede heredar o sobrescribir el modo desde Shaders.
- PWA: carcasa de la aplicación y núcleos sin conexión mediante service worker
  (basta una visita en línea), icono naranja en el lanzador, aviso INSTALAR
  APLICACIÓN en Inicio/Ajustes, fila de actualización cuando hay una versión
  nueva esperando, protección del gesto Atrás de Android (pausa/reanuda, cierra
  superposiciones), pausa automática y bloqueo de pantalla al pasar a segundo
  plano, e inicio en frío en modo avión desde el icono de la pantalla de inicio
  con la biblioteca de IndexedDB intacta y los juegos funcionando sin conexión.

## Inicio rápido (escritorio)

```powershell
# una sola vez: módulos de núcleos (WSL Ubuntu + emsdk 3.1.46) - ver docs/build.md
wsl -d Ubuntu -- bash -lc "cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"
# exportar la compilación Web/PWA a build/web
powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1
# servir en local
node scripts/serve.mjs 8060 build/web
# abrir http://localhost:8060/  (?mimi_debug=1 = superposición de desarrollador)
```

## Instalar desde GitHub Pages (repositorio público + PWA pública)

El repositorio es público y su PWA estática se publica en:

**https://tsintsuni.github.io/Mimi-Nano/**

`scripts/deploy_pages.ps1` ejecuta la exportación web, genera el archivo con
el código fuente correspondiente (código del repositorio + los cuatro árboles
de núcleos fijados/parcheados), verifica que `build/web` no contenga ROM,
archivos comprimidos ni pruebas, y sube solo el sitio estático a una rama
huérfana `gh-pages` (un commit de despliegue, `.nojekyll`, `licenses/`,
`licenses.html`, `version.json`, `source/`). La aplicación nunca sube ni sirve
ROMs. Instala desde Chrome en Android (botón INSTALAR APLICACIÓN de Inicio o
menú de Chrome → Instalar aplicación) y luego importa las ROM una vez en ese
origen HTTPS; las actualizaciones posteriores conservan la biblioteca de
IndexedDB.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\deploy_pages.ps1
```

Licencias: Mimi Nano es GPL-2.0 (`LICENSE`); los avisos y textos de licencias
de terceros están en `THIRD_PARTY_NOTICES.md` y en `/licenses/` del sitio, y el
código fuente correspondiente exacto de cada compilación desplegada está en
`/source/` (también referenciado desde `version.json`).

## Instalar en un teléfono Android (servidor de desarrollo por USB)

`http://localhost` es un contexto seguro, así que el service worker, IndexedDB
y Web Audio funcionan por `adb reverse`:

```powershell
$adb = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
node scripts/serve.mjs 8060 build/web          # dejar ejecutando
& $adb reverse tcp:8060 tcp:8060
& $adb shell am start -a android.intent.action.VIEW -d "http://localhost:8060/" com.android.chrome
```

La interfaz llena la ventana del navegador en ambas orientaciones (sin lienzo
480x270 con franjas negras). Una instalación completa como WebAPK (icono en la
pantalla de inicio, ventana independiente, color de la barra de estado) requiere
un origen HTTPS accesible; `localhost` solo muestra la pestaña del navegador.
Para pruebas, un túnel HTTPS temporal puede exponer solo la PWA estática de
`build/web` (nunca ROMs: las ROM permanecen en el teléfono y se importan con el
selector de archivos de Android en el origen HTTPS). El almacenamiento depende
del origen: las ROM importadas en un origen no se ven en otro, así que importa
la biblioteca en el origen desde el que instalas. Una vez que la primera carga
en línea instaló el service worker, la aplicación instalada se inicia y juega
sin conexión (modo avión) desde el icono de la pantalla de inicio. Consulta
`docs/android-test.md`.

## Pruebas

```powershell
# modelos/configuración/i18n/diseño táctil sin interfaz
& "E:\Godot\Godot_v4.8-stable_win64_console.exe" --headless --path . -s tests/run_tests.gd
# pruebas rápidas de núcleos en Node + E2E de navegador + matriz opcional en teléfono real
powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1
powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1 -Phone   # requiere adb forward/reverse
# suites de teléfono real (ver docs/android-test.md):
#   phone_matrix.mjs (fixtures, rendimiento 30 s), phone_responsive.mjs (vertical/
#   horizontal/rotación), phone_shader.mjs (horizontal o MIMI_PHONE_ORIENTATION),
#   phone_controls.mjs (gestos de Inicio Android, métricas de sincronía de audio,
#   mantener para rebobinar/avance rápido con toque real), phone_battery.mjs
#   (worker + redibujado bajo demanda y CPU), phone_cheats.mjs (Trucos táctiles,
#   importación .cht con DocumentsUI y persistencia), phone_import_roms.mjs
#   (biblioteca de D:\ROM mediante el selector), phone_roms.mjs (iniciar cada
#   título importado), phone_installed.mjs (WebAPK desde el icono + sin conexión)
```

Las suites individuales y las notas de fixtures están en `docs/build.md` y
`docs/core-matrix.md`; los resultados en dispositivo real y los números de
rendimiento están en `docs/android-test.md`.

## Documentación

- `AGENTS.md` - reglas, contratos e invariantes de arquitectura para
  colaboradores.
- `PLAN.md` - lista de verificación por fases y registro de avances.
- `docs/architecture.md` - diseño de ejecución: API del puente, protocolo del
  worker, almacenamiento.
- `docs/build.md` - herramientas, compilación de núcleos, exportación, pruebas.
- `docs/android-test.md` - configuración del moto g34 5G, lista de verificación,
  resultados y números de rendimiento.
- `docs/core-matrix.md` - resultados de pruebas por núcleo en escritorio y
  teléfono.
- `docs/third_party.md` - licencias y origen de cada componente de terceros.
- `docs/QUESTIONS.md` - preguntas abiertas / decisiones necesarias del usuario.

## Limitaciones

- WebAssembly de un solo hilo; no se necesita SharedArrayBuffer ni COOP/COEP.
- Solo video por software y solo cuatro núcleos (sin N64/PS1/PSP/DS/etc.); sin
  carátulas, firmware, descargas de núcleos, carpetas ni servicios en línea.
- Las etiquetas y descripciones de las opciones de los núcleos provienen de los
  propios núcleos; la interfaz las traduce al español de México con una tabla
  incluida para los cuatro núcleos fijados (si un núcleo añade una opción nueva,
  se muestra en inglés hasta actualizar la tabla). Los nombres de paletas y de
  consolas se conservan tal cual.
- Interfaz adaptable: el lienzo de Godot se renderiza a la resolución física
  ajustada de la ventana con coordenadas lógicas en píxeles CSS; la tipografía
  es Press Start 2P de 12/11/16 px, los botones y filas miden 48 px o más y el
  panel táctil escala según la orientación. Las barras de Chrome en modo
  navegador todavía reducen la altura de una pestaña normal, pero la interfaz
  usa toda la página (la instalación/pantalla completa usa toda la pantalla).
- Los scripts de compilación suponen las rutas de la máquina de desarrollo
  indicadas en `AGENTS.md` (Godot en `E:\Godot`, Emscripten en WSL Ubuntu).
- **Licencias:** Mimi Nano se distribuye bajo GPL-2.0. Nestopia y Gambatte son
  GPL-2.0, Snes9x usa la licencia Snes9x y mGBA es MPL-2.0; todos los avisos y
  textos se incluyen en `THIRD_PARTY_NOTICES.md` y `/licenses/`, y el archivo
  de código fuente correspondiente de cada despliegue de Pages se sirve desde
  `/source/` (ver `docs/third_party.md`). No se incluyen ROM, BIOS, partidas
  guardadas ni núcleos compilados en el repositorio.
- **Latencia de audio en Android:** Chrome en el moto g34 informa
  `AudioContext.outputLatency` ≈ 192 ms para la salida activa (ruta de
  dispositivo/hardware, independiente de `latencyHint`). El frontend no puede
  hacer que el sonido salga antes por el altavoz; retrasa los fotogramas de
  video correspondientes por el tiempo medido de la tubería menos una concesión
  de visualización, para que el juego y el sonido permanezcan sincronizados. En
  dispositivos con menor latencia de salida, el retraso del video se reduce
  automáticamente.
