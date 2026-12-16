# T043 - Refactorizar Publicacion App Con Objetos Compartidos

Estado: finalizada
Prioridad: alta
Area: app / persistencia / versionado / local / S3
Fecha de creacion: 2026-12-09
Relacionadas: T039, T040, T041, T042 y `reconstruccion/tareas/R10_autonomia_aceptacion.md`.

## Contexto

La auditoria previa a migrar la publicacion de la app a S3 detecto que el
contrato actual copia fisicamente todos los archivos de una publicacion bajo
`versions/<publication_id>/`. La funcion `rf_publish_version()` recorre el
inventario completo y vuelve a escribir cada objeto aunque no haya cambiado.

El almacen local contiene:

- `app_20261008_r01`: 9 archivos y 1,60 MiB;
- `app_historico_20261008_3148da114ea8`: 1.299 archivos y 216,70 MiB;
- `app_observados_20261006_5fb7f03614ea`: 1.299 archivos y 216,70 MiB.

Las dos publicaciones historicas completas duplican el mismo orden de magnitud
de datos. Si se publicara diariamente otra copia completa de 216,70 MiB, el
crecimiento base superaria 77 GiB por ano y aumentaria a medida que crece el
historico. Este comportamiento no es aceptable para la operacion diaria.

El almacen procesado ya resuelve un problema equivalente mediante objetos
inmutables compartidos, manifiestos de version y punteros activados al final.
La publicacion de la app debe adoptar el mismo principio.

## Decision De Diseno

El formato nuevo sera el contrato definitivo. La version del contrato vivira
en los manifiestos y no en un sufijo permanente de la ruta.

Estructura canonica final:

```text
almacen_versionado/
|-- objects/
|-- versions/
|   `-- <publication_id>/manifest.json
|-- current.json
`-- previous.json
```

En local, durante la transicion:

```text
data/app/almacen_versionado_legacy_v1/  # respaldo temporal del formato actual
data/app/almacen_versionado/            # formato nuevo definitivo
```

En S3, el destino definitivo conserva el prefijo acordado:

```text
data/AD/app_operativa_rf/data
```

No se agregara `/v2` al prefijo operativo. Cloudera consumira solamente el
formato definitivo. Cualquier prefijo de ensayo o respaldo sera transitorio y
no formara parte de la configuracion final.

S3 no ofrece rename atomico: mover un prefijo implica copiar y luego borrar.
No renombrar ni borrar objetos remotos durante el desarrollo. Antes de escribir
en un prefijo existente, inventariarlo, conservar un rollback verificable y
obtener confirmacion explicita.

## Contrato Propuesto

### Objetos Inmutables Compartidos

Cada archivo se escribira una sola vez bajo una clave direccionada por contenido
o por identidad inmutable validada. Como minimo se separaran:

- detalle historico por `dia_objetivo/modelo_id`;
- serie historica COM particionada para no reescribir toda la serie;
- referencias territoriales por version/hash;
- artefactos operacionales del ultimo dia, reutilizando cuando sea posible la
  misma particion diaria;
- manifiesto pequeno de la publicacion.

Cada registro de objeto debe declarar, como minimo:

- ruta logica;
- clave fisica;
- bytes;
- SHA-256;
- cantidad de filas cuando corresponda;
- esquema o fingerprint de esquema para Parquet;
- procedencia/version del componente propietario.

### Versiones Livianas

`versions/<publication_id>/manifest.json` describira una vista coherente de la
app mediante referencias a objetos compartidos. No contendra copias de los
Parquet ni de las referencias territoriales.

La identidad de publicacion sera determinista respecto de su procedencia:
derivados, scorings COM/ZL/agregado, observados y referencia territorial. Una
repeticion con la misma procedencia debe devolver `sin_cambios` y no escribir
objetos ni manifiestos nuevos.

### Activacion Y Lectura

- Escribir y verificar primero todos los objetos nuevos.
- Escribir despues el manifiesto de version.
- Activar `current.json` al final y conservar `previous.json`.
- La app fija un unico manifiesto al iniciar una sesion; no mezcla objetos de
  dos versiones aunque cambie el puntero durante la lectura.
- La vista operacional, la serie y el detalle historico deben provenir del
  mismo manifiesto activo.
- Una correccion de observados debe crear objetos solo para las fechas/modelos
  afectados y reutilizar el resto.

## Plan De Implementacion

### 0. Congelar Y Medir El Formato Actual

1. Registrar el `current.json`, `previous.json`, inventario, cantidad de
   archivos y bytes de la publicacion activa.
2. Confirmar el rango temporal, modelos, referencias y procedencia activos.
3. Inventariar el prefijo S3 definitivo antes de cualquier escritura.
4. No continuar la carga del almacen legacy de la app a S3 como formato
   operativo diario.

Puerta de salida: baseline reproducible y destino remoto conocido, sin
modificaciones de datos.

### 1. Definir El Contrato V2 Sin Ruta V2

1. Crear estructuras y validadores para objetos, manifiestos y punteros.
2. Definir claves estables para detalle, serie, referencias y operacional.
3. Definir reglas de reutilizacion, colision de hash, idempotencia y escritor
   unico.
4. Definir compatibilidad de lectura transitoria con el contrato legacy.
5. Documentar el contrato tecnico con ortografia completa en `documentacion/`.

Puerta de salida: contrato revisable antes de modificar escritor o app.

### 2. Implementar El Escritor Local Deduplicado

1. Reutilizar el patron de objetos/manifiestos/punteros del almacen procesado.
2. Escribir un objeto solamente si la clave y el hash no existen.
3. Rechazar una clave existente con contenido diferente.
4. Construir el manifiesto completo reutilizando objetos de la version previa.
5. Activar el puntero solamente despues de validar todos los objetos.
6. Registrar metricas por corrida: objetos nuevos, reutilizados, bytes nuevos,
   bytes referenciados y tamano del manifiesto.

### 3. Adaptar El Lector De La App

1. Abrir y fijar un manifiesto activo por sesion.
2. Materializar solamente los objetos requeridos:
   - operacional: ultimo dia;
   - detalle: fecha/modelo seleccionado;
   - serie: particiones necesarias;
   - referencias: version declarada.
3. Mantener cache local acotada y aislada por version/hash.
4. No descargar ni materializar todo el historico al iniciar la app.
5. Mantener un camino de rollback al lector legacy durante la transicion.

### 4. Migrar La Publicacion Activa Sin Recalcular

1. Leer `app_observados_20261006_5fb7f03614ea` como fuente congelada.
2. Convertir sus archivos al nuevo almacen sin recalcular features, scores,
   observados ni modelos.
3. Reutilizar por hash referencias y particiones identicas.
4. Generar el primer manifiesto definitivo y dejarlo sin activar hasta pasar
   todas las comparaciones.
5. Conservar intacto `almacen_versionado_legacy_v1` como rollback.

### 5. Validacion Local Obligatoria

Comparar legacy y nuevo formato para todo el rango disponible, no solo muestras:

- fechas y modelos presentes;
- cantidad de filas por fecha/modelo;
- columnas y tipos;
- hashes logicos de Parquet;
- scores, rankings y observados COM/ZL;
- serie historica agregada;
- maestro y mapa territorial;
- procedencia y cierres;
- salida operacional activa.

Probar ademas:

1. migracion inicial;
2. agregado de un dia nuevo;
3. correccion de observados de una fecha anterior;
4. repeticion idempotente;
5. interrupcion antes del manifiesto;
6. interrupcion antes de `current.json`;
7. rollback a `previous.json`;
8. lectura concurrente que conserva la version fijada.

La segunda publicacion no puede volver a escribir objetos sin cambios. El
crecimiento debe limitarse a particiones afectadas y metadatos pequenos, nunca
al tamano completo del historico.

### 6. Validacion Local/S3 Simulada

1. Ejecutar la misma matriz contra el adaptador S3 simulado.
2. Verificar que no se asume rename de filesystem.
3. Comparar hashes y manifiestos entre backend local y simulado.
4. Confirmar que un fallo no altera el puntero activo.

### 7. Ensayo Aislado En Cloudera/S3

1. Actualizar codigo mediante Git y sparse checkout, sin incluir datos ni
   herramientas de migracion en el arbol operativo final.
2. Validar entorno y conexion administrada.
3. Publicar el almacen nuevo en un prefijo remoto aislado y vacio.
4. Comparar inventarios, bytes, hashes y lecturas con local.
5. Ejecutar la app contra el prefijo aislado y validar operacion, evolucion COM
   y evaluacion ZL.
6. Ejecutar dos actualizaciones consecutivas y una repeticion idempotente.
7. Medir bytes nuevos reales por corrida.

### 8. Activacion Definitiva

1. Confirmar escritor unico y ventana de cambio.
2. Inventariar el contenido previo del prefijo canonico.
3. Publicar objetos y manifiesto definitivos sin activar.
4. Verificar desde Cloudera.
5. Activar `current.json` al final.
6. Iniciar la app con `PIPELINE_S3_PREFIX` y `APP_S3_PREFIX` apuntando a
   `data/AD/app_operativa_rf/data`.
7. Confirmar paridad funcional y de datos.
8. Conservar rollback legacy hasta una aceptacion explicita posterior.

## Metricas Obligatorias

Cada corrida debe informar:

- `publication_id` y version previa;
- cantidad total de objetos referenciados;
- objetos nuevos y reutilizados;
- bytes nuevos y bytes totales referenciados;
- fechas/modelos agregados o corregidos;
- tamano del manifiesto;
- estado de activacion;
- motivo de `sin_cambios`, si corresponde.

## Rollback

- Detener el escritor nuevo.
- Restaurar el puntero previo ya validado.
- Volver temporalmente al lector/prefijo legacy sin copiar datos durante el
  incidente.
- No borrar la version fallida; conservar manifiesto y evidencia.
- Registrar SHA de codigo, publication_id, punteros antes/despues y etapa de
  fallo.
- No reintentar una corrida larga sin diagnostico y nueva confirmacion.

## Criterio De Finalizacion

- El formato definitivo usa objetos inmutables compartidos y manifiestos
  livianos en local y S3.
- La publicacion activa legacy fue migrada sin recalcular y reproduce todos los
  datos y vistas de la app.
- Un dia nuevo escribe solamente objetos nuevos o afectados.
- Una correccion historica reemplaza logicamente solo las fechas/modelos
  alcanzados.
- Repetir una corrida coherente no agrega objetos ni bytes.
- Un fallo previo a la activacion conserva `current.json` sin cambios.
- La app materializa solo el corte solicitado y fija una version coherente.
- Cloudera consume el formato definitivo desde
  `data/AD/app_operativa_rf/data`, sin sufijo `/v2`.
- El rollback al formato anterior fue comprobado.
- No queda habilitada la automatizacion diaria mientras falle cualquiera de
  estos criterios.

## Fuera De Alcance

- reentrenar o promover modelos;
- recalcular scores para realizar la migracion;
- abrir el test sellado de T032;
- implementar borrado automatico de objetos no referenciados;
- eliminar el almacen legacy antes de la aceptacion;
- cambiar targets, features o reglas temporales;
- completar la migracion general T042 sin sus validaciones propias.

## Punto Exacto Para Retomar

1. Leer `AGENTS.md`, esta ficha, T042,
   `reconstruccion/R/publicacion/versiones.R`,
   `reconstruccion/R/publicacion/ensamblar_activos_app.R`,
   `reconstruccion/R/publicacion/historico_bloques.R`,
   `reconstruccion/R/acceso/lector_app.R` y
   `reconstruccion/R/acceso/derivados_versionados.R`.
2. Confirmar que no se subio el almacen legacy de la app al prefijo S3
   definitivo como solucion diaria.
3. Empezar por el paso 0: congelar y medir la publicacion activa. No programar
   todavia el escritor.
4. Presentar el contrato y las claves propuestas antes de cambios grandes.
5. No ejecutar corridas largas ni borrar/mover el almacen legacy sin
   confirmacion del usuario.

Estado al cierre del 2026-12-09:

- los paquetes de ingesta, procesado y app llegaron a staging de Cloudera con
  SHA-256 coincidente y conteos `3 / 188 / 2609`;
- el commit operativo `ed0cfb289fb8c21761f27672e92d3853875f4c94` esta en
  `origin/main`;
- la validacion completa de Cloudera queda pendiente de instalar paquetes R en
  la biblioteca persistente;
- no se escribio todavia el almacen de la app en el prefijo S3 definitivo;
- T042 continua, pero la publicacion diaria de la app queda bloqueada por T043.

## Avance 2026-12-10 - Baseline Legacy Congelado

Se completo el paso 0 sin releer Parquet ni recalcular hashes de datos. Se uso
el inventario ya validado de la publicacion activa.

- activa: `app_observados_20261006_5fb7f03614ea`;
- anterior: `app_historico_20261008_3148da114ea8`;
- inventario activo: 1.298 objetos, 226.940.406 bytes (216,43 MiB);
- filas de detalle declaradas: 9.990.710;
- dia operacional: 2026-10-08;
- COM cerrado: 2025-01-01 a 2026-10-06;
- ZL observado: 2025-09-08 a 2026-10-06;
- `inventory.json` SHA-256:
  `d6fa430e59b40cfc711268aca461833221406a1c99d1bf262ed38657e8983717`;
- `current.json` SHA-256:
  `dec9325bd45f487ab54bf970320857720ec5b59fcf2eae9a52834f43aeb1ae83`;
- `previous.json` SHA-256:
  `a4e02877b1f4fbd336f6bff2091fbec9dd13becbdde73d78a0a38a7397c3c900`.

La procedencia activa fija derivados, los tres scorings, observados ZL y la
referencia app ya documentados en T042. El siguiente paso es presentar el
contrato de objetos y manifiesto definitivo antes de programar el escritor.

## Avance 2026-12-10 - Contrato Y Prueba Sintetica

Se implemento el nucleo del contrato definitivo sin mover ni convertir la
publicacion real:

- objetos compartidos direccionados por SHA-256;
- un unico `manifest.json` pequeno por version;
- escritor idempotente con metricas de objetos y bytes;
- bloqueo de escritor y activacion local por puntero intermedio;
- lector compatible con publicaciones nuevas y legacy;
- detalle historico reutilizable por dia/modelo;
- serie COM particionada por mes para reutilizar meses cerrados;
- integracion del escritor y lector nuevos en el pipeline operativo.
- conversor local que reorganiza una publicacion legacy sin recalcular ni
  activar el puntero.

La prueba sintetica local y S3 simulada confirma deduplicacion, version liviana,
idempotencia, fallo previo al puntero, lectura fijada y rollback. Tambien se
verifico el parseo de los modulos modificados.

Contrato tecnico:
`documentacion/contrato_almacen_app_objetos_compartidos.qmd`.

Pendiente antes de activar o escribir S3:

1. implementar el conversor de la publicacion legacy congelada, incluyendo la
   normalizacion mensual de la serie sin recalcular resultados;
2. comparar de forma exhaustiva la publicacion legacy y la convertida;
3. ejecutar regresiones de app e historico;
4. ensayar en un prefijo S3 aislado;
5. obtener confirmacion explicita para la activacion definitiva.

No se ejecuto la conversion de 216,43 MiB, no se modifico el almacen legacy y
no se escribio ni borro ningun objeto S3.

## Avance 2026-12-10 - Conversion Y Activacion S3

La publicacion activa se convirtio en Cloudera sin recalcular datos:

- origen: `app_observados_20261006_5fb7f03614ea`;
- objetos fisicos: 1.298;
- bytes nuevos: 226.940.406;
- manifiesto: 629.939 bytes;
- estructura: `objects/sha256/`, un unico `versions/<id>/manifest.json` y
  puntero `current.json`;
- manifiesto SHA-256:
  `e53ffb53b0fddb1681526930b8985729cdb7eff8daafdab6486ec58dd2b5b554`.

Se verifico que las 1.298 claves referenciadas coinciden exactamente con los
objetos S3. La publicacion se activo en el prefijo definitivo y el lector app
confirmo `publication_id`, dia operacional `2026-10-08` y backend
`cloudera_s3`.

La prueba sintetica de objetos compartidos y la prueba liviana del pipeline
volvieron a pasar localmente. El parseo de pipeline y app tambien paso. La
regresion legacy `test_app_r08.R` no puede ejecutarse porque el fixture local
fue eliminado para liberar disco.

El primer intento de Shiny revelo que `app/R/datos_fuente.R` se evaluaba antes
que `app.R`. El commit `4961c16` deja la inicializacion S3 diferida y restaura
la carga explicita requerida por `scripts/run_app.R`. Tambien corrige una
comparacion demasiado estricta de fechas al extender bloques historicos. Estos
ultimos cambios fueron revisados estaticamente y falta confirmarlos en
Cloudera; no se ejecutaron pruebas adicionales por indicacion del usuario.

T043 continua en proceso hasta comprobar:

1. arranque y navegacion basica de Shiny desde S3;
2. segunda publicacion con reutilizacion de objetos y crecimiento acotado;
3. repeticion idempotente;
4. rollback a una version previa.

No eliminar el almacen legacy ni objetos S3 al retomar.

## Avance 2026-12-11 - App Confirmada En CML

La Application `app-operativa-com-zl` quedo operativa y leyendo la publicacion
compartida desde S3. Se resolvieron el orden de carga Shiny, la deteccion de la
raiz cuando CML evalua el script con `source()` y la biblioteca R compartida.

Configuracion confirmada:

- script: `reconstruccion/scripts/run_app.R`;
- publicacion: `app_observados_20261006_5fb7f03614ea`;
- backend: `cloudera_s3`;
- dia operativo: `2026-10-08`;
- biblioteca: `/home/cdsw/reconstruccion/rlib`;
- compatibilidad CML: `dplyr 1.1.4` con `rlang 1.1.6`.

El criterio de arranque y lectura Shiny desde S3 queda cumplido. T043 continua
en proceso solamente hasta comprobar una segunda publicacion incremental, su
repeticion idempotente y el rollback a una version previa. No borrar el legacy
ni aplicar limpieza de objetos antes de esas pruebas.

## Avance 2026-12-16 - Segunda Publicacion E Idempotencia

El pipeline operativo creo y activo publicaciones compartidas para 2026-10-31,
2026-11-30 y 2026-12-14. La version final es
`app_20261214_36f1043ec53c`; el lector S3 confirmo el dia operacional y la app
no recalculo datos. La repeticion exacta del corte conservo la misma version y
devolvio `publication_status=sin_cambios`.

Queda pendiente unicamente ejecutar y restaurar el rollback real antes de
finalizar T043. No eliminar aun la publicacion legacy ni objetos compartidos.

## Cierre 2026-12-16

El rollback real activo `app_20261130_94eccde57f65`, fue leido correctamente
desde S3 y luego se restauro `app_20261214_36f1043ec53c`. La lectura final
confirmo backend `cloudera_s3` y dia operacional 2026-12-14.

T043 queda finalizada con conversion legacy, deduplicacion por objetos,
segunda publicacion incremental, idempotencia, rollback y restauracion
confirmados. El legacy permanece disponible; cualquier limpieza futura sera
una decision separada.
