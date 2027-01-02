# Presentación tras pantalla completa · Serie 31
Ventana sintética CAMetalLayer, orden 3/2/2/3 superficies, cuatro ciclos por ejecución. Se verificó la geometría en 32 transiciones y se descartó el primer ciclo de cada ejecución para calcular las medianas. En las 24 restantes el primer drawable del tamaño objetivo adquirido tras el final de AppKit tuvo presentedTime cero. El registro no permite identificar quién lo descartó.

| Mediana en ms | Tres | Dos |
|---|---:|---:|
| Transición AppKit |607,82|604,74|
| Primera superficie de destino disponible |20,54|19,70|
| Adquisición del primer cuadro con presentación registrada |37,53|34,86|
| Desde esa adquisición hasta el callback de finalización |1,48|1,46|
| Desde ese callback hasta presentedTime |47,25|30,84|
| Desde el final de AppKit hasta presentedTime |87,08|69,77|

Las medianas independientes no son aditivas. El callback incluye preparación y ejecución, y la espera posterior no identifica por sí sola el componente responsable. No se midió la pantalla físicamente. No se cambió el controlador ni la configuración de aplicaciones. Los valores proceden del registro de presentaciones de la sonda.
