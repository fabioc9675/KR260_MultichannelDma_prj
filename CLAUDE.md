# Instrucciones para Claude en este repo

Tutorial limpio y **autocontenido** del AXI MCDMA en la **KR260** (`xck26-sfvc784-2LV-c`, Kria K26
SOM), con Vivado **2022.2** y Hog (submódulo en `Vivado/Hog`, v10.58.0), corriendo en
**PetaLinux 2022.2** con C en espacio de usuario. Se comparte con Luis García (ICTP); el estilo del
tutorial sigue los labs del ICTP (smr-4110): *Before Starting*, *Laboratory outline* (introducción,
objetivos, descripción del diseño), *Hardware*, *Software*, *Testing*, tareas y reto opcional;
pasos numerados en imperativo, menús y botones en negrita, configuraciones en tablas, capturas y
avisos `> **Note**` / `> **IMPORTANT**`.

Viene del repo `PYNQ_MultichannelDma_prj` (proyecto KR260 + `refactor_mcdma`), ya verificado en la
placa. El tutorial **no** menciona ese repo, sus iteraciones ni las placas PYNQ.

## Estructura

- `Vivado/` es la raíz de Hog: `Hog/`, `Top/kr260_mcdma8/` (hog.conf, list/, hooks), `hog.sh`,
  `tcl/vivado_init.tcl`, `src/axis_ramp.vhd`, `sim/` (testbench + `run_tb_axis_ramp.sh`),
  `BD/kria_bd/` (solo `.bd` y wrapper versionados), `scripts/` (`kria_bd.tcl` = diseño base de
  Kria, `kr260_mcdma8_add.tcl` = rampas + FIFO + switch + MCDMA), `constraints/`, `Products/`
  (XSA y `.bit` **versionados**). Hog crea `Vivado/Projects/` y `Vivado/bin/` (ignorados). Rutas
  de `hog.conf` y listas relativas a `Vivado/`; en los hooks `$repo_path` = `Vivado/`.
- `Linux/overlay/`: `kr260_mcdma8.dtsi`, `shell.json`, `uio_bind.sh`.
- `Linux/mcdma/`: `driver/` (registros, sin Linux), `platform/` (UIO + XRT), `app/` (`ramp_test`,
  `stream8`), `sim/` (modelo para el PC, `make sim`).
- `docs/`: el tutorial (en inglés o español según decida el usuario; preguntar).

## Cómo trabajamos

- Conversación en **español**; commits, tags y PRs en **inglés**, **sin líneas `Co-Authored-By`**.
- Rama **`devFabian`**, nunca `main`. Commit cuando el usuario lo pida o al cerrar una etapa;
  **push solo cuando el usuario lo pida**.
- El usuario hace el block design en la GUI; Claude guía y revisa, no edita el `.bd` salvo que lo
  pida. HDL en **VHDL**.
- Código en las guías listo para copiar, con la salida esperada; nunca marcadores en el código.
- Verificar antes de entregar (compilar para aarch64, modelo simulado, xsim) y decir qué se probó.
- Contraseñas (ssh/sudo): las escribe el usuario, nunca Claude.

## Entorno

- Shell del usuario: **Git Bash**. Nunca tocar la instalación de Xilinx, `%APPDATA%` ni variables de
  entorno de Windows. En casa Xilinx está en `D:\Xilinx` (los scripts detectan `/c` o `/d`).
- `./Vivado/hog.sh CREATE kr260_mcdma8`; `./Vivado/hog.sh WORKFLOW -recreate kr260_mcdma8`.
  Commit antes del WORKFLOW; cerrar la GUI antes de `-recreate`; preguntar quién corre Vivado; nunca
  `source Vivado/Hog/Tcl/launch.tcl` desde la GUI. El wrapper regenerado se commitea.

## Lo aprendido que aplica aquí

- Hog: `EXPORT_XSA=true` (no reconoce `xck26` como Zynq); `board_connections` en
  `post-creation.tcl`; `synth_flow_mode` es propiedad del `.bd`. Riesgo sin probar: IP *locked* en
  un clon limpio (Hog genera los IP antes de `post-creation.tcl`).
- Switch: `ARB_ON_TLAST` 1, `ARB_ON_MAX_XFERS` 0, High TDEST 0x7; tras editar el BD revisar los
  parámetros no de fábrica. FIFO en modo paquete. **`HAS_TLAST` 1 y `TDEST_WIDTH` 4 fijados a mano**:
  el `.bd` solo guarda valores de usuario y, al recrear (CREATE limpio), Vivado aplica
  `ARB_ON_TLAST` antes de propagar TLAST, lo ignora y `ARB_ON_MAX_XFERS` 0 da error (probado en batch).
- Orden de compilación: Hog lo deja en manual (`DisplayOnly`) tras fijar el top, y en manual Vivado
  ignora los *module references* (`axis_ramp`). Con el orden en manual el `.bd` guarda las rampas con
  `ref_type: unknown` y un clon limpio no las reconstruye; con `All` quedan `hdl`.
  `post-creation.tcl` pone `source_mgmt_mode All`.
- `hog.conf`: `[synth_1] AUTO_INCREMENTAL_CHECKPOINT=0`, `[impl_1] BIN_FILE=1`; `platform.extensible`
  (`DSAExtensible`) va en `post-creation.tcl` porque el check de Hog la da por inválida. Nunca
  *Recreate hog.conf* (rompe BOARD_PART). El XSA de Hog sale `-fixed` igualmente.
- Mapa del `.bd`: MCDMA 0x8001_0000, ovf_gpio 0x8002_0000, ramp_gpio 0x8003_0000, LEDs 0x8004_0000;
  IRQ `pl_ps_irq1` = GIC 136..143 (SPI 104..111).
- `.bit.bin` = el `.bit` de Vivado **solo renombrado** (el cargador de la ZynqMP acepta la cabecera;
  probado 2026-12-17, sin `bootgen` ni `-bin_file`); `.dtbo` con `dtc -@` **en la placa**;
  `xmutil unloadapp` / `loadapp kr260_mcdma8`; `uio_bind.sh` (driver_override). No dar al MCDMA un
  `compatible` de `xilinx_dma`. `scp -O`. `.gitattributes` fuerza LF en `.sh/.dtsi/.json/.c/.h/Makefile`
  (con `core.autocrlf=true` un clon de Windows rompía `uio_bind.sh` en la placa).
- Build: no hacer clic ni seleccionar texto en la ventana del WORKFLOW (pausa Vivado; pareció un
  cuelgue de Hog tras la síntesis). Todo build sale `-dirty`: Vivado reescribe
  `BD/kria_bd/hdl/kria_bd_wrapper.vhd` (fecha y orden de puertos); pendiente moverlo a `src/`.
- Resultados de referencia: `ramp_test` 8/8 en 4102 µs; `stream8` P 16, coalescing 8: 250 IRQs/canal,
  CPU ~15 %; S2MM sostenido ~381 MB/s (P 8 pierde ~4,7 %).

## Estado

- [x] Repo creado: estructura Hog en `Vivado/`, archivos base copiados (HDL, BD, scripts, overlay, C).
- [x] `WORKFLOW -recreate` desde cero (2026-12-17): rampas `hdl`, switch con `HAS_TLAST`, síntesis
  Global; WNS +1,017 ns; `.bit` y XSA en `Vivado/Products/` (build `-dirty`, previo al commit;
  repetir tras el commit para una versión limpia). Una vez la exportación del XSA dio segfault
  en la segunda instancia de Vivado; al repetir funcionó.
- [x] Prueba en la placa desde clon limpio (2026-12-17): `ramp_test` 8/8 en 4102 µs; `stream8 16 8`
  2000/2000 por canal, 250 IRQs/canal, 0 descartados, 200 MB/s, CPU 15,9 %.
- [ ] Script que arme el paquete para `xmutil` (`.bit` renombrado, `.dtsi`, `shell.json`).
- [ ] Tutorial en `docs/` con el formato del ICTP: borrador en inglés en `docs/KR260_MCDMA_Lab.md`
  (camino A por comando / B en la GUI). Faltan las capturas 08, 09, 12, 14, 15 y 16 (marcadas con
  `<!-- SCREENSHOT NN -->`; las figuras nuevas del usuario están en `docs/image/KR260_MCDMA_Lab/`) y
  contrastarlo con el Lab 2 del ICTP (GitLab dio 429 al leerlo).
- [x] Historia en Hackster.io publicada por el usuario (2026-12-19), con su estilo (primera persona,
  enlaces a sus tutoriales UART/IIC de la KR260, pasos con respuesta esperada). Fuente:
  `docs/hackster_story.md`; el editor de Hackster no es Markdown: se pega desde el HTML de `pandoc`
  (`docs/hackster_story.html`, sin versionar). Sin contexto DUNE (no confirmado). URL pendiente.

Actualiza esta sección al cerrar cada etapa.
