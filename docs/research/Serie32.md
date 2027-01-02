# Serie 32 · prueba adaptativa en aplicación
Serie 31 instalada. Se cambió maximumDrawableCount solo en la capa de la sonda al entrar o salir de pantalla completa. Se pasó de tres a dos y se programó la restauración a tres 180 ms después del fin de AppKit. Se verificaron los límites en las 16 transiciones adaptativas. Orden control, adaptativo, adaptativo, control. Geometría correcta en las 32 transiciones. Se excluyó el primer ciclo de cada ejecución.

|Mediana en ms|Control|Adaptativo|
|---|---:|---:|
|AppKit|599,13|600,72|
|Fin de AppKit a primera presentación registrada al tamaño objetivo|88,58|71,84|
|Inicio a esa presentación, calculado por transición|688,35|670,40|
|Fin de trabajo gráfico a presentación|47,44|30,50|

En ambos modos hubo 30 presentaciones de mediana entre 100 y 600 ms tras AppKit. Hubo cinco intervalos mayores de 25 ms en control y tres en adaptativo. Muestra corta para concluir estabilidad sostenida. La primera superficie adquirida al tamaño objetivo tras la transición registró presentedTime cero en 12/12 casos por modo. No se atribuye el descarte a un componente concreto. No se debe modificar desde el controlador la capa propiedad de otra aplicación sin comprobar concurrencia y requisitos de la aplicación.

[Datos por transición](series32.txt). Cada fila individual incluye archivo, sentido, marca cero inicial, adquisición inicial, adquisición presentada, tiempo hasta finalización, espera posterior, presentación relativa al fin, duración AppKit, marcas cero, cuadros posteriores, intervalo máximo e intervalos mayores de 25 ms.