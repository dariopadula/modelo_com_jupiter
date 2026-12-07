# R10 - Autonomia y aceptacion

- Estado: en proceso
- Prioridad: alta
- Dependencias: R09

## Contexto y objetivo

Demostrar funcionamiento propio y preparar transicion sin activarla.

## Fuentes originales concretas

- [app_operativa_v2/README.md](../../app_operativa_v2/README.md)
- [app_operativa_v2/run_app.R](../../app_operativa_v2/run_app.R)
- [app_operativa_v2/tests/test_app.R](../../app_operativa_v2/tests/test_app.R)
- [app_operativa_v2/tests/test_fuente_datos.R](../../app_operativa_v2/tests/test_fuente_datos.R)
- [auditoria_v2/03_arquitectura_v2.md](../../auditoria_v2/03_arquitectura_v2.md)
- [auditoria_v2/04_plan_reconstruccion.md](../../auditoria_v2/04_plan_reconstruccion.md)

## Entradas

Sistema propio, referencia R01, manifiestos y evidencia previa.

## Salidas

Evidencia integral local/Cloudera y propuesta de transicion; un punto de entrada para el recorrido operativo y un recorrido separado para reentrenar/evaluar versiones.

## Plan propuesto

Desarrollar y probar cada componente por separado durante R01-R09. En R10, coordinar con una sola corrida el flujo operativo completo desde actualizacion de datos hasta productos publicados para la app. Mantener fuera de esa corrida el entrenamiento; exponerlo por un punto de entrada separado que produzca un candidato evaluable. Probar ejecucion desde raiz nueva sin acceso al codigo antiguo, comparar salidas y revisar destinos.

## Validacion

La corrida operativa debe considerar todos los dias desde el ultimo dia
procesado hasta el dia actual en Montevideo. La particion mensual organiza los
archivos y el mes vigente puede venir acumulado hasta el corte de cada fuente
(`month_to_date` en R09). Al actualizar las bases persistidas, limitar el
reemplazo al intervalo cubierto y preservar el resto del historico.
Para cada dia D, exigir COM cerrado hasta D-2 y disponibilidad de levantes
hasta D 01:00 y calcular con los cortes de D, incluso al recuperar atrasos.
Una corrida con el mes abierto debe probar el score de hoy y el de dias
pendientes, con bloqueo por frescura insuficiente y sin duplicados al repetir.

Autonomia, paridad, ausencia de escrituras originales y pruebas en ambos entornos. La corrida operativa debe coordinar actualizacion, features, scoring de familias incluidas, productos, validacion y publicacion sin ejecutar entrenamiento. El flujo de reentrenamiento debe evaluar degradacion con etiquetas nuevas, comparar candidato/modelo activo, conservar manifiestos/versiones, permitir regenerar productos tras promocion y demostrar rollback. Corridas largas por usuario.

Estado de validacion: no ejecutada; tarea pendiente.

### Avance 2026-12-04 - Inventario y decisiones

Se fijo como regla de transicion reproducir exactamente los modelos consumidos
por `app_operativa_v2`, sin elegir candidatos nuevos: COM logistico reducido
D-2, ZL `operativo_segmento/random_dia_estratificado_mes` y agregado A0 +
`P3_compacto`, con referencia territorial `v2026_05_25`.

COM ya esta registrado y activo. ZL y agregado tienen implementacion, bundles y
evidencia de equivalencia, pero todavia deben incorporarse al registro y al
scoring versionado. El entrenamiento seguira como recorrido separado; promover
un candidato exigira aprobacion explicita y cambio recuperable del puntero.

Fuente: [inventario de modelos de la app](../cerebro_rf/modelos_app_r10.md).

### Avance 2026-12-04 - Registro ZL preparado

Se implemento el registro inicial versionado del bundle ZL efectivo. Valida
`operativo_segmento`, el escenario `random_dia_estratificado_mes`, las 36
features y la version territorial; escribe bundle y descriptor inmutables y
activa `modelos/zona_limpia/current.json` al final. Rechaza reemplazar un modelo
activo. La prueba sintetica y el contrato del bundle real pasaron. La activacion
en el almacen real queda a cargo del usuario.

El scoring ZL requiere ademas el segmento censal por cluster y el calendario de
feriados. Se agrego su registro versionado con objetos inmutables y puntero
`referencias/zona_limpia/current.json`; la prueba sintetica debe pasar antes de
activar las referencias reales.

### Avance local 2026-11-25 - Carga inicial y rendimiento

La carga inicial y el incremento son dos entradas que deben compartir las
reglas de preparacion. La carga inicial parte de los dos Parquet originales.
El primer incremento usa la descarga anterior de octubre y reutiliza el
reemplazo de fuentes de T033. Los Parquet nuevos de noviembre quedan para
probar otro incremento en Cloudera. Conservar features y scores previos al
agregar dias. El reentrenamiento de los modelos de la app es una etapa aparte.

`--carga-inicial` se ejecuto con los Parquet originales para el 13 y 14 de
septiembre de 2026. La salida tiene 15.003 filas con claves unicas. Duracion
informada por el usuario: aproximadamente 20 minutos. La preparacion de
levantes vuelve a recorrer la historia por cada dia. El RDS de dos dias
permite verificar equivalencia de esa prueba, pero no cubre la ventana
historica completa de COM.

Al retomar, medir el costo por etapa y preparar por bloques. Leer la ventana
de fuentes una sola vez por bloque, respetar disponibilidad de levantes a
las 01:00 de Montevideo para cada dia y ventanas COM de calendario hasta D-2.
Los 90 dias de levantes son la referencia de R09; verificar que el contexto
y el estado previo preservan los resultados, especialmente en el borde del
bloque. Probar dias consecutivos, eventos registrados tarde y equivalencia
antes de ampliar el rango. La guia de comandos conserva la evidencia y ruta.

### Avance local 2026-11-26 - Primera optimizacion de levantes

La carga inicial normaliza una sola vez los timestamps de levantes del
bloque. Para cada corte conserva solo los dias que pueden aportar al estado,
atributos o levantes, junto al dia de prediccion. El calculo aun reconstruye
los intervalos por dia y conserva todo el contexto disponible.

En una muestra real de 200 contenedores del 13 y 14 de septiembre, se
compararon todas las 51 columnas de 386 filas contra la grilla densa.
Coincidencia exacta. Solo la etapa medida de levantes paso de 36,37 a 15,82 s.
Pasaron 25 comprobaciones de R04.

La corrida de los dos dias con el universo completo paso en 11,68 minutos.
Coincidieron exactamente las 57 columnas de las 15.003 filas de features,
las 42 columnas de la base y las 24 columnas de las 1.655 asignaciones.
El tiempo sigue siendo alto para el historico. Antes de ampliar el rango,
medir por separado la lectura, los intervalos de levantes, el calculo por dia
y el resto de las etapas, y usar esa medicion para elegir el siguiente cambio.

La lectura desde los crudos particionados escribio la salida en
`data/procesado/prueba_carga_inicial_20261126_125811/derivados.rds` en 15,37
minutos. Features, base y asignaciones coinciden exactamente con la
referencia. Una medicion aislada posterior dio 3,13 s para los dos archivos
originales y 1,45 s para las dos fuentes particionadas. Es una medicion de
lectura en una sesion, sin control de cache. Falta medir la preparacion y
agregacion; la lectura aislada no explica la diferencia entre corridas.

Perfil real `data/procesado/perfil_carga_20261126_133214/derivados.rds`:
salida identica a la prueba particionada previa. La suma de etapas fue
1.234,15 s. Levantes observados, normalizacion y los dos cortes diarios
sumaron 1.172,89 s (95 %). La lectura COM/levantes sumo 0,69 s.
Una consulta de contexto de 90 dias para los dos dias analizados encontro
589.402 de 3.766.042 filas de levantes, aproximadamente 16 % del total.
Probar contexto acotado en una salida aislada y comparar todas las variables
con la referencia. Si cambia el borde, conservar el estado previo que falte
antes de adoptar 90 dias como limite.

### Avance local 2026-11-26 - Levantes por bloque con estado previo

La preparacion de carga inicial ahora normaliza una vez y arma un contexto
comun para todo el bloque. Conserva 90 dias y un estado previo compacto por
contenedor: ultimo evento administrativo, ultimos atributos no nulos y ultimo
levante conocido. Cada dia mantiene su propio corte a las 01:00 de Montevideo;
un evento solo entra cuando `levante_fact` esta disponible al corte. La ruta de
referencia sin contexto acotado queda accesible en pruebas.

La prueba rapida R04 suma 35 comprobaciones. Compara con igualdad exacta de
tipo, NA y valor los cortes 00:59:59, 01:00:00 y 01:00:01 en hora civil y con
offset, un registro tardio, baja, reactivacion y cruce de bloque. Con el mismo
fixture tambien compara asignaciones, base y variables completas entre
historia total y contexto mas estado. R05 paso sin cambios.

En una muestra real de 200 contenedores para 13-14/09/2026, 59.851 filas se
redujeron a 9.788. El tiempo medido de preparacion de los dos cortes paso de
12,83 a 3,20 s y el objeto de contexto de 14,7 a 2,3 MB. Las 15 columnas
operativas comparadas fueron identicas. Son mediciones de la muestra y no se
extrapolan al historico.

Se releyeron las cuatro salidas existentes de 13-14/09: referencia inicial,
primera optimizacion, lectura particionada y perfil. Coinciden exactamente en
1.655 asignaciones de 24 columnas y 15.003 filas de base/variables de 42/57
columnas. Falta generar una quinta salida con el nuevo camino y cotejarla
contra esas referencias; la corrida real excede el limite de pruebas rapidas.

Ejecutar desde `reconstruccion/` en PowerShell, con una salida nueva:

```powershell
$rscript = 'C:/Program Files/R/R-4.5.1/bin/Rscript.exe'
$salida = "data/procesado/cotejo_levantes_bloque_$(Get-Date -Format yyyyMMdd_HHmmss)"
$env:RF_MEDIR_ETAPAS = '1'
try {
    & $rscript --vanilla scripts/preparar_datos_com.R --carga-inicial `
        data/crudos/com data/crudos/levante `
        ../data/reference/clusters/cluster_members_ref `
        v2026_05_25 2026-09-13 2026-09-14 $salida
    if ($LASTEXITCODE -ne 0) { throw "Fallo la preparacion: $LASTEXITCODE" }
} finally {
    Remove-Item Env:RF_MEDIR_ETAPAS -ErrorAction SilentlyContinue
}

& $rscript --vanilla herramientas_migracion/cotejar_derivados_com.R `
    runtime/prueba_carga_optimizada_20261126_101053/derivados.rds `
    "$salida/derivados.rds"
```

Resultado esperado: `COM_DATOS_OK` y `R10_COTEJO_REAL_OK`, igualdad exacta de
asignaciones, base y variables, y tiempos `TIEMPO_ETAPA`. Hasta ejecutar este
comando, la equivalencia real completa y la suficiencia de 90 dias mas estado
previo permanecen pendientes; no cerrar R10 ni ampliar al historico.

### Cierre local de la tarea 1 - 2026-11-26

El usuario ejecuto la quinta salida completa en
`data/procesado/cotejo_levantes_bloque_20261126_162114/derivados.rds`.
El cotejo posterior dio `R10_COTEJO_REAL_OK` y codigo 0: igualdad exacta en
`assignments`, `base` y `features`. La salida conserva 15.003 filas de
features. El contexto paso de 3.766.042 filas y 956,7 MB a 611.445 filas y
148,4 MB. La suma de etapas fue 789,43 s, frente a 1.234,15 s del perfil
anterior; la reduccion medida fue cercana al 36 %. No extrapolar al historico.

El primer comparador documentado con `Rscript -e` fallo por quoting de
PowerShell, no por diferencias en los datos. Se reemplazo por
`herramientas_migracion/cotejar_derivados_com.R`. La tarea 1 de la auditoria queda cerrada;
R10 integral continua pendiente.

### Avance local de la tarea 2A - Archivo idempotente de crudos

Se implemento `R/acceso/archivo_crudos.R` y el CLI
`scripts/archivar_entrega.R`. La capa reutiliza la validacion y materializacion
`fuentes_v2` de R09, normaliza cobertura inclusiva `complete` y
`month_to_date`, exige MD5 para cada objeto y escribe un manifiesto
`crudos_v1` al final. Los objetos quedan bajo
`archivo/<delivery_id>/objects/`; el manifiesto confirmado queda en
`archivo/<delivery_id>/manifest.json`.

Una repeticion con el mismo contenido devuelve `sin_cambios`. El mismo
`delivery_id` con otro fingerprint se rechaza. Si una corrida se interrumpe
antes del manifiesto, el reintento verifica y reutiliza los objetos parciales.
El rol `archive` usa `PIPELINE_PROCESADO_S3_PREFIX`, separado de
`PIPELINE_S3_PREFIX` para publicaciones.

Paso `T2_ARCHIVO_CRUDOS_OK`: idempotencia, colision de identidad, recuperacion,
mes con cero eventos, cobertura completa y S3 simulado. Tambien paso la
regresion completa R09 y el parseo de modulo, CLI y prueba. Todos los destinos
fueron temporales; no se escribio `data/crudos`, no se calcularon derivados y
no se publicaron productos.

La tarea 2A queda cerrada en alcance local/simulado. Siguen pendientes la
incorporacion de una entrega real, el prefijo S3 confirmado, la politica de
escritor unico y la reconciliacion hacia `crudos/`. El siguiente paso de la
tarea 2 debe incorporar particiones canonicas mediante staging sin cambiar
fuera del intervalo declarado; todavia no debe construir checkpoint ni
features.

### Cierre local de la tarea 2B - Reconciliacion versionada de crudos

Se implemento `R/acceso/reconciliar_crudos.R` y el CLI
`scripts/reconciliar_crudos.R`. La conciliacion parte exclusivamente de una
entrega archivada por 2A, prepara cada particion en staging, relee el Parquet y
valida conteo, esquema y hash logico antes de escribir. Las particiones quedan
inmutables y direccionadas por contenido bajo `crudos/partitions/`; cada
version registra el inventario completo en `crudos/versions/` y solo al final
se activa con `crudos/current.json`.

Una cobertura `complete` reemplaza toda la particion. Una cobertura
`month_to_date` reemplaza solamente el intervalo declarado y preserva las
filas anteriores o posteriores ya canonicas. Las particiones de otros meses y
familias permanecen referenciadas sin reescritura. Una entrega ya activa
devuelve `sin_cambios`, una revision con `extract_timestamp` anterior se
rechaza y un fallo antes de activar el puntero deja vigente la version previa.

Paso `T2_RECONCILIACION_CRUDOS_OK`: correccion parcial con preservacion fuera
del intervalo, incorporacion de meses nuevos, mes completo, particion COM
vacia, revision vieja, recuperacion tras fallo posterior al manifiesto y
equivalencia de hashes logicos entre local y S3 simulado. Tambien pasaron
`T2_ARCHIVO_CRUDOS_OK` y la regresion completa R09.

La tarea 2B queda cerrada en alcance local/S3 simulado. Todas las pruebas
usaron destinos temporales: no se escribio el `data/crudos` real, no se creo
checkpoint, no se calcularon features ni scores y no se publico. Para llevar
2B a datos reales falta confirmar el prefijo S3, la politica de escritor unico
y si las 21 particiones historicas existentes se importan como version base o
se regeneran desde una entrega `fuentes_v2`. Ese alta real no forma parte de
este cierre.

### Cierre local de la tarea 2C - Bootstrap validado

Se agrego `scripts/inicializar_pipeline_local.R`. Parte de los dos Parquet
originales, genera una entrega inicial `fuentes_v2`, ejecuta 2A y 2B bajo una
raiz nueva y coteja por contenido las 21 particiones de cada familia contra el
almacen local verificado. Los meses anteriores se declaran completos y
septiembre `month_to_date`; no se inventa un cierre para el ultimo mes.

Paso `T2_BOOTSTRAP_LOCAL_RAPIDO_OK` con fixture de dos meses y repeticion
idempotente. Tambien pasaron R02, 2A, 2B y la regresion completa R09. El comando
reproducible queda en `cerebro_rf/comandos_regeneracion.md`.

La primera corrida real, en
`runtime/bootstrap_local_20261127_105201`, se detuvo despues de 4 min 34 s al
validar septiembre COM. El Parquet representa la hora civil original como un
timestamp UTC sin zona; interpretarlo como instante de Montevideo desplazaba
1.286 filas del comienzo de septiembre hacia el 31 de agosto. Se corrigio la
interpretacion sin alterar los valores almacenados. La comprobacion real de
bordes ahora da cero filas fuera del intervalo y las pruebas rapidas 2A, 2B y
2C pasan. La salida parcial se preserva como evidencia; en ese punto faltaba
repetir en una raiz nueva y obtener el marcador de cierre.

La segunda corrida, `runtime/bootstrap_local_20261127_111942`, alcanzo el
ultimo mes de levantes y se detuvo tras 51 min 28 s. La particion septiembre
incluye 903 registros tardios con `levante_fact` anterior al inicio civil del
mes; algunos son eventos administrativos sin fecha de levante. En una primera
version canonica no existe contenido exterior que preservar, por lo que la
particion y su conteo son la autoridad. Se movio la validacion del intervalo al
caso que realmente fusiona contra una version previa. La prueba rapida agrega
este borde y pasan 2B/2C. En ese momento no se habia activado `current.json`,
por lo que la misma salida se pudo reanudar sin borrar ni copiar otra vez el
archivo confirmado.

La reanudacion activo la version canonica y llego al cotejo, pero el primer
intento informo una diferencia falsa en `com/202501`. La referencia real se
lee como `data.table` y `anio_mes` entero por la particion Hive, mientras el
Parquet canonico conserva `anio_mes` como double. El comparador ahora selecciona
las columnas sin semantica `data.table` y normaliza ese tipo tecnico antes del
hash. Para `com/202501` coinciden las 47.418 filas y el hash logico. Paso
`T2_BOOTSTRAP_LOCAL_RAPIDO_OK` con este borde reproducido.

La reanudacion final sobre `runtime/bootstrap_local_20261127_111942` dio
`T2_BOOTSTRAP_LOCAL_OK` y codigo 0: 21 meses, 2.116.835 filas COM y 3.766.042
levantes. Archivo y reconciliacion devolvieron `sin_cambios`; se confirmaron
42 particiones, `current.json`, la carpeta `app/` y la limpieza de la cache.
El cotejo final demoro 2 min 20,53 s. La tarea 2C queda cerrada en alcance
local; esto no calcula derivados, no publica y no autoriza avanzar al paso
siguiente sin una instruccion separada.

### Preparacion de la corrida historica - lector canonico

El primer intento de carga historica desde `crudos/partitions/` se detuvo al
leer COM: los Parquet canonicos ya contienen `anio_mes` como double y el lector
intentaba agregar la particion Hive como int32. No se calcularon derivados. El
lector ahora detecta si `anio_mes` esta embebido y solo lo recupera de la ruta
cuando falta. Paso `R04_REGLAS_OK` con 37 comprobaciones y la lectura real dio
`CANONICAL_READER_OK` para 2.116.835 filas COM y 3.766.042 levantes. La corrida
historica completa permanece pendiente del usuario.

### Preparacion historica vectorizada - 2026-11-28

La primera corrida historica mostro que `preparar_datos_levante_bloque()`
normalizaba una sola vez, pero reconstruia y acumulaba un resultado por dia.
Ese camino no termino para 621 dias y no dejo un RDS. Se reemplazo el `lapply`
diario por una secuencia de cambios por `fecha_fact` y joins temporales contra
todos los cortes. Cada registro entra desde el primer corte de las 01:00 de
Montevideo que lo conoce; se conservan estado, atributos, reactivaciones,
registros tardios y la regla historica para varios levantes del mismo dia.

Paso `R04_REGLAS_OK` con 37 comprobaciones. La tercera salida real quedo en
`runtime/cotejo_vectorizado_20261128_v3/derivados.rds` y dio
`R10_COTEJO_REAL_OK`: igualdad exacta en `assignments`, `base` y `features`
para 13-14/09/2026, con 611.445 de 3.766.042 filas de contexto. El camino ya
no recorre `dias` con `lapply`; la corrida completa 02/01/2025-14/09/2026 es
la unica validacion larga pendiente y queda a cargo del usuario.

La corrida completa termino en 43 min 42 s y escribio
`data/procesado/carga_historica_20261128_130502/derivados.rds`. La validacion
posterior dio `HISTORICO_VALIDO_OK`: 689.923 asignaciones, 4.811.463 filas de
base y features, 9.168 clusters y 621 dias continuos del 02/01/2025 al
14/09/2026. No hay duplicados en `dia/id` ni `dia/cluster_id`; coinciden
`processed_through` y la politica `01:00_America/Montevideo_y_COM_D-2`.

### Preparacion del primer incremento local - 2026-11-30

Se agrego `scripts/actualizar_datos_com.R` para continuar el historico
confirmado con un bloque contiguo. El recorrido conserva literalmente las
filas anteriores de asignaciones, base y features; calcula la base nueva con
los cortes de levantes de las 01:00 de Montevideo y reconstruye solo las
features del bloque usando el estado previo, 32 dias de contexto para las
ventanas de 7/30 dias y el ultimo reclamo anterior.

Paso `T2_INCREMENTO_DATOS_OK`: el calculo continuo y la reanudacion producen
las mismas columnas, tipos y valores; el prefijo previo queda intacto; una
segunda ejecucion logica da el mismo resultado; un rango discontinuo se
rechaza; y un bloque sin asignaciones mantiene el esquema. Tambien pasaron las
37 comprobaciones R04 y el parseo de los archivos modificados.

La corrida real 15/09-08/10 con los snapshots de octubre no se ejecuto en esta
sesion. Queda a cargo del usuario con el comando exacto de
`cerebro_rf/comandos_regeneracion.md`. Como esos snapshots no declaran cierre,
el resultado esperado conserva `cierre=no_declarado`; no habilita scoring ni
publicacion y no cierra R10 integral.

### Persistencia Parquet de derivados - 2026-11-30

La salida real hasta el 08/10 se convirtio a
`data/procesado/parquet_octubre_20261130_174221` en 2 min 25 s, con codigo 0 y
marcador `PARQUET_DERIVADOS_OK`. Assignments, base y features quedaron
particionadas por `anio_mes`; solo el estado pequeno permanece en
`checkpoint.rds`, junto a `manifest.json`.

Se centralizo el contrato en `R/acceso/derivados_parquet.R`. El actualizador
puede leer un RDS legado o una carpeta Parquet y toda salida nueva se escribe
directamente como Parquet particionado, sin otro RDS completo. Paso
`DERIVADOS_PARQUET_OK` con un fixture que escribe, relee y continua un bloque.
No se repitio la corrida real ni se publico en S3.

### Derivados versionados por particion - 2026-11-30

Se agrego `R/acceso/derivados_versionados.R` y el CLI
`scripts/inicializar_derivados_versionados.R`. La primera incorporacion crea
objetos Parquet inmutables, un checkpoint con solo 32 dias de contexto y estado
acumulado, un manifiesto completo y `derivados/current.json`. Los incrementos
leen ese checkpoint, recalculan el bloque y reemplazan solo las particiones
mensuales alcanzadas; las demas conservan su `object_key`. La activacion del
puntero ocurre al final y el manifiesto conserva `previous_version_id`.

Paso `DERIVADOS_VERSIONADOS_OK`: un fixture con diciembre y enero agrego un
nuevo dia de enero; los objetos de diciembre quedaron identicos y solo enero
cambio. Tambien paso `DERIVADOS_PARQUET_OK`. No se importo todavia la salida
real `parquet_octubre_20261130_174221` ni se escribio en S3.

### Scoring diario ZL versionado - 2026-12-04

Se agregaron el preflight y el ejecutor diario de Zona Limpia. El recorrido usa
el modelo, las referencias y los derivados activos, lee solo la particion
mensual necesaria y activa `scoring/zona_limpia/current.json` al final. La
prueba sintetica dio `SCORING_ZL_VERSIONADO_OK` y el preflight real para
2026-10-08 dio `SCORING_ZL_PREFLIGHT_READY`. El usuario ejecuto la corrida y
activo `scoring_zl_20261008_47c149202931`, con 7487 predicciones para ese dia.
No se entreno ningun modelo.

### Registro inicial A0/P3 - 2026-12-04

Se agrego el registro versionado del bundle agregado `A0/P3_compacto`, con
lector del puntero activo y rechazo de reemplazo implicito. El fixture dio
`REGISTRO_MODELO_AGREGADO_OK` y el bundle real coincidio con el SHA-256 fijado
en el inventario. La activacion real queda a cargo del usuario; el scoring
agregado diario sigue pendiente.

### Proximos componentes al cierre 2026-12-04

1. Ejecutar y confirmar el registro real `a0_p3_compacto_r07`.
2. Implementar el preflight y scoring agregado fuera del periodo de
   entrenamiento, usando historia suficiente, geografia y calendario
   versionados; no reutilizar A0 final sobre fechas de entrenamiento.
3. Persistir la serie `P3_compacto` por segmento, barrio y Montevideo con
   manifiesto y puntero recuperables.
4. Componer productos coherentes para la app con COM, ZL y agregado; validar
   versiones espaciales, fechas, conteos y sumas territoriales antes de activar.
5. Agregar el entrypoint operativo unico y reservar para el usuario las
   corridas largas y la aceptacion real Impala/S3 en Cloudera.

### Preflight A0/P3 versionado - 2026-12-06

Se agregaron referencias versionadas de barrio, segmento y feriados, junto con
el preflight y ejecutor diario A0/P3. La receta conserva por defecto el alcance
R07 y habilita explicitamente fechas `fuera_split` solo para operacion posterior
al entrenamiento. El dia objetivo se marca con observado desconocido antes de
construir ventanas D-2. Pasaron `REGISTRO_REFERENCIAS_AGREGADO_OK` y
`SCORING_AGREGADO_VERSIONADO_OK`. Se activaron las referencias reales
`aggregate_ref_v2026_05_25_ef21d13125ff`, con 9168 clusters y 80 feriados. El
preflight real dio `SCORING_AGREGADO_PREFLIGHT_READY` para 2026-10-08, contexto
desde 2026-05-31. La inferencia real queda a cargo del usuario.

### Composicion de productos app - 2026-12-06

El usuario activo `scoring_aggregate_20261008_7d9ab253eb8d`, con 879 segmentos
y 62 barrios. Se agrego el registro versionado del maestro y mapa de la app, y
quedo activo `app_ref_v2026_05_25_5ad9106aa793` con 9168 clusters. El nuevo
ensamblador adapta COM/ZL y la serie A0/P3 al contrato R08 sin recalcular
scores, valida rankings, suma barrial y referencias, y escribe primero en
staging. Pasaron `REGISTRO_REFERENCIAS_APP_OK` y
`ENSAMBLAR_ACTIVOS_APP_OK`; el preflight real dio
`PUBLICACION_APP_PREFLIGHT_READY` para 2026-10-08. La construccion y
publicacion reales quedaron confirmadas por el usuario.

### Entry point operativo unico - 2026-12-07

Se agrego `scripts/ejecutar_pipeline_operativo.R`. El mismo comando selecciona
rutas locales o prefijos S3 mediante DCF, materializa la entrega vigente y
coordina archivo, reconciliacion, derivados, los tres scorings y la publicacion
activa de la app. Cada etapa conserva su puntero transaccional y la publicacion
usa una identidad determinista de procedencia, por lo que una repeticion
coherente no crea otra version.

La referencia de miembros de clusters quedo versionada como
`pipeline_ref_v2026_05_25_d1cd58d0ec96`. Pasaron
`REGISTRO_REFERENCIA_PIPELINE_OK` y `PIPELINE_OPERATIVO_LIVIANO_OK`; estas
pruebas no leen datos reales ni ejecutan el recorrido completo. La corrida
local real y la aceptacion Impala/S3 en Cloudera quedan a cargo del usuario.

### Reconstruccion historica por bloques - 2026-12-07

La publicacion operativa de un dia no reemplaza el historico requerido por la
app. Se agrego `scripts/reconstruir_historico_app.R`: conserva los 509 dias de
la semilla R08, del 2025-01-01 al 2026-05-24, y prepara el tramo faltante hasta
2026-10-08 como un bloque. COM recalcula D-2 una sola vez para toda la historia
causal; ZL usa una matriz unica y A0/P3 construye una sola base con 130 dias de
contexto. Solo la validacion de contrato revisa los dias individualmente.

Paso `HISTORICO_APP_BLOQUES_OK`: continuidad, preservacion de la semilla,
equivalencia entre COM por bloque y cortes sucesivos, productos operativos y
conteos. La primera comprobacion real acotada detecto correctamente que usar
directamente las ventanas persistidas no reproducia el score COM activo; el
constructor fue corregido para recalcular D-2 causalmente. No se ejecuto la
corrida historica real ni se activo otra publicacion; queda a cargo del usuario.

## Criterio de finalizacion

### Estructura local y S3

La raiz local es `reconstruccion/data/` y corresponde al prefijo S3
`data/AD/app_operativa_rf/`. Las rutas relativas se conservan al copiar.
`ingesta/` contiene la entrega vigente, `crudos/` conserva COM y levantes
particionados por `anio_mes`, `procesado/` contiene las bases, variables,
modelos y estado, y `app/` contiene la publicacion versionada. Los snapshots
de entrada pueden permanecer en `data/paraprobar/`. La raiz local queda
excluida de Git.

Al configurar S3, `PIPELINE_PROCESADO_S3_PREFIX` apunta a
`data/AD/app_operativa_rf/procesado`; `PIPELINE_S3_PREFIX` y `APP_S3_PREFIX`
apuntan a `data/AD/app_operativa_rf/data`. La escritura de la carga inicial y
la recuperacion incremental bajo esta estructura se validan por separado.

Se archivaron localmente los Parquet originales en `data/crudos/com/` y
`data/crudos/levante/` bajo la raiz de reconstruccion. Cada fuente tiene
21 particiones, de `202501` a `202609`. Se valido cada archivo contra su
contenido de origen y se comprobo la lectura particionada con Arrow en R.
Conteos: 2.116.835 filas COM y 3.766.042 de levantes. `anio_mes` se recupera
de la ruta Hive. Los snapshots de octubre y noviembre quedan fuera de esta
carga y no hay cierre declarado para el ultimo mes. Falta conectar este
almacen al calculo de variables y escribir la base en `procesado/`.

Criterios acordados satisfechos y limites registrados; transicion queda pendiente de aprobacion separada.

### Limpieza de despliegue Cloudera - etapa 1 (2026-12-02)

Se agrego `config/despliegue_cloudera.json` como lista explicita del codigo
operativo. Tests, herramientas de migracion, cerebro, tareas, runtime y datos
no se borran, pero quedan fuera del despliegue. El ejemplo DCF usa los prefijos
confirmados de ingesta, procesados y app; la configuracion exige los dos
prefijos de salida cuando el backend es S3.

Se agrego `scripts/validar_entorno_cloudera.R`. En modo codigo no conecta ni
lee datos y dio `CLOUDERA_CODIGO_OK` para 55 archivos. El modo completo valida
selectores, paquetes, interprete Python y `cml.data_v1`, tambien sin conectarse
a S3. Pasaron las 26 comprobaciones R02 y la regresion R09 local/S3 simulada.
La etapa 2 debe clasificar y adaptar los entrypoints de scoring y orquestacion;
no se elimino ni movio ningun archivo.

## Notas y decisiones pendientes

No cambiar abastecimiento, publicacion o despliegue actual al cerrar esta tarea. La frecuencia/metricas de degradacion, umbrales de promocion y cantidad/plazo de versiones anteriores a retener deben definirse antes de automatizar el reentrenamiento.

Antes de aprobar una sustitucion, revisar expresamente los tres desvios ZL respecto de la publicacion historica registrados en R06. La equivalencia con insumos actuales iguales no certifica la procedencia de aquella publicacion; documentar la resolucion o la limitacion aceptada en la propuesta de transicion.

Aplicar [politica de pruebas y corridas largas](../cerebro_rf/reglas_trabajo.md). No finalizar con validaciones obligatorias pendientes. No ejecutar la tarea siguiente sin instruccion.

[Volver al indice](index.md)

