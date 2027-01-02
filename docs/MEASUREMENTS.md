# Mediciones históricas de la T14

Tablas de los informes de laboratorio. A y B se definen por serie. Los tiempos comparan variantes locales y no deben sumarse ni extrapolarse a otras máquinas. Las series 17 y 17B reutilizan pruebas anteriores. Las mediciones de intervalos entre envíos anteriores a la Serie 31 no se consideran fiables. [Comparación directa con upstream](../metal3/tests/serie31/README.md).

## Serie 08

**Evaluación del rendimiento**

| Patrón | p95 total A → B en ms | Variación |
|---|---|---|
| 16 conjuntos | 7,800 → 8,179 | +4,9 % |
| 64 conjuntos | 12,025 → 11,780 | −2,0 % |
| 64 permutados | 9,399 → 8,944 | −4,8 % |
| 65 conjuntos | 17,071 → 16,794 | −1,6 % |
| 128 conjuntos | 18,249 → 17,826 | −2,3 % |
| Fijo | 8,477 → 4,806 | −43,3 % |

**Controles con trabajo fijo**

| Modalidad | cand2c (ms) | Memoria (ms) |
|---|---:|---:|
| Una cola | 42,49 | 48,48 |
| Cuatro colas, un hilo | 49,35 | 49,21 |
| Cuatro colas, cuatro hilos | 42,89 | 49,68 |

## Serie 09

**XeGfx · Repetición controlada de las regresiones**

| Trabajo | n por versión | Mediana A / B (ms) | Cambio | p95 A / B (ms) | Cambio | B más rápida en mediana |
|---|---:|---:|---:|---:|---:|---:|
| 2048 1q | 30 | 46.921 / 46.992 | +0.1% | 67.160 / 67.297 | +0.2% | 3/6 |
| 2048 4q_hilo | 30 | 47.695 / 49.116 | +3.0% | 65.718 / 73.313 | +11.6% | 2/6 |
| 2048 4q_hilos | 30 | 49.932 / 43.954 | -12.0% | 58.285 / 53.112 | -8.9% | 6/6 |
| 3008 1q | 30 | 65.517 / 65.723 | +0.3% | 83.322 / 89.934 | +7.9% | 2/6 |
| 3008 4q_hilo | 30 | 65.604 / 66.529 | +1.4% | 85.457 / 99.446 | +16.4% | 3/6 |
| 3008 4q_hilos | 30 | 66.057 / 65.687 | -0.6% | 90.751 / 112.619 | +24.1% | 2/6 |
| 64 cycle encode_ms | 90 | 1.954 / 2.125 | +8.8% | 5.117 / 4.889 | -4.5% | 1/6 |
| 64 cycle total_ms | 90 | 5.402 / 5.586 | +3.4% | 10.099 / 10.488 | +3.9% | 2/6 |
| 64 fixed encode_ms | 90 | 0.617 / 0.615 | -0.3% | 1.718 / 1.586 | -7.7% | 4/6 |
| 64 fixed total_ms | 90 | 2.110 / 2.134 | +1.1% | 5.910 / 5.672 | -4.0% | 1/6 |
| 65 cycle encode_ms | 90 | 3.927 / 3.912 | -0.4% | 8.520 / 7.220 | -15.3% | 3/6 |
| 65 cycle total_ms | 90 | 8.229 / 8.176 | -0.6% | 15.248 / 14.766 | -3.2% | 5/6 |
| 65 fixed encode_ms | 90 | 0.530 / 0.506 | -4.6% | 1.534 / 1.952 | +27.3% | 3/6 |
| 65 fixed total_ms | 90 | 2.014 / 1.998 | -0.7% | 6.072 / 6.379 | +5.1% | 4/6 |

## Serie 10

**Control de 64 comandos**

| Modalidad | p95 individual con 16 | Con 32 | Pares favorables a 32 | Mediana de tanda con 16 → 32 |
|---|---:|---:|---:|---:|
| Una cola | 0,542 ms | 0,732 ms | 0/6 | 140,56 → 142,40 ms |
| Cuatro colas, un hilo | 66,088 ms | 42,753 ms | 6/6 | 144,24 → 144,05 ms |
| Cuatro colas, cuatro hilos | 69,198 ms | 47,582 ms | 6/6 | 152,52 → 136,95 ms |

## Serie 11

**Comparación**

|Comandos|Colas / hilos|p95 aviso con 16 / auto / 32 (ms)|Cambio auto vs 16|Pares favorables|p95 tanda 16 / auto / 32 (ms)|Cambio auto vs 16|
|---|---|---|---|---|---|---|
|32|1q|0.73 / 0.72 / 0.73|-1.1%|3/6|99.34 / 96.06 / 97.78|-3.3%|
|32|4q_hilo|21.91 / 0.78 / 0.92|-96.5%|6/6|91.18 / 99.06 / 96.94|+8.6%|
|32|4q_hilos|21.70 / 10.54 / 10.42|-51.4%|6/6|93.03 / 92.69 / 96.88|-0.4%|
|64|1q|0.76 / 0.76 / 0.75|-0.2%|4/6|177.20 / 169.06 / 176.17|-4.6%|
|64|4q_hilo|62.28 / 42.27 / 43.17|-32.1%|6/6|178.89 / 183.48 / 165.48|+2.6%|
|64|4q_hilos|69.98 / 43.50 / 44.16|-37.8%|6/6|193.09 / 178.92 / 174.52|-7.3%|

## Serie 12

**Sincronizar la producción con el refresco**

|Operación|Sentido|Desde la solicitud (ms)|Desde AppKit (ms)|Cadencia (ms)|Pares favorables desde solicitud|
|---|---|---|---|---|---|
| Pantalla completa | entrada | 801.74 → 747.97 | 93.06 → 82.61 | 16.65 → 16.65 | 2 /2 |
| Pantalla completa | salida | 864.38 → 787.07 | 184.03 → 104.88 | 16.65 → 16.65 | 1 /2 |
| Zoom | entrada | 428.76 → 420.72 | 81.03 → 72.38 | 16.65 → 16.66 | 1 /2 |
| Zoom | salida | 428.97 → 420.45 | 80.19 → 72.17 | 16.65 → 16.65 | 1 /2 |

## Serie 13

**Método**

|Caso|Nueva (ms)|Solo superficie (ms)|Ambas (ms)|Cambio mediana|Cambio p95|Bloques con menor p95|
|---|---|---|---|---|---|---|
|window|2.037 / 9.052|1.032 / 7.514|1.021 / 7.619|-49.9%|-15.8%|11/12|
|full|6.391 / 13.105|2.638 / 9.582|2.742 / 9.583|-57.1%|-26.9%|12/12|
|restore|2.239 / 8.775|1.078 / 8.361|0.999 / 7.872|-55.4%|-10.3%|8/12|
|transient|2.651 / 9.048|2.778 / 9.741|2.717 / 9.597|+2.5%|+6.1%|6/12|

## Serie 14

**Rendimiento de cuatro bandas**

|Tamaño|Modo|Mediana CPU + GPU|p95 CPU + GPU|Mediana GPU|p95 GPU|Bloques con menor mediana que A|
|---|---|---:|---:|---:|---:|---:|
|window|A|0.994|6.805|0.288|0.378|—|
|window|B|0.949|6.989|0.259|0.344|6|
|window|C|1.287|8.026|0.568|0.699|0|
|window|D|1.132|7.445|0.433|0.485|0|
|full|A|3.663|10.579|2.850|3.664|—|
|full|B|2.748|9.878|1.969|8.864|8|
|full|C|3.170|10.030|2.486|3.094|7|
|full|D|2.860|8.501|2.210|2.569|8|
|external|A|1.519|7.030|0.668|0.754|—|
|external|B|1.473|7.861|0.658|0.761|6|
|external|C|1.464|6.614|0.646|0.763|7|
|external|D|1.542|7.555|0.681|0.776|5|

**Control de ocho capas**

|Tamaño|Modo|Mediana CPU + GPU|p95 CPU + GPU|Mediana GPU|p95 GPU|Bloques con menor mediana que A|
|---|---|---:|---:|---:|---:|---:|
|window|A|1.545|7.211|0.648|0.781|—|
|window|B|1.312|8.112|0.502|0.602|8|
|window|C|3.800|11.027|2.877|9.915|0|
|window|D|2.736|9.188|1.799|2.449|0|
|full|A|22.046|31.533|20.843|28.844|—|
|full|B|5.128|12.817|4.347|11.763|8|
|full|C|23.966|33.099|22.528|31.679|2|
|full|D|17.546|25.960|16.354|24.147|7|
|external|A|1.953|8.281|1.017|1.310|—|
|external|B|2.018|8.795|1.050|1.367|5|
|external|C|2.079|8.003|1.042|1.310|1|
|external|D|2.100|6.138|1.032|1.268|3|

## Serie 15

**Resultados**

| Condición | Sección | 1er cuadro p50 | p95 | máx | exec p50 | cola p50 | ok / mismatches |
|---|---|---:|---:|---:|---:|---:|---:|
| AC | `primer_toque` | 3,762 | 3,999 | 3,999 | 1,4727 | 1,284 | 10 / 0 |
| Batería | `primer_toque` | 3,528 | 3,907 | 3,907 | 1,4723 | 1,258 | 10 / 0 |
| AC | `rafagas_repetidas` | 3,289 | 3,914 | 3,914 | 1,4733 | 1,174 | 10 / 0 |
| Batería | `rafagas_repetidas` | 3,587 | 3,832 | 3,832 | 1,4730 | 0,745 | 10 / 0 |

**Sonda visible (`boost_window_probe` v2)**

| Fase | Ventanas | AC `late` / `boost` / `steady` | AC piso | Batería `late` / `boost` / `steady` | Batería piso |
|---|---:|---:|---:|---:|---:|
| `idle` | 0 | 0 / 0 / 0 | 0/40 | 0 / 0 / 0 | 0/40 |
| `baseline_light` | 1 opaca | 1 / 1 / 0 | 4/40 (t=2,10–2,25) | 2 / 1 / 0 | 5/40 (t=2,05–2,25) |
| `heavy_short` | 6 translúcidas | 144 / 1 / 0 | 79/80 (t=4,05–7,95) | 133 / 1 / 0 | 78/80 (t=4,10–7,95) |
| `recovery` | 1 opaca | 5 / 0 / 0 | 6/39 (t=8,00–8,30) | 6 / 0 / 0 | 6/40 (t=8,00–8,25) |
| `heavy_steady` | 6 translúcidas | 442 / 1 / 66 | 204/240 (t=10,15–20,30) | 418 / 1 / 62 | 203/240 (t=10,20–20,30) |
| `final_light` | 1 opaca | 4 / 0 / 4 | 0/40 | 5 / 0 / 5 | 0/40 |

**`powermetrics` en AC**

| Fase | n PM | Paquete W medio (mín–máx) | GPU Active % | `late` / `boost` | Piso |
|---|---:|---:|---:|---:|---:|
| pre (9 s) | 18 | 5,82 (3,96–9,96) | 1,1 | — | — |
| `idle` | 4 | 6,55 (5,49–7,55) | 2,5 | 0 / 0 | 0 % |
| `baseline_light` | 4 | 9,90 (8,79–12,15) | 27,8 | 1 / 1 | 10 % |
| `heavy_short` | 8 | 15,26 (12,41–18,29) | 95,0 | 144 / 1 | 99 % |
| `recovery` | 4 | 9,34 (6,75–10,47) | 31,7 | 5 / 0 | 15 % |
| `heavy_steady` | 24 | 13,65 (10,58–18,31) | 94,6 | 442 / 1 | 85 % |
| `final_light` | 3 | 7,20 (6,69–8,05) | 26,3 | 4 / 0 | 0 % |
| post (15 s) | 31 | 6,15 (4,35–15,38) | 3,0 | — | — |

## Serie 16

**Cómputo · 12 kernels**

| Métrica (ms) | Frío p50 / p95 / máx | Caliente p50 / p95 / máx | Aceleración p50 |
|---|---:|---:|---:|
| `lib_ms` | 42,751 / 50,838 / 50,838 | 3,312 / 4,311 / 4,311 | **12,91×** |
| `fn_ms` (n=60) | 3,6761 / 6,5167 / 13,9349 | 0,4062 / 1,2727 / 12,2443 | **9,05×** |
| Primer `pso_ms` (n=5) | 100,0065 / 155,5867 / 155,5867 | 88,7314 / 268,9976 / 268,9976 | 1,13× |
| Restantes `pso_ms` (n=55) | 0,9198 / 1,3706 / 2,4369 | 0,4757 / 1,1037 / 5,7697 | **1,93×** |
| `total_ms` (n=5) | 371,731 / 499,033 / 499,033 | 308,376 / 694,336 / 694,336 | 1,21× |

**Gráficos · 1 vértice + 8 fragmentos, 64×64**

| Métrica (ms) | Frío p50 / p95 / máx | Caliente p50 / p95 / máx | Aceleración p50 |
|---|---:|---:|---:|
| `lib_ms` | 32,298 / 35,403 / 35,403 | 3,745 / 7,533 / 7,533 | **8,62×** |
| `vfn_ms` (n=5) | 5,6501 / 7,4971 / 7,4971 | 0,8256 / 2,0879 / 2,0879 | **6,84×** |
| `fn_ms` (n=40) | 1,979 / 3,8309 / 4,2824 | 0,505 / 0,9167 / 1,1654 | **3,92×** |
| Primer `pso_ms` (n=5) | 96,2353 / 140,8196 / 140,8196 | 88,7209 / 220,4792 / 220,4792 | 1,08× |
| Restantes `pso_ms` (n=35) | 1,3934 / 3,6546 / 5,1779 | 1,0202 / 1,6081 / 1,7091 | **1,37×** |
| `draw_ms` (n=40) | 0,9525 / 5,7435 / 7,0958 | 0,8707 / 3,3296 / 7,5211 | 1,09× |
| `total_ms` (n=5) | 354,300 / 390,479 / 390,479 | 288,899 / 428,276 / 428,276 | 1,23× |

**Repetición de pipelines · 600 creaciones por corrida**

| Índice(s) | n | p50 (ms) | p95 (ms) | máx (ms) |
|---|---:|---:|---:|---:|
| 0 | 5 | 69,5465 | 75,1441 | 75,1441 |
| 1–255 | 1275 | 0,0601 | 0,1573 | 0,5049 |
| 256 (rotación) | 5 | 0,1557 | 0,5502 | 0,5502 |
| 257–511 | 1275 | 0,0596 | 0,1523 | 0,3344 |
| 512 (rotación) | 5 | 0,1814 | 0,3163 | 0,3163 |
| 513–599 | 435 | 0,0641 | 0,1527 | 0,2859 |
| 1–599 (todo el tramo estable) | 2995 | 0,0607 | 0,1567 | 0,5502 |

**Control `NVMTL_SPVCACHE_OFF=1`**

| Caso | `fn_ms` p50 / p95 / máx (ms) | Archivos / bytes en `spvcache` | Evidencia |
|---|---:|---:|---|
| Carpeta nueva (2 procesos) | 4,2179 / 6,7646 / 7,5862 | 24 / 34 654 B (12 `kernel`, 12 `refl1`, sin `low1`) | 0 aciertos; 8 fallos en las primeras 8 líneas; 12/12 correctos |
| Carpeta caliente (2 procesos) | 4,4489 / 26,7651 / 101,7473 | 36 / 61 798 B (mismos conteos que el llenado) | 0 aciertos; 8 fallos; 12/12 correctos |

**Poda con tope de 1 MiB**

| Paso | Archivos | Bytes | MiB | Etapas |
|---|---:|---:|---:|---|
| `trim_bulk_fill` (llenado) | 768 | 1 398 352 | 1,3336 | 384 `kernel`, 384 `low1` |
| `trim_trigger` (gatillo, corpus) | 497 | 899 694 | 0,8580 | 242 `kernel`, 243 `low1`, 12 `refl1` |
| `trim_after` (corpus posterior) | 497 | 899 694 | 0,8580 | igual que el anterior |

## Serie 17

**Descriptores (`cand2c`)**

| Brazo / control | n por config | `fixed` total p50 (ms) | `cycle` `encode_ms` p50 (ms) | `cycle` total p50 (ms) | Log del plugin |
|---|---:|---:|---:|---:|---|
| Línea base | 5 | 2,6667 | 3,6508 | 8,7086 | `NVMTL_DESC_CACHE=unset` |
| Default (`unset`) | 15 | 2,7286 | 1,6199 | 5,2004 | `bound again … WAYS=64` |
| W8 | 15 | 2,6708 | 4,7524 | 9,0971 | `WAYS=8` |
| W16 | 5 | 3,4704 | 4,4767 | 9,1768 | `WAYS=16` |
| W32 | 5 | 3,0085 | 4,9002 | 12,9736 | `WAYS=32` |
| W64 | 5 | 2,6066 | 1,4749 | 5,1010 | `WAYS=64` |
| W1 | 5 | 2,7991 | 3,7975 | 8,0584 | `WAYS=1` |
| Apagado (`NVMTL_DESC_CACHE=0`) | 5 | 7,2171 | 3,4087 | 8,5781 | `not kept … CACHE=0, WAYS=64` |
| `WAYS=0` (clampeado) | 5 | 2,7175 | 4,7728 | 10,5824 | `bound again … WAYS=1` |
| `WAYS=999` (clampeado) | 5 | 3,0597 | 1,7552 | 5,8022 | `bound again … WAYS=64` |

**Shaders, caché aislada y repetición**

| Brazo | Tipo | Frío total p50 (ms) | Caliente total p50 (ms) | Frío `fn_ms` p50 (ms) | Caliente `fn_ms` p50 (ms) | `lib_ms` frío → caliente (ms) |
|---|---|---:|---:|---:|---:|---|
| baseline | cómputo | 242,627 | 144,716 | 2,8683 | 0,3161 | 30,122 → 2,877 |
| `cand2c` | cómputo | 213,743 | 146,353 | 2,5388 | 0,2845 | 32,311 → 4,098 |
| baseline | render | 146,737 | 139,905 | 1,0911 | 0,2586 | 21,699 → 2,704 |
| `cand2c` | render | 224,879 | 176,622 | 1,3028 | 0,3844 | 31,045 → 4,139 |

**Memoria**

| Escenario | Brazo | `delta_held_bytes` | `delta_released_bytes` |
|---|---|---:|---:|
| simple | baseline | 1 789 952 B | 1 892 352 B |
| simple | `cand2c` | 1 554 432 B | 1 658 880 B |
| wide | baseline | 38 297 600 B | 43 403 264 B |
| wide | `cand2c` | 50 272 256 B | 49 588 224 B |

## Serie 17b

**Controles adaptativos (sondas de la Serie 11 y sonda de eventos)**

| Sonda / modo | Pico en vuelo | Secuencia de límites | Resultado |
|---|---:|---|---|
| `s11_unica` default | 16 | `16` | 5/5 |
| `s11_unica` auto | 16 | `16` | 5/5 |
| `s11_unica` =16 | 16 | — (fijo) | 5/5 |
| `s11_unica` =32 | 32 | — (fijo) | 5/5 |
| `s11_cuatro` default | 32 | `16→32→16→32…` | 5/5 |
| `s11_cuatro` auto | 32 | `16→32→16→32…` | 5/5 |
| `s11_cuatro` =16 | 16 | — (fijo) | 5/5 |
| `s11_cuatro` =32 | 32 | — (fijo) | 4/4 |
| `adaptive_events` default | 18 | `16→32→16→32…` | 4/4 |
| `adaptive_events` auto | 16 | `16→32→16→32…` | 4/4 |
| `adaptive_events` =16 | 15 | — (fijo) | 3/3 |
| `adaptive_events` =32 | 13 | — (fijo) | 3/3 |

**Matriz de rendimiento adaptativa**

|Comandos|Colas / hilos|p95 aviso 16 / default / auto / 32 (ms)|default vs 16|Pares fav.|p95 tanda 16 / default / auto / 32 (ms)|default vs 16 (tanda)|
|---|---|---|---|---|---|---|
|32|1q|0.70 / 0.76 / 0.75 / 0.74|+8.5%|0/6|57.88 / 57.69 / 58.98 / 55.62|−0.3%|
|32|4q_hilo|15.61 / 0.77 / 0.77 / 0.76|−95.1%|6/6|55.05 / 56.30 / 58.85 / 57.96|+2.3%|
|32|4q_hilos|14.98 / 5.64 / 5.71 / 5.93|−62.4%|6/6|56.22 / 57.13 / 57.33 / 57.36|+1.6%|
|64|1q|0.74 / 0.79 / 0.79 / 0.85|+6.2%|1/6|115.26 / 125.75 / 113.17 / 113.41|+9.1%|
|64|4q_hilo|44.70 / 29.40 / 27.22 / 28.04|−34.2%|6/6|116.26 / 122.26 / 112.89 / 113.36|+5.2%|
|64|4q_hilos|50.77 / 32.81 / 30.75 / 32.70|−35.4%|6/6|117.86 / 118.75 / 113.34 / 111.38|+0.8%|

## Serie 18

**Aplicaciones reales**

| Aplicación | Entradas en ms | Salidas en ms | Mediana entrada / salida |
|---|---|---|---|
| ChatGPT | 1759, 1209, 1960 | 138, 132, 129 | 1759 / 132 |
| Chrome con vídeo local | 427, 334, 269 | 229, 156, 356 | 334 / 229 |

**Presentación en una ventana Metal propia**

| Medida en ms | Control entrada / salida | Con límite entrada / salida |
|---|---|---|
| Variante 1, latencia por cuadro | 63,42 / 64,41 | 63,35 / 64,74 |
| Variante 2, latencia por cuadro | 63,39 / 80,96 | 47,52 / 48,69 |
| Variante 2, desde solicitud al primer cuadro medido de tamaño final | 786,06 / 774,21 | 766,38 / 714,65 |
| Variante 2, desde notificación de AppKit a ese cuadro | 77,92 / 98,14 | 84,47 / 101,98 |

**Cambio experimental del plugin**

| Comandos y configuración | Aviso A / B | Lote A / B | Pares con aviso mejor |
|---|---|---|---|
| 32, una cola | 0,779 / 0,494 | 92,583 / 82,665 | 4 de 6 |
| 32, cuatro colas y un hilo | 0,869 / 0,582 | 92,759 / 92,540 | 4 de 6 |
| 32, cuatro colas y cuatro hilos | 6,500 / 5,633 | 99,061 / 86,100 | 4 de 6 |
| 64, una cola | 0,771 / 0,774 | 166,197 / 166,374 | 3 de 6 |
| 64, cuatro colas y un hilo | 40,985 / 39,628 | 165,346 / 160,916 | 3 de 6 |
| 64, cuatro colas y cuatro hilos | 44,681 / 44,613 | 163,244 / 164,944 | 3 de 6 |

## Serie 19

**Comparación**

| Escenario | A | B | Diferencia en tiempo | Pares favorables a B |
|---|---:|---:|---:|---:|
| Una escritura por comando | 22,743 | 21,198 | −6,8 % | 5/12 |
| Incluye escrituras dobles | 21,051 | 23,078 | +9,6 % | 5/12 |
| Incluye comandos vacíos | 13,167 | 14,118 | +7,2 % | 6/12 |
| 880 × 490 | 1,093 | 1,167 | +6,8 % | 1/6 |
| 1920 × 1080 | 3,489 | 4,032 | +15,6 % | 1/6 |

## Serie 20

**Resultado de la comparación de envío**

| Carga | Commit A / B | Aviso A / B | Lote A / B |
|---|---|---|---|
| Una cola | 0,177 / 0,038 | 0,726 / 0,456 | 107,33 / 115,44 |
| Cuatro colas, un hilo | 0,189 / 0,035 | 32,508 / 53,863 | 110,67 / 115,79 |
| Cuatro colas, cuatro hilos | 0,983 / 0,417 | 38,752 / 66,874 | 110,00 / 113,89 |

## Serie 21

**Validación con la GPU**

| Carga | Serie 17B | Candidato final | Cambio de tiempo | Pares favorables |
|---|---:|---:|---:|---:|
| Lote de 48 comandos | 14,825 | 17,959 | +21,14 % | 2/4 |
| Render con IOSurface | 1,730 | 1,809 | +4,55 % | 1/4 |
| Lote de 64 comandos de cómputo | 155,861 | 132,240 | −15,15 % | 3/4 |

## Serie 22

**Escalado con la copia instrumentada**

| Superficies | Mediana Vulkan completa → selectiva (µs) | Mediana lote completo → selectivo (ms) |
|---|---|---|
| 8 | 40,97 → 34,15 | 15,93 → 14,94 |
| 32 | 59,76 → 41,21 | 17,43 → 14,49 |
| 128 | 171,11 → 42,89 | 25,11 → 15,98 |

**Repetición sin instrumentación del envío**

| Superficies | Lote completo → selectivo | Cambio | Peor lote completo → selectivo | Pares favorables en mediana |
|---|---|---|---|---|
| 32 | 26,45 → 23,53 ms | −11,0 % | 39,72 → 43,31 ms | 4/6 |
| 128 | 32,19 → 24,22 ms | −24,7 % | 53,88 → 54,84 ms | 4/6 |

## Serie 23

**Cargas mixtas con cuatro colas**

| Superficies | Modo | Lote A → B en ms | Peor lote A → B en ms | Pico de huella A → B en MiB |
|---|---|---|---|---|
| 32 | Completo | 13,09 → 9,69 | 22,22 → 16,84 | 11,87 → 11,70 |
| 32 | Selectivo | 11,12 → 7,84 | 17,20 → 16,81 | 11,77 → 11,62 |
| 128 | Completo | 21,05 → 22,87 | 27,90 → 35,46 | 19,29 → 19,15 |
| 128 | Selectivo | 8,66 → 8,63 | 15,36 → 15,54 | 19,03 → 19,07 |

## Serie 24

**4.2 Colas concurrentes **

| Configuración | Métrica | Serie 23 | Serie 24 | Cambio | Pares S24 mejor |
|---|---|---:|---:|---:|---:|
| **`1q`** | `commit` p95 (`submit_ms`) | 0,173 | **0,040** | **−76,85 %** | **6/6** |
| **`1q`** | `aviso` p95 (`completion_delay_ms`) | 0,558 | **0,507** | **−9,07 %** | 4/6 |
| **`1q`** | `lote` mediana (`makespan_ms`) | 105,221 | **104,969** | −0,24 % | 4/6 |
| **`4q_hilo`** | `commit` p95 (`submit_ms`) | 0,199 | **0,039** | **−80,42 %** | **6/6** |
| **`4q_hilo`** | `aviso` p95 (`completion_delay_ms`) | 27,644 | **2,239** | **−91,90 %** | **6/6** |
| **`4q_hilo`** | `lote` mediana (`makespan_ms`) | 103,807 | 103,957 | +0,14 % | 2/6 |
| **`4q_hilos`** | `commit` p95 (`submit_ms`) | 0,945 | **0,096** | **−89,81 %** | **6/6** |
| **`4q_hilos`** | `aviso` p95 (`completion_delay_ms`) | 33,997 | **8,337** | **−75,48 %** | **6/6** |
| **`4q_hilos`** | `total_ms` p95 | 96,801 | **95,561** | −1,28 % | 5/6 |
| **`4q_hilos`** | `lote` mediana (`makespan_ms`) | 104,617 | **103,682** | −0,89 % | **6/6** |

**4.3 Memoria compartida y 4 colas **

| Superficies | Modo | Lote S23 → S24 (ms) | Peor lote S23 → S24 (ms) | Pico mem S23 → S24 (MiB) | Pares S24 mejor (lote / peor) |
|---|---|---:|---:|---:|---:|
| **32** | Completo (0) | 8,428 → **5,039** (−40,21 %) | 10,927 → **6,711** (−38,58 %) | 12,268 → 12,420 | **6/6 · 6/6** |
| **32** | Selectivo (1) | 6,893 → **5,342** (−22,50 %) | 9,650 → **7,067** (−26,77 %) | 12,297 → 12,523 | **6/6 · 6/6** |
| **128** | Completo (0) | 14,351 → **9,914** (−30,92 %) | 18,161 → **12,543** (−30,93 %) | 19,777 → 19,807 | **6/6 · 6/6** |
| **128** | Selectivo (1) | 8,017 → **5,544** (−30,85 %) | 10,559 → **7,360** (−30,30 %) | 19,729 → 19,820 | **6/6 · 6/6** |

## Serie 24B

**Resultados de GPU**

| Métrica en ms | Serie 23 | Serie 24B | Pares favorables a 24B |
|---|---:|---:|---:|
| Envío p95 con cuatro hilos | 1,141 | 0,098 | 4/4 |
| Aviso p95 con cuatro hilos | 53,250 | 1,720 | 4/4 |
| Lote de cómputo mediano | 174,085 | 161,868 | 3/4 |
| Lote mixto mediano | 8,988 | 7,306 | 4/4 |
| Peor lote mixto | 21,220 | 25,449 | 1/4 |
| Repetición, lote mixto mediano | 18,500 | 5,115 | 7/8 |
| Repetición, peor lote mixto | 30,857 | 18,664 | 5/8 |

## Serie 25

**Serie 25 · diagnóstico sobre 24B**

| Ejecución | Mayor intervalo (ms) | Descartes acumulados durante la medición | Mayor Flush de rasterización (ms) | Mayor envío a Core Animation (ms) |
|---|---:|---:|---:|---:|
| Original |186,9|24|182,61|10,16|
| Control con RSS |155,0|19|109,25|6,86|
| Sin aceleración de decodificación con RSS |135,2|16|132,03|6,18|

## Serie 26

**Resultados**

| Fase | p95 ms | p99 ms |
|---|---:|---:|
| Adquirir mutex |0,00035|0,00070|
| vkQueueSubmit |0,225|0,543|
| Antes de iniciar espera |66,15|76,14|
| Esperar la señal |10,49|12,03|

**Resultados**

| Métrica | Adaptativo | Fijo en 16 |
|---|---:|---:|
| Mediana de lote |68,76 ms|69,03 ms|
| p99 total por comando |66,01 ms|69,77 ms|
| p99 desde fin GPU hasta aviso |4,89 ms|3,02 ms|

## Serie 27

**Comparación confirmatoria**

| Métrica en ms | Tres buffers | Dos buffers |
|---|---:|---:|
| Cadencia mediana estable |16,65|16,65|
| Fin GPU a presentación estable, mediana |48,38|47,42|
| Fin GPU a presentación estable, p95 |64,79|48,46|
| Fin GPU a presentación estable, p99 |79,34|48,58|
| Entrada AppKit, mediana |654,06|649,62|
| Salida AppKit, mediana |631,62|639,75|
| Mayor espera de nextDrawable dentro de cada transición, mediana |558,50|563,54|

## Serie 28

**Serie 28 · disponibilidad de superficies en la T14**

| Variante | Duración mediana (ms) | Mayor espera solapada de nextDrawable (ms) | Primer cuadro del tamaño final tras el aviso (ms) |
|---|---:|---:|---:|
| A · pantalla completa, dibujo continuo |611,77|547,25|85,06|
| S · capa Metal sin bucle de dibujo |617,38|—|—|
| D · cambio de drawableSize al terminar |610,50|568,64|90,47|
| P · ventana sin CAMetalLayer propia |626,31|—|—|
| Zoom con dibujo |348,61|16,87|80,00|
| Zoom sin capa propia |348,51|—|—|

## Serie 29

**3.2 Fragmentación con buffer persistente vivo en GPU real (`probe_pool_persist.m`, 4 rondas alternadas, `bad=0`)**

| Versión | Latencia mediana de asignación | RAM física extra (`delta_mib`) | Bloques mapeados |
|---|---:|---:|---|
| **24B (instalada)** | 70,240 ms | +31,48 MiB | `[3, 3, 3, 3]` |
| **25F (candidato previo)** | 83,540 ms | +31,33 MiB | `[3, 3, 3, 3]` |
| **Serie 29** | **1,430 ms (−98,0 %, 49×)** | **+0,01 MiB (−31,5 MiB)** | **`[2, 2, 2, 2]`** |

**4.2 Colas concurrentes **

| Configuración | Métrica | 24B (ms) | Serie 29 (ms) | Cambio | Pares S29 mejor |
|---|---|---:|---:|---:|---:|
| **`1q`** | `submit_ms` p95 / `total_ms` p95 | 0,035 / 93,900 | 0,044 / **93,202** | +25,20 % / −0,74 % | 1/6 · 4/6 |
| **`1q`** | `completion_delay_ms` p95 / `makespan` med | 0,494 / 105,776 | 0,683 / **105,506** | +38,27 % / −0,26 % | 0/6 · 4/6 |
| **`4q_hilo`** | `submit_ms` p95 / `total_ms` p95 | 0,040 / 93,139 | **0,040 / 92,705** | −2,09 % / −0,47 % | 4/6 · 4/6 |
| **`4q_hilos`** | `completion_delay_ms` p95 | 2,298 | **1,936** | **−15,74 %** | **6/6** |
| **`4q_hilos`** | `total_ms` p95 / `makespan` med | 96,174 / 104,329 | **96,052** / 104,579 | −0,13 % / +0,24 % | 3/6 · 3/6 |

**4.3 Memoria compartida y 4 colas **

| Superficies | Modo | Lote 24B → S29 (ms) | Peor lote 24B → S29 (ms) | Pico mem 24B → S29 (MiB) |
|---|---|---:|---:|---:|
| **32** | Completo (0) | 4,142 → **3,776** | 8,887 → **5,510** | 12,545 → 12,541 |
| **32** | Selectivo (1) | 3,897 → **3,674** | 5,268 → **4,617** | 12,486 → 12,549 |
| **128** | Completo (0) | 7,963 → 8,442 | 8,598 → 10,719 | 20,018 → 20,350 |
| **128** | Selectivo (1) | 3,640 → 3,727 | 5,076 → **4,785** (5/6) | 19,904 → 19,994 |

## Serie 30

**4.1 Reducción directa de sobrecarga de kernel y CPU (`lista-objetos` y `lista-uso`, 4 pares alternados)**

| Prueba | Métrica | Serie 29 (default) | Serie 30 (default) | Cambio | Pares S30 mejor |
|---|---|---:|---:|---:|---:|
| **`lista-objetos`** (150 tex privadas, 1.500 envíos) | BOs por `execbuf` | 58,0 | **21,0** | **−63,79 %** | **4/4** |
| **`lista-objetos`** | Kernel (`debug.xegfx_eb`) | 44,0 µs/envío | **22,0 µs/envío** | **−50,00 %** | **4/4** |
| **`lista-objetos`** | CPU del proceso | 154,5 µs/envío | **136,0 µs/envío** | **−11,97 %** | **4/4** |
| **`lista-uso`** (150 `IOSurface` + 150 buf, 600 cuadros) | BOs por `execbuf` | 153,5 | **42,5** | **−72,31 %** | **4/4** |
| **`lista-uso`** | Kernel (`debug.xegfx_eb`) | 204,0 µs/envío | **111,5 µs/envío** | **−45,34 %** | **4/4** |
| **`lista-uso`** | CPU del proceso | 731,5 µs/cuadro | **579,5 µs/cuadro** | **−20,78 %** | **4/4** |

**4.2 Memoria compartida y 4 colas **

| Superficies | Lote S29 → S30 (ms) | Peor lote S29 → S30 (ms) | Pico mem S29 → S30 (MiB) | Pares S30 mejor (lote / peor) |
|---|---:|---:|---:|---:|
| **32** | 4,545 → **4,491** (−1,19 %) | 6,153 → 6,425 (+4,41 %) | 12,87 → 12,90 | 4/6 · 4/6 |
| **128** | 9,063 → **4,522 (−50,11 %)** | 10,064 → **7,139 (−29,07 %)** | 20,09 → 20,22 | **6/6 · 6/6** |
