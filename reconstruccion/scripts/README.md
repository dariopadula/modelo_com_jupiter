# Ejecución del sistema

Esta carpeta contiene puntos de entrada operativos y algunos ejecutables
históricos conservados como referencia. El manifiesto
`../config/despliegue_cloudera.json` define cuáles se despliegan.

## Estado del scoring COM

- `predecir_com.R` es legado R03/R04: depende de `runtime/r03_com`, de un
  `derivados.rds` y de una biblioteca personal de Windows. No se despliega ni
  debe utilizarse en Cloudera.
- `scoring_com_incremental.R` es el arnés de validación R05: recibe un paquete
  RDS completo y no está conectado al almacén Parquet versionado. Tampoco se
  despliega.
- `R/operacion/scoring_incremental_com.R` contiene el motor reusable y conserva
  los controles de cierre COM, frescura de levantes y corte de las 01:00 de
  Montevideo.
- `inicializar_scoring_com.R` crea exclusivamente el primer estado operativo:
  exige un día explícito, verifica derivados, cierres y modelo activos, lee
  solo las columnas de estado de las particiones de features necesarias y
  activa un snapshot sin predicciones históricas. No reemplaza un estado ya
  existente ni ejecuta el scoring incremental.
- `ejecutar_scoring_com.R` continúa desde el snapshot activo hasta un día
  explícito. Lee únicamente particiones de `features` hasta ese día y, dentro
  de ellas, las columnas exigidas por el motor y el bundle activo. Conserva
  predicciones anteriores, reemplaza controles de días reintentados y activa
  el nuevo snapshot solo después de validarlo.

El contrato operativo de ambos entrypoints está en
`../config/contrato_scoring_com.json`. Fija los punteros versionados, el origen
de las marcas, el bloqueo cuando COM no tiene cierre declarado y la escritura
inmutable del resultado. No selecciona por sí solo un bundle ni inventa el
estado inicial: esas dos decisiones requieren confirmación explícita.

`R/registro/modelo_activo.R` valida los metadatos de
`modelos/com/current.json`, el hash del descriptor y el hash/ruta del bundle
antes de permitir su carga. El puntero no promueve candidatos: exige un
descriptor R02 con estado `activo`, COM D−2 y corte de levantes 01:00.
El lector `rf_read_active_com_model()` descarga descriptor y bundle mediante el
almacén configurado, verifica ambos SHA-256 y comprueba que las variables y la
versión espacial del bundle coincidan con el descriptor. La caché es local y
solo reutiliza archivos cuyo hash siga siendo válido.

`registrar_modelo_com_inicial.R <bundle.rds> <almacen_local> <model_version>
<training_reference>` cubre exclusivamente el primer registro. Valida el
bundle COM D−2, publica bundle y descriptor inmutables y activa el puntero al
final. Rechaza cualquier ejecución si ya existe un modelo COM activo; no sirve
para promover o reemplazar modelos posteriores.

`R/operacion/estado_scoring_com.R` define un bootstrap explícito: exige día,
cierre COM suficiente para D−2, versión de derivados y modelo activo. No
inventa predicciones históricas. También valida el manifiesto inmutable de las
tres tablas Parquet (`state`, `predictions`, `controls`) y su puntero actual.
La escritura usa objetos identificados por SHA-256, publica el manifiesto
`ready` y reemplaza `scoring/com/current.json` únicamente al final. La lectura
vuelve a verificar hashes y conteos antes de devolver el snapshot.

`validar_scoring_com.R <almacen_local_o_cache> [bootstrap_day]` realiza el
preflight sin puntuar ni escribir: conecta derivados, entrega archivada,
modelo activo y estado previo. Devuelve un bloqueo explícito si falta cierre,
modelo o día inicial; con S3 usa el mismo comando y la configuración Cloudera.

`inicializar_scoring_com.R <almacen_local_o_cache> <bootstrap_day>` ejecuta el
bootstrap confirmado por ese día y publica el primer snapshot inmutable. Debe
usarse una sola vez, después de revisar el preflight; no entrena, no puntúa y
no infiere predicciones históricas.

`ejecutar_scoring_com.R <almacen_local_o_cache> <through_day>` continúa el
scoring ya inicializado. El día no puede ser anterior al estado ni posterior a
los derivados activos. Una repetición sin cambios no crea otra versión. El
comando no entrena ni publica productos para la app.

El recorrido R04 y la app R08 son verificaciones separadas en esta etapa:

1. `preparar_datos_com.R` prepara fuentes crudas o reutiliza tablas históricas preparadas y construye asignaciones, base y features propias.
2. `inicializar_derivados_versionados.R` incorpora una carpeta Parquet completa
   como primera version inmutable, construye el checkpoint de contexto y activa
   `derivados/current.json` al final.
3. `actualizar_datos_com.R` continua ese almacen con un bloque crudo contiguo.
   Escribe objetos nuevos solo para los meses afectados, reutiliza las
   particiones restantes en el manifiesto y activa la version al final.
4. `predecir_com.R` conserva la reproducción histórica R03/R04 y no forma parte
   del flujo operativo actual.
5. `run_app.R` abre la interfaz completa R08 sobre su publicacion local; todavía no consume `producto_com_actual.rds`. La coordinación de ambos recorridos se resolverá en R10.

R08 tiene un piloto importado de dos fechas en `runtime/r08_app/publicacion_piloto`. Para iniciarlo desde `reconstruccion/`:

```powershell
& 'C:\Program Files\R\R-4.5.1\bin\Rscript.exe' --vanilla scripts/run_app.R
```

El lanzador verifica paquetes y manifiesto `ready`, y usa el piloto por defecto. Para otra publicacion directa, definir `RF_APP_PUBLICATION`. Para un almacen versionado local, definir `RF_APP_STORE`; para S3, `APP_DATA_SOURCE=cloudera_s3` y su configuracion. La app fija la version al arrancar. Escucha por defecto en `http://127.0.0.1:3843`; detener con Ctrl+C. R08 finalizada con historico completo y revision aprobados; ver [productos R08](../cerebro_rf/productos_app_r08.md).

El motor incremental R05 se ejecuta aparte con `scoring_com_incremental.R <entrada.rds> <salida_nueva.rds>`. Su paquete debe incluir historia completa de features, bundle, estado inicial y marcas contractuales. Solo se validó con cierres sinteticos; no alimentar con el snapshot R04 como si su cierre estuviera declarado ni conectar el producto incremental a la app. Ver [alcance y contrato R05](../cerebro_rf/operacion_com_r05.md).

Desde la raíz de reconstruccion/, en PowerShell:

```powershell
& 'C:\Program Files\R\R-4.5.1\bin\Rscript.exe' --vanilla scripts/preparar_datos_com.R
& 'C:\Program Files\R\R-4.5.1\bin\Rscript.exe' --vanilla scripts/predecir_com.R
& 'C:\Program Files\R\R-4.5.1\bin\Rscript.exe' --vanilla scripts/run_app.R
```

Si se modifican los derivados del bloque piloto, renovar su validación con tests/test_datos_com_r04.R antes de inferir. Esa comparación de equivalencia no forma parte de la futura operación diaria. [Alcance, insumos y comandos R04](../cerebro_rf/datos_com_r04.md).

Todavía no es el pipeline completo: el ejecutor integral se construye/verifica en R10. R06-R08 finalizadas; R09 implementada con validacion remota pendiente. R05 aporta el motor incremental COM con validacion local acotada.

R09 agrega `extraer_fuentes.R`, `publicar_entrega.R`, `materializar_entrega.R`, `publicar_productos.R` y `activar_publicacion.R`. Los tres selectores de backend son independientes. Publicar productos no activa automaticamente salvo argumento `activar`; rollback explicito con `activar_publicacion.R <almacen_local> restaurar`. Requisitos, limites y comandos reales aislados en [R09](../cerebro_rf/acceso_publicacion_r09.md). No ejecutar placeholders ni asumir que una prueba simulada demuestra acceso remoto.

La tarea 2A agrega `archivar_entrega.R`: valida y materializa `fuentes_v2`,
archiva objetos inmutables bajo `archivo/<delivery_id>/` y confirma el
manifiesto al final. Una repeticion identica devuelve `sin_cambios`; el mismo
ID con contenido distinto se rechaza. No reconcilia `crudos/` ni calcula
derivados. El comparador puntual de la tarea 1 vive en
`herramientas_migracion/cotejar_derivados_com.R`, fuera de los ejecutables
operativos. Para una carga inicial sin historia anterior puede recibir
`context_days=0` como cuarto argumento; las entregas incrementales conservan el
valor predeterminado de 90 dias.

La tarea 2B agrega `reconciliar_crudos.R <delivery_id> <raiz_local_almacen>`.
Consume una entrega ya archivada, valida y prepara las particiones en staging,
escribe objetos inmutables y un inventario versionado, y activa al final
`crudos/current.json`. Una cobertura parcial reemplaza solo su intervalo. El
comando no construye checkpoint, features, scores ni publicaciones.

`preparar_entrega_snapshot.R` convierte dos snapshots Parquet completos en una
entrega incremental `fuentes_v2`: conserva solo los meses objetivo de COM y la
historia disponible de levantes hasta el corte. La salida debe ser nueva; si la
validacion falla, se elimina esa salida parcial. No archiva, reconcilia ni
recalcula derivados por si sola. Puede recibir `context_days=0` cuando el
snapshot no acredita los 90 dias pero el contexto anterior ya esta confirmado
en el almacen canonico; el archivado posterior debe usar el mismo valor.

`validar_estado_pipeline.R <almacen>` revisa solamente punteros y manifiestos de
crudos, derivados, modelo COM y scoring. Comprueba identidades, hashes, fechas,
cierre D-2 y disponibilidad de levantes sin leer Parquet ni bundles RDS.

`registrar_modelo_zl_inicial.R` registra el bundle
`operativo_segmento/random_dia_estratificado_mes` usado por la app, verifica su
receta e identidad y activa `modelos/zona_limpia/current.json` al final. No
entrena ni puntua y rechaza reemplazar un modelo ya activo.

`registrar_referencias_zl_iniciales.R` registra el Parquet territorial y el
calendario de feriados requeridos por ZL. Activa un puntero solo despues de
validar columnas, claves, hashes y compatibilidad espacial.

`validar_scoring_zl.R` comprueba modelo, referencias, derivados y fecha sin
puntuar. `ejecutar_scoring_zl.R` lee solo el mes necesario, puntua un dia y
activa `scoring/zona_limpia/current.json` al final.

`registrar_modelo_agregado_inicial.R` registra el bundle fijo A0/P3_compacto
como modelo activo versionado. No entrena ni calcula pronosticos.

`registrar_referencias_agregado_iniciales.R` une y versiona barrio, segmento y
feriados. `validar_scoring_agregado.R` comprueba el contexto mensual sin
puntuar. `ejecutar_scoring_agregado.R` lee 130 dias de contexto, fuerza el
observado del dia objetivo a desconocido y publica segmento, barrio y
Montevideo bajo `scoring/agregado/current.json`.

`registrar_referencias_app_iniciales.R` conserva el maestro y mapa vigentes.
`validar_publicacion_app.R` comprueba que COM, ZL, agregado y referencias
pertenezcan al mismo corte. `construir_publicacion_activa_app.R` adapta esas
salidas al contrato R08 y escribe una publicacion local nueva; no la activa.

`registrar_referencia_pipeline_inicial.R` incorpora una sola vez los miembros
de clusters requeridos para actualizar asignaciones y features. La referencia
queda versionada dentro del almacen procesado y, por eso, el mismo lector sirve
en local y S3.

`ejecutar_pipeline_operativo.R <dia_objetivo> [config.dcf|context_days]
[context_days]`
coordina la entrega vigente, archivo, reconciliacion, derivados, scoring COM,
scoring ZL, A0/P3 y publicacion de la app. Es idempotente: si el corte y su
procedencia ya estan activos no crea otra version. Las rutas locales se toman
de `INGESTA_LOCAL_ROOT`, `PIPELINE_LOCAL_ROOT` y `APP_LOCAL_ROOT`; en Cloudera
se usan los prefijos S3 del DCF. La cache temporal se elimina al terminar. El
script no extrae desde Impala, no reentrena y no ejecuta el bootstrap inicial.

`reconstruir_historico_app.R <publicacion_semilla> <dia_hasta> [config.dcf]`
es el alta historica excepcional. Reutiliza sin recalcular la semilla validada,
aplica COM, ZL y A0/P3 al tramo nuevo como bloques vectorizados, valida el
extremo contra los scores activos y activa una publicacion continua. No recorre
el pipeline completo una vez por dia. `validar_historico_app.R` ejecuta el
preflight y la equivalencia del extremo sin publicar; tambien recalcula la
historia COM D-2 una vez, por lo que no es un control instantaneo.

La tarea 2C agrega `inicializar_pipeline_local.R`. Inicializa una raiz nueva
desde los dos Parquet originales, llama a 2A/2B y coteja las particiones
canonicas contra una referencia. No modifica `data/crudos` ni usa S3.

`convertir_derivados_parquet.R` migra una salida RDS heredada al mismo contrato
particionado completo. Es una herramienta de transicion; luego
`inicializar_derivados_versionados.R` incorpora esas particiones al almacen
inmutable que usa el actualizador.

Pruebas en [tests/](../tests/); importaciones y comparaciones de migración en [herramientas_migracion/](../herramientas_migracion/). Esas herramientas no se llaman desde la ejecución operacional.

Entrenamiento separado: `entrenar_modelo.R <entrada.rds> <directorio_salida_nuevo>` ajusta solo COM reducido D-2 o ZL operativo_segmento, según el paquete propio. Produce un candidato, métricas y splits; no reemplaza modelos activos ni ejecuta operación diaria. [Requisitos, preparador y comandos R06](../cerebro_rf/entrenamiento_r06.md). Pruebas pequeñas y entrenamientos completos aprobados para R06; consultar los CSV corregidos de la corrida 20261022_102731.

Agregado R07: `preparar_agregado.R <insumos.rds> <bases_nuevas.rds>` construye features/target desde canónicos; `predecir_agregado.R <bases_o_muestra.rds> <bundle.rds> <salida_nueva.rds>` produce las series fuera del período de entrenamiento. `entrenar_agregado.R <bases.rds> <directorio_nuevo>` genera el compuesto candidato con OOF A0 y selección/refit P3. [Requisitos y corrida completa R07](../cerebro_rf/agregado_r07.md). Inferencia fija, pruebas pequeñas y corrida completa R07 aprobadas; candidato no promovido.

