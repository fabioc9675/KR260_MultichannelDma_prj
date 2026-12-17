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
  parámetros no de fábrica. FIFO en modo paquete.
- Mapa del `.bd`: MCDMA 0x8001_0000, ovf_gpio 0x8002_0000, ramp_gpio 0x8003_0000, LEDs 0x8004_0000;
  IRQ `pl_ps_irq1` = GIC 136..143 (SPI 104..111).
- `.bit.bin` con `bootgen -arch zynqmp -process_bitstream bin`; `.dtbo` con `dtc -@` **en la placa**;
  `xmutil unloadapp` / `loadapp kr260_mcdma8`; `uio_bind.sh` (driver_override). No dar al MCDMA un
  `compatible` de `xilinx_dma`. `scp -O`.
- Resultados de referencia: `ramp_test` 8/8 en 4102 µs; `stream8` P 16, coalescing 8: 250 IRQs/canal,
  CPU ~15 %; S2MM sostenido ~381 MB/s (P 8 pierde ~4,7 %).

## Estado

- [x] Repo creado: estructura Hog en `Vivado/`, archivos base copiados (HDL, BD, scripts, overlay, C).
- [ ] `./Vivado/hog.sh CREATE kr260_mcdma8` y WORKFLOW desde clon limpio; XSA en `Vivado/Products/`.
- [ ] Scripts para generar `.bit.bin` + `.dtbo` y paquete para `xmutil`.
- [ ] Tutorial en `docs/` con el formato del ICTP.

Actualiza esta sección al cerrar cada etapa.
