# T042 - Migrar Pipeline Reconstruido A Cloudera Y S3

Estado: finalizada
Prioridad: alta
Area: operacion / Cloudera / S3 / despliegue
Fecha de creacion: 2026-12-09
Relacionadas: T031, T040, T041, T043 y `reconstruccion/tareas/R10_autonomia_aceptacion.md`.

## Contexto

El pipeline reconstruido ya funciona localmente de punta a punta y la app fue
actualizada con observados COM y ZL. Falta trasladar de forma segura a Cloudera:

1. el estado canonico actual hasta 2026-10-08 y los cierres acreditados;
2. el codigo operativo mediante Git;
3. un proyecto limpio que no materialice codigo, pruebas, documentacion ni
   datos locales ajenos a la operacion.

Los datos, modelos y publicaciones no se versionan en Git. S3 sera la
persistencia canonica de Cloudera. Se conserva el mismo proyecto de Cloudera y
se configura su checkout para materializar solo el subconjunto operativo.

## Punto Exacto Para La Proxima Sesion

Leer `AGENTS.md`, esta ficha, T043,
`reconstruccion/config/despliegue_cloudera.json`,
`reconstruccion/config/cloudera.dcf.example` y las secciones Cloudera de
`reconstruccion/tareas/R10_autonomia_aceptacion.md`.

Los paquetes llegaron a staging del proyecto Cloudera con SHA-256 coincidente y
conteos `3 / 188 / 2609`. El SHA operativo publicado es
`ed0cfb289fb8c21761f27672e92d3853875f4c94`. La validacion completa del entorno
queda pendiente de instalar los paquetes R faltantes en la biblioteca
persistente.

No subir todavia el almacen legacy de la app al prefijo S3 definitivo como
solucion diaria. La auditoria detecto que cada publicacion historica completa
duplica aproximadamente 216,70 MiB. Resolver primero T043. La migracion de
ingesta y procesado conserva su diseno actual, pero no se activan punteros
remotos hasta revisar el plan conjunto.

## Decisiones De Seguridad

- No ejecutar `git clean`, borrados recursivos ni limpieza manual sobre el
  proyecto vigente.
- Mantener el clon/proyecto actual y activar `git sparse-checkout` para que su
  arbol de trabajo contenga solo el subconjunto operativo. El rollback del
  codigo es `git sparse-checkout disable`, que restaura todos los archivos
  versionados.
- Sparse checkout controla que rutas versionadas aparecen en el proyecto y se
  actualizan al hacer checkout/pull. No elimina archivos ignorados o no
  versionados y no reduce los objetos que el clon ya tiene dentro de `.git`.
- La seleccion desplegable se deriva de
  `reconstruccion/config/despliegue_cloudera.json`. Debe incluir tambien el
  propio manifiesto, su validador y el archivo de patrones sparse.
- Configuracion privada, conexiones y secretos quedan fuera de Git. Usar
  variables administradas de CML o un `.Renviron` privado con permisos
  restringidos. No usar `Rscript --vanilla` si se depende de `.Renviron`.
- En S3, escribir primero objetos/versiones inmutables, verificar y escribir
  `current.json` al final. Nunca apuntar un puntero a una carga incompleta.
- No sobreescribir prefijos S3 existentes sin inventario, respaldo y
  confirmacion. La primera prueba remota usa prefijos aislados.
- Debe existir un unico escritor por prefijo durante la migracion y la corrida
  operativa.

## Plan Paso A Paso

### 0. Congelar E Inventariar El Origen Local

1. Confirmar que todos los cambios de T041 estan commiteados y publicados.
2. Registrar el SHA exacto que se desplegara y exigir `git status` limpio para
   los archivos operativos. No incorporar Parquet, RDS, credenciales ni caches.
3. Registrar los punteros y manifiestos activos locales de:
   - ingesta/entrega vigente;
   - `reconstruccion/data/procesado/almacen_versionado`;
   - `reconstruccion/data/app/almacen_versionado`.
4. Generar inventario reproducible por raiz: ruta relativa, bytes, hash y total
   de objetos. Guardar la evidencia fuera de los datos canonicos.
5. Confirmar bucket, conexion administrada, prefijos definitivos y permisos de
   lectura/escritura/listado. Reemplazar todos los placeholders del ejemplo.

Puerta de salida: SHA, versiones activas, inventarios y destinos S3 confirmados;
ninguna escritura remota todavia.

### 1. Cargar El Estado Actual En S3

Mantener tres roles separados:

- ingesta: `INGESTA_S3_PREFIX`, con los Parquet entregados y el manifiesto;
- procesado: `PIPELINE_PROCESADO_S3_PREFIX`, con crudos reconciliados,
  derivados, referencias, modelos, scorings, observados y sus punteros;
- app: `PIPELINE_S3_PREFIX`/`APP_S3_PREFIX`, con versiones publicadas e
  `current.json`.

Orden seguro:

1. Probar lectura/escritura en prefijos aislados y vacios; nunca sobre los
   prefijos finales en la primera prueba.
2. Subir objetos inmutables preservando exactamente sus claves relativas.
3. Comparar cantidad, bytes y hashes contra el inventario local.
4. Subir manifiestos de version y despues los punteros `current.json`.
5. Materializar desde S3 los punteros activos y validar sus hashes y
   procedencia. Confirmar que la app fija una unica version coherente.
6. Solo despues de esa aceptacion, definir esos prefijos como canonicos. No
   borrar la copia local ni versiones anteriores durante esta tarea.

Puerta de salida: S3 reproduce las versiones locales activas y una lectura
completa no modifica ningun puntero.

### 2. Actualizar El Codigo En Cloudera Mediante Git

1. Auditar `despliegue_cloudera.json` y agregar un archivo de patrones sparse
   generado/validado contra ese manifiesto. No mantener dos listas manuales que
   puedan divergir.
2. Publicar el commit aprobado en la rama acordada.
3. En el proyecto CML existente, respaldar `git status`, configuracion privada
   y archivos no versionados; luego activar sparse checkout con la seleccion
   operativa declarada bajo `reconstruccion/`. No usar `git clean`.
4. Configurar fuera de Git los valores Cloudera/S3 y la biblioteca R. Mantener
   `RF_ENVIRONMENT=cloudera`, los tres backends en `cloudera_s3`, timezone
   `America/Montevideo` y `RF_OPEN_BROWSER=0`.
5. Ejecutar primero `validar_entorno_cloudera.R` en modo codigo y luego en modo
   completo. No ejecutar el pipeline si faltan paquetes, Python, conexion o
   valores definitivos.
6. Para futuras actualizaciones usar `git fetch` y `git pull --ff-only` en el
   mismo checkout sparse. Rechazar pulls con cambios locales; la configuracion
   privada no debe quedar como archivo versionado modificado.

Puerta de salida: el proyecto existente muestra solo el despliegue declarado,
apunta al SHA aprobado y supera `CLOUDERA_CODIGO_OK` y
`CLOUDERA_ENTORNO_OK`.

### 3. Limpiar Sin Perder Capacidad De Recuperacion

La limpieza se logra por seleccion, no borrando el repositorio:

1. Confirmar que el checkout sparse no materializa `tests`, `tareas`, `cerebro_rf`,
   `herramientas_migracion`, `runtime`, `data` ni documentacion no operativa.
2. Mantener `runtime` solo como cache efimera creada en ejecucion; los datos
   canonicos permanecen en S3.
3. Conservar la biblioteca R fuera del arbol Git para que un pull no la toque.
4. Inventariar por separado archivos ignorados/no versionados. Sparse checkout
   no los toca: conservar configuracion privada, mover datos canonicos a S3 y
   retirar solamente caches o copias prescindibles con confirmacion explicita.
5. No eliminar ni reemplazar el proyecto. Si la seleccion sparse es incorrecta,
   desactivarla y corregir los patrones.

### 4. Aceptacion De Punta A Punta

1. Iniciar la app del proyecto contra `APP_S3_PREFIX` y confirmar que consume la misma
   publicacion activa que local, incluyendo evolucion COM y evaluacion ZL.
2. Validar lectura remota de una fecha COM y una fecha ZL y comprobar
   inventario/checksums.
3. Preparar una entrega real cerrada y ejecutar una sola vez
   `scripts/ejecutar_pipeline_operativo.R <dia_objetivo> <config_privada.dcf>`.
   Los procesos largos los ejecuta el usuario.
4. Verificar el marcador `PIPELINE_OPERATIVO_OK`, las versiones y cierres de
   cada componente, y que la app apunte a la publicacion nueva completa.
5. Repetir la misma corrida y exigir resultado idempotente/sin cambios.
6. Simular una interrupcion antes de activar sobre un prefijo aislado y
   confirmar que `current.json` conserva la version previa.
7. Registrar por separado evidencia local, S3 real y app Cloudera. Recien
   entonces actualizar T040/R10; esta tarea no los cierra automaticamente.

## Rollback

- Detener el escritor nuevo.
- Restaurar el puntero anterior ya respaldado; no borrar la version fallida.
- Ejecutar `git sparse-checkout disable` si se necesita restaurar el arbol Git
  completo y volver a iniciar la app contra la publicacion previa.
- Registrar SHA, run_id, etapa fallida y punteros antes/despues.
- No reintentar una corrida larga sin diagnostico y nueva confirmacion.

## Criterio De Finalizacion

- El estado local activo esta reproducido y verificado en S3 con punteros
  publicados al final.
- El proyecto Cloudera existente usa sparse checkout del SHA aprobado.
- El proyecto operativo no contiene datos locales canonicos ni componentes
  excluidos por el manifiesto de despliegue.
- La app lee S3 y reproduce los cortes validados.
- Una actualizacion real completa el pipeline y la segunda corrida es
  idempotente.
- El rollback de punteros y la desactivacion de sparse checkout fueron
  comprobados sin reemplazar el proyecto.

## Fuera De Alcance

- reentrenar o promover modelos;
- abrir el test sellado de T032;
- borrar versiones S3 para ahorrar espacio;
- convertir `git pull` en un mecanismo de distribucion de datos;
- eliminar o reemplazar el proyecto Cloudera existente.

## Avance 2026-12-09 - Paso 0 Iniciado

Se inventario el estado por metadatos, sin calcular hashes de los objetos ni
escribir en S3:

- ingesta: 12 archivos y 65.064.241 bytes;
- procesado versionado: 188 archivos y 2.108.509.134 bytes;
- app versionada: 2.609 archivos y 456.116.920 bytes.

El codigo operativo aprobado de T041 quedo commiteado y publicado en
`origin/main` con SHA
`ed0cfb289fb8c21761f27672e92d3853875f4c94`. El commit incluye los modulos de
observados ZL, la actualizacion de observados de la app, los dos entrypoints,
el manifiesto de despliegue, las pruebas y la exclusion explicita de
`reconstruccion/data/`. Los archivos operativos incluidos quedaron sin cambios
locales posteriores. No se activo sparse checkout local.

Los punteros locales activos se localizaron bajo los almacenes versionados. La
entrega que alimenta el estado vigente es
`incremento_octubre_20261008_v5`: el puntero de crudos activa la version
`incremento_octubre_20261008_v5_6d19fc152759`; el manifiesto declara cierres
COM y levantes hasta 2026-10-06. La publicacion activa de la app es
`app_observados_20261006_5fb7f03614ea`.

Se agrego `reconstruccion/herramientas_migracion/inventariar_estado_t042.ps1`.
La herramienta recorre exclusivamente las tres raices acordadas, genera un CSV
por raiz con ruta relativa, bytes y SHA-256, y guarda un resumen con Git y la
evidencia activa bajo `reconstruccion/runtime/migracion_t042/`, fuera de los
datos canonicos y excluido de Git. No se ejecuto sobre los 2,45 GiB locales
porque el calculo completo de hashes queda reservado como corrida potencialmente
larga para el usuario.

Comando preparado desde la raiz del repositorio:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File reconstruccion/herramientas_migracion/inventariar_estado_t042.ps1
```

Antes de habilitar escrituras remotas faltan: ejecutar y revisar los tres
inventarios; y confirmar los buckets, la conexion administrada y los permisos
de listar, leer y escribir.
Los prefijos propuestos siguen siendo
`data/AD/app_operativa_rf/ingesta`,
`data/AD/app_operativa_rf/procesado` y
`data/AD/app_operativa_rf/data`. Los buckets permanecen como placeholders y
no se inventaron valores.

## Avance 2026-12-09 - Bloqueo De Publicacion App Detectado

La auditoria del almacen de la app encontro que `rf_publish_version()` copia
fisicamente todo el inventario bajo cada `versions/<publication_id>/`. Las dos
publicaciones historicas actuales ocupan 216,70 MiB cada una. Repetir ese patron
diariamente produciria un crecimiento inaceptable.

Se creo T043 para migrar la publicacion activa, sin recalcular, a un almacen de
objetos inmutables compartidos con manifiestos livianos. El formato definitivo
conservara localmente `data/app/almacen_versionado/` y remotamente
`data/AD/app_operativa_rf/data`, sin sufijo `/v2`. El formato legacy se conserva
solo como rollback temporal y no se elimina sin aceptacion explicita.

T042 continua para codigo, ingesta, procesados y aceptacion Cloudera, pero la
publicacion diaria y la activacion definitiva de la app quedan condicionadas al
cierre de T043.

## Avance 2026-12-10 - Entorno Y Publicacion App En S3

Se completo en el proyecto Cloudera existente:

- paquetes R instalados en la biblioteca persistente;
- `scripts/validar_entorno_cloudera.R` finalizo con
  `CLOUDERA_ENTORNO_OK paquetes=16 codigo=99`;
- publicacion app legacy activa convertida sin recalcular a objetos compartidos;
- 1.298 objetos y un manifiesto cargados en el prefijo definitivo
  `data/AD/app_operativa_rf/data`;
- manifiesto remoto validado con SHA-256
  `e53ffb53b0fddb1681526930b8985729cdb7eff8daafdab6486ec58dd2b5b554`;
- `current.json` activado para
  `app_observados_20261006_5fb7f03614ea`;
- lector real confirmado con dia operacional `2026-10-08` y backend
  `cloudera_s3`.

Antes de la carga se elimino, con autorizacion explicita, un unico TXT de
prueba bajo `_pruebas/`. No se borro ningun dato operativo. La publicacion
legacy permanece en staging como respaldo.

Pendiente para retomar:

1. hacer `git pull` del commit `4961c16` y confirmar el arranque Shiny;
2. configurar/verificar sparse checkout en el proyecto existente;
3. publicar y validar ingesta y procesado en sus prefijos;
4. ejecutar una actualizacion real y repetirla para comprobar idempotencia;
5. comprobar rollback antes de cerrar T042/T043.

No se ejecuto una corrida historica, entrenamiento ni borrado masivo.

## Avance 2026-12-11 - Application CML Operativa

La Application `app-operativa-com-zl` inicio correctamente y consume la
publicacion compartida activa desde S3. El script configurado es
`reconstruccion/scripts/run_app.R` y el ultimo commit publicado es `f1e682a`.

La biblioteca instalada dentro de una Session no resulto reutilizable de forma
completa por el engine de la Application. La solucion estable quedo asi:

- biblioteca compartida: `/home/cdsw/reconstruccion/rlib`;
- variable de Project Settings:
  `RF_R_LIBRARY=/home/cdsw/reconstruccion/rlib`;
- tamano observado de la biblioteca: 537 MiB;
- `dplyr` fijado en version `1.1.4`, compatible con `rlang 1.1.6` precargado
  por el engine CML;
- todos los paquetes requeridos por la app fueron comprobados como disponibles.

No reinstalar ni actualizar `dplyr` automaticamente al retomar: una version
reciente exige `rlang >= 1.1.7` y bloquea el engine actual.

Punto de retoma:

1. no rehacer la publicacion app ni la biblioteca R mientras la Application
   siga operativa;
2. configurar o verificar sparse checkout en el proyecto existente;
3. cargar y validar ingesta y procesado en sus prefijos definitivos;
4. ejecutar una actualizacion incremental real;
5. repetirla para comprobar idempotencia y luego validar rollback.

## Avance 2026-12-14 - Primera Corrida Remota Y Ajuste De Fechas

La ingesta `incremento_diciembre_2026_v1` se preparo y valido con cierre
2026-12-12, meses objetivo 202610-202612 y 90 dias de contexto. El almacen
procesado migrado quedo activo y coherente en S3.

La primera corrida remota hasta 2026-12-14 se detuvo antes de actualizar
derivados y la app porque el checkpoint conservaba fechas `Date` sobre
`double`, mientras que el bloque nuevo usaba `IDate` sobre `integer`. Los
valores eran iguales, pero una comparacion con `identical()` los rechazaba.
Se reemplazo esa comparacion por igualdad de fecha y se agrego una regresion
que cubre ambas representaciones. La prueba incremental local finalizo OK.

Antes de repetir la corrida, publicar el commit del ajuste y hacer pull en
Cloudera. La entrega y los crudos nuevos ya quedaron activos; archivo y
reconciliacion son idempotentes, por lo que no se deben volver a cargar datos
ni modificar punteros manualmente.

La Session disponible tiene un limite cgroup de 7.932.891.136 bytes. El
monitor mostro que R alcanzo unos 7,5 GB antes de que CML terminara el engine.
Como no existe un perfil de 16 GB disponible, el lector operativo se ajusto
para filtrar `anio_mes` con Arrow antes de materializar COM y levantes. El
pipeline solicita solo los meses del bloque y los 90 dias de contexto. Las
pruebas acotadas R04 e incremental finalizaron OK; falta validar el consumo en
la corrida remota.

La corrida filtrada ya no derribo la Session y avanzo hasta persistir
derivados. Se detuvo porque la verificacion Parquet comparaba representaciones
internas en vez de equivalencia de valores para `assignments/202610`. La
relectura ahora se valida semanticamente y se usa como representacion canonica
para el hash. Las pruebas de bootstrap y ejecucion de scoring COM finalizaron
OK; falta repetir la corrida remota.

El reintento activo `procesado_20261031_1385d11708d8` y luego alcanzo unos
6,9 GB RSS antes de que CML terminara la Session durante las etapas posteriores.
El orquestador retenia la tabla completa de observaciones del bloque despues de
persistirla. Se libero esa referencia y se agrego recoleccion explicita entre
derivados, scoring COM, ZL y agregado. La prueba liviana del pipeline finalizo
OK. El proximo reintento debe reutilizar los derivados ya activos y continuar
desde scoring.

El siguiente reintento confirmo que el pico restante estaba dentro de scoring
COM: el lector materializaba todas las particiones historicas para reconstruir
un estado que ya estaba persistido. Se implemento avance compacto del estado,
lectura limitada desde el cierre anterior y puntuacion sobre las features
historicas ya preparadas. La equivalencia contra la reconstruccion completa y
las probabilidades del adaptador anterior se verificaron con tolerancia cero.
Tambien finalizaron OK las pruebas de estado, ejecutor y pipeline liviano.

Se corrigio ademas la validacion del snapshot de scoring observada solo en
Cloudera: fechas `Date` con el mismo valor podian diferir internamente entre
`integer` y `double`. El contrato ahora compara valores de fecha y la regresion
multiplataforma finalizo OK junto con el ejecutor COM.

La primera corrida del scoring compacto detecto clusters historicos presentes
en el estado anterior pero sin filas en el bloque reciente. Ese caso corresponde
a clusters retirados o inactivos: ahora se conservan en el estado como inactivos
sin bloquear la puntuacion del universo vigente. La regresion especifica y el
ejecutor COM finalizaron OK.

## Avance 2026-12-16 - Pipeline Remoto Completo E Idempotente

La entrega `incremento_diciembre_2026_v1` completo el recorrido real en S3 por
bloques hasta 2026-10-31, 2026-11-30 y 2026-12-14. El estado final activo es:

- derivados: `procesado_20261214_93924819f085`;
- scoring COM: `scoring_20261214_4acdbf2b9345`;
- scoring ZL: `scoring_zl_20261214_d2edc0c0c5c4`;
- scoring agregado: `scoring_aggregate_20261214_54ac45414651`;
- app: `app_20261214_36f1043ec53c`.

`validar_estado_pipeline.R` confirmo corte 2026-12-14 y cierre COM 2026-12-12.
El lector de la app confirmo backend `cloudera_s3` y dia operacional 2026-12-14.
La repeticion exacta conservo todas las versiones y devolvio
`publication_status=sin_cambios`.

Los bundles XGBoost fueron creados con `xgboost 1.7.11.1`; versiones 3.x no
exportan `xgb.Booster.complete` y no son compatibles con estos RDS. El validador
de entorno exige desde ahora la version exacta. Queda pendiente solamente la
prueba de rollback acordada y el cierre documental final de T042.

## Cierre 2026-12-16

Se ejecuto rollback real de la app desde
`app_20261214_36f1043ec53c` hacia `app_20261130_94eccde57f65`; el lector S3
confirmo dia operacional 2026-11-30. Luego se reactivo explicitamente la
version de diciembre y el lector confirmo nuevamente 2026-12-14.

T042 queda finalizada: codigo por Git y sparse checkout, ingesta y estado
procesado en S3, corrida real completa, lectura app, idempotencia y rollback
quedaron verificados en el proyecto Cloudera existente. No se borraron objetos
ni el respaldo legacy.
