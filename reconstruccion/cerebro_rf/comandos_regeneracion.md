# Comandos para regenerar el histórico y la publicación de la app

Ejecutar desde `reconstruccion/` en PowerShell. Usar los crudos originales y el snapshot anterior de octubre. Los Parquet nuevos de noviembre quedan para probar la actualización incremental.

## 1. Validar el corte del 8 de octubre

**Pruebas de componentes.** El preparador común de levantes ya admite `dia_prediccion` y filtra por hora de registro antes de calcular ese día. Estas pruebas cubren esa regla y el motor incremental COM. La validación de punta a punta del 8 de octubre sigue pendiente, y el cierre de COM de esa descarga no está confirmado.

```powershell
Set-Location 'C:/DARIO/Git/modelo_com_jupiter/reconstruccion'
$rscript = 'C:/Program Files/R/R-4.5.1/bin/Rscript.exe'
& $rscript --vanilla tests/test_reglas_com_r04.R
& $rscript --vanilla tests/test_scoring_incremental_com.R
```

Resultados esperados `R04_REGLAS_OK` y `R05_OK`.

El corte de levantes del 8 de octubre se verificó con los crudos anteriores y 90 días de contexto. Se generaron 10.652 filas de contenedor, 10.606 elegibles, con claves únicas y sin registros usados después de las 01:00 de Montevideo.

## 2. Reconstruir las bases y las variables

**Piloto del 8 de octubre.** El modo `--piloto-parquet` lee los dos archivos de la descarga anterior y la referencia espacial versionada. Genera `derivados.rds` en un directorio nuevo, con la base del bloque y `features_dia` para el 8 de octubre. El cierre de COM queda sin declarar.

```powershell
$salidaPiloto = "runtime/piloto_oct08_$(Get-Date -Format yyyyMMdd_HHmmss)"
& $rscript --vanilla scripts/preparar_datos_com.R --piloto-parquet `
    ../data/paraprobar/datos_com_snapshot.parquet `
    ../data/paraprobar/datos_levante_snapshot.parquet `
    ../data/reference/clusters/cluster_members_ref `
    v2026_05_25 2026-09-01 2026-10-08 $salidaPiloto
```

La corrida verificada quedó en `runtime/piloto_oct08_validado/derivados.rds`. La base contiene 38 días y `features_dia` contiene 7.487 clústeres del 8 de octubre, con claves únicas. Las ventanas COM de 7 y 30 días coincidieron con un cálculo independiente por fechas hasta D−2.

### Carga inicial

El mismo ejecutable tiene el modo `--carga-inicial`. Recibe los dos Parquet originales, una referencia espacial y un rango. Calcula los levantes disponibles a la 01:00 de Montevideo de cada día y las ventanas de COM hasta D−2. Guarda la base, las variables y la fecha hasta la que procesó en `derivados.rds`. La prueba con los Parquet originales generó 15.003 filas únicas para el 13 y 14 de septiembre de 2026. Ese rango corto prueba la ejecución con datos reales. La validación de ventanas completas y el rendimiento del rango completo están pendientes.

```text
Rscript scripts/preparar_datos_com.R --carga-inicial <com.parquet> <levante.parquet> <referencia> <version> <desde> <hasta> <salida_relativa>
```

La carga inicial usa `datos_com.parquet` y `datos_levante.parquet`. La entrega
anterior de octubre corresponde al primer incremento y los archivos
`_cloudera.parquet` a la prueba posterior. El incremento local se ejecuta con
`actualizar_datos_com.R`, documentado despues de la carga historica.

La salida de referencia del 13 y 14 de septiembre está en `runtime/prueba_carga_inicial_20261125_180316/derivados.rds`. Demoró aproximadamente 20 minutos según la medición del usuario. Antes de correr un rango más largo, optimizar por bloques y comparar los resultados con esta salida. El RDS de dos días sirve para verificar la ejecución, pero sus ventanas de COM carecen del historial necesario para entrenamiento.

El preparador optimizado se probó el 26 de noviembre con una muestra real de 200 contenedores. Las 51 columnas de levantes coincidieron para las 386 filas y la etapa medida bajó de 36,37 a 15,82 segundos.

La corrida completa del 13 y 14 de septiembre tardó 11,68 minutos. La salida `runtime/prueba_carga_optimizada_20261126_101053/derivados.rds` coincide exactamente con la referencia en variables, base y asignaciones. El siguiente paso es medir el tiempo por etapa antes de ampliar el rango.

La preparación por bloques ahora conserva 90 días y un estado previo compacto
por contenedor. Pasaron los casos acotados de bordes del corte, registro tardío,
reactivación y cruce de bloque. En una muestra real de 200 contenedores, el
contexto bajó de 59.851 a 9.788 filas, de 14,7 a 2,3 MB, y los dos cortes de
12,83 a 3,20 segundos, con columnas operativas idénticas. Esta muestra no
reemplaza el cotejo completo.

El cotejo real terminó con `R10_COTEJO_REAL_OK`: igualdad exacta en
`assignments`, `base` y `features`. El contexto bajó de 3.766.042 filas y
956,7 MB a 611.445 filas y 148,4 MB. La suma de etapas fue 789,43 segundos,
aproximadamente un 36 % menos que el perfil anterior. La salida nueva quedó en
`data/procesado/cotejo_levantes_bloque_20261126_162114/derivados.rds`.

Para repetir el comparador sin problemas de quoting de PowerShell:

```powershell
& $rscript --vanilla herramientas_migracion/cotejar_derivados_com.R `
    runtime/prueba_carga_optimizada_20261126_101053/derivados.rds `
    "$salida/derivados.rds"
```

Resultado esperado: `R10_COTEJO_REAL_OK`. La tarea 1 de la auditoría quedó
cerrada. Esto no autoriza ampliar al histórico completo.

## 2A. Inicializar y cotejar los crudos locales

El bootstrap local parte de los dos Parquet originales y construye una raíz
aislada con entrega `fuentes_v2`, archivo inmutable y particiones canónicas.
Compara las 42 particiones contra `data/crudos/com` y
`data/crudos/levante`, sin calcular features, scores ni publicaciones. La
corrida completa queda a cargo del usuario.

```powershell
$salidaBootstrap = "runtime/bootstrap_local_$(Get-Date -Format yyyyMMdd_HHmmss)"
& $rscript --vanilla scripts/inicializar_pipeline_local.R `
    ../data/paraprobar/datos_com.parquet `
    ../data/paraprobar/datos_levante.parquet `
    data/crudos/com `
    data/crudos/levante `
    $salidaBootstrap
$codigoBootstrap = $LASTEXITCODE
Write-Host "SALIDA_BOOTSTRAP=$salidaBootstrap"
Write-Host "EXIT_CODE=$codigoBootstrap"
```

Resultado esperado: `T2_BOOTSTRAP_LOCAL_OK`, `meses=21`,
`filas_com=2116835`, `filas_levante=3766042` y código 0. Repetir exactamente
el comando contra la misma salida debe informar `archivo=sin_cambios` y
`reconciliacion=sin_cambios`.

La corrida real quedó validada en
`runtime/bootstrap_local_20261127_111942`: 42 particiones, los conteos
esperados, repetición idempotente y código 0. El cotejo final demoró 2 min
20,53 s. La tarea 2C quedó cerrada en alcance local.

La entrada también admite las carpetas particionadas `data/crudos/com` y
`data/crudos/levante` dentro de `reconstruccion/`. Para verificar ese recorrido
con el mismo rango de dos días, generar el RDS en una carpeta de prueba bajo
`data/procesado/` y compararlo con la salida de referencia. La carga inicial
todavía lee todas las particiones y guarda un RDS por corrida.

Para medir la corrida real de dos días, activar `RF_MEDIR_ETAPAS=1` y
guardar la salida de consola. Los mensajes `TIEMPO_ETAPA` muestran el
tiempo de pared de la lectura, la preparación de levantes observados,
cada corte operativo, la asignación, la base, las ventanas y la escritura.
Usar una carpeta de salida nueva.

```powershell
$env:RF_MEDIR_ETAPAS = '1'
$salida = "data/procesado/perfil_carga_$(Get-Date -Format yyyyMMdd_HHmmss)"
try {
    & $rscript --vanilla scripts/preparar_datos_com.R --carga-inicial `
        data/crudos/com data/crudos/levante `
        ../data/reference/clusters/cluster_members_ref `
        v2026_05_25 2026-09-13 2026-09-14 $salida
} finally {
    Remove-Item Env:RF_MEDIR_ETAPAS
}
```

### Carga histórica vectorizada

El preparador histórico resuelve todos los cortes mediante joins temporales;
no reconstruye ni acumula una tabla independiente por cada día. La salida real
de dos días `runtime/cotejo_vectorizado_20261128_v3/derivados.rds` dio
`R10_COTEJO_REAL_OK` exacto contra la referencia. La aceptación completa queda
a cargo del usuario:

```powershell
$salida = "data/procesado/carga_historica_$(Get-Date -Format yyyyMMdd_HHmmss)"
$env:RF_MEDIR_ETAPAS = '1'
$inicio = Get-Date
try {
    & $rscript --vanilla scripts/preparar_datos_com.R --carga-inicial `
        runtime/bootstrap_local_20261127_111942/procesado/crudos/partitions/com `
        runtime/bootstrap_local_20261127_111942/procesado/crudos/partitions/levante `
        ../data/reference/clusters/cluster_members_ref `
        v2026_05_25 2025-01-02 2026-09-14 $salida
    $codigo = $LASTEXITCODE
} finally {
    Remove-Item Env:RF_MEDIR_ETAPAS -ErrorAction SilentlyContinue
}
$duracion = (Get-Date) - $inicio
Write-Host "SALIDA=$salida"
Write-Host "EXIT_CODE=$codigo"
Write-Host "DURACION=$($duracion.ToString())"
Write-Host "RDS_EXISTE=$(Test-Path "$salida/derivados.rds")"
```

Resultado esperado: `COM_DATOS_OK`, código 0 y `derivados.rds`. Esta corrida
todavía escribe al final y no tiene checkpoint intermedio; si se interrumpe,
debe repetirse con una salida nueva.

### Incremento local hasta el 8 de octubre

El incremento parte del historico validado hasta el 14/09/2026. Calcula solo
el bloque 15/09-08/10, conserva sin cambios las filas anteriores y usa la base
previa como estado para las ventanas de 7 y 30 dias y el ultimo reclamo. Los
cortes de levantes siguen siendo diarios a las 01:00 de Montevideo y COM usa
D-2. El snapshot no declara cierre contractual, por lo que la salida queda con
`cierre=no_declarado`.

```powershell
$historico = 'data/procesado/carga_historica_20261128_130502/derivados.rds'
$salida = "data/procesado/incremento_octubre_$(Get-Date -Format yyyyMMdd_HHmmss)"
$env:RF_MEDIR_ETAPAS = '1'
$inicio = Get-Date
try {
    & $rscript --vanilla scripts/actualizar_datos_com.R `
        $historico `
        ../data/paraprobar/datos_com_snapshot.parquet `
        ../data/paraprobar/datos_levante_snapshot.parquet `
        ../data/reference/clusters/cluster_members_ref `
        v2026_05_25 2026-09-15 2026-10-08 $salida
    $codigo = $LASTEXITCODE
} finally {
    Remove-Item Env:RF_MEDIR_ETAPAS -ErrorAction SilentlyContinue
}
$duracion = (Get-Date) - $inicio
Write-Host "SALIDA=$salida"
Write-Host "EXIT_CODE=$codigo"
Write-Host "DURACION=$($duracion.ToString())"
Write-Host "MANIFEST_EXISTE=$(Test-Path "$salida/manifest.json")"
```

Resultado esperado desde la version actual: `COM_INCREMENTAL_PARQUET_OK`,
codigo 0, `manifest.json`, `checkpoint.rds` pequeno y las tres tablas Parquet
particionadas. La prueba rapida `tests/test_incremento_datos_com.R` compara el
resultado continuo contra historico mas incremento, preserva el prefijo,
prueba repeticion y rechaza discontinuidades. Su marcador es
`T2_INCREMENTO_DATOS_OK`. `tests/test_derivados_parquet.R` agrega escritura,
lectura y continuacion con marcador `DERIVADOS_PARQUET_OK`.

La corrida real de octubre fue anterior a este cambio y produjo el ultimo RDS
completo. Se convirtio una sola vez con `convertir_derivados_parquet.R` a
`data/procesado/parquet_octubre_20261130_174221` en 2 min 25 s. Esa carpeta es
la fuente para inicializar una sola vez el almacen versionado; no volver a
generar ni subir el RDS completo.

```powershell
$almacenProcesado = 'data/procesado/almacen_versionado'
& $rscript --vanilla scripts/inicializar_derivados_versionados.R `
    data/procesado/parquet_octubre_20261130_174221 `
    $almacenProcesado
```

Resultado esperado: `DERIVADOS_VERSIONADOS_INICIAL_OK`. El comando copia cada
particion una sola vez como objeto inmutable, construye el checkpoint compacto
y activa `derivados/current.json`. La corrida real queda a cargo del usuario.

Los incrementos posteriores usan el mismo almacen y ya no reciben una carpeta
de salida. El ultimo argumento es `hasta`:

```text
Rscript scripts/actualizar_datos_com.R <almacen_procesado> <com.parquet> <levante.parquet> <referencia> <version> <desde> <hasta>
```

Solo los meses comprendidos entre `desde` y `hasta` generan objetos nuevos.
El resto se reutiliza por referencia en el manifiesto. Resultado esperado:
`COM_INCREMENTAL_PARQUET_OK` y una nueva version activa con
`previous_version_id`.

## 3. Reentrenar COM y Zona Limpia

**Pendiente de preparar las entradas desde las variables nuevas.** El entrenador existe y se ejecuta una vez por modelo. Los nombres de los paquetes de entrada son los previstos para esta corrida. Evaluar ambos candidatos antes de elegir cuál se usa en la app. Incluir A0/P3 solo si se habilita el pronóstico agregado.

```powershell
$salida = 'runtime/regeneracion_octubre'
& $rscript --vanilla scripts/entrenar_modelo.R "$salida/entrada_com.rds" "$salida/modelo_com"
& $rscript --vanilla scripts/entrenar_modelo.R "$salida/entrada_zl.rds" "$salida/modelo_zl"
```

Resultado esperado `R06_TRAINING_OK` para cada modelo. Revisar las métricas y los splits guardados.

## 4. Puntuar y revisar la app

**Pendiente de encadenar la predicción de los modelos elegidos con la construcción del paquete para la app.** `predecir_com.R` usa el bundle fijo de la muestra R03 y no corresponde a esta regeneración. Una vez generado el paquete con los scores, usar los siguientes comandos.

```powershell
& $rscript --vanilla scripts/construir_productos_app.R "$salida/entrada_app.rds" "$salida/publicacion"
$env:RF_APP_PUBLICATION = (Resolve-Path "$salida/publicacion").Path
& $rscript --vanilla scripts/run_app.R
```

## 5. Subir la base inicial a S3

**Pendiente de R10 para las bases procesadas y el estado.** La publicación de la app ya tiene un ejecutable. Correrlo en Cloudera cuando la publicación local haya sido validada y esté disponible allí. Con `PIPELINE_STORAGE_BACKEND=cloudera_s3`, usa el prefijo de la app configurado en `.Renviron`.

```bash
PIPELINE_STORAGE_BACKEND=cloudera_s3 Rscript scripts/publicar_productos.R runtime/regeneracion_octubre/publicacion runtime/almacen_local piloto_octubre
```

El comando publica una versión nueva. La activación se hace después de revisar la versión. La carga de las bases procesadas y del estado recuperable requiere cerrar su implementación antes de probar la entrega nueva de noviembre.
