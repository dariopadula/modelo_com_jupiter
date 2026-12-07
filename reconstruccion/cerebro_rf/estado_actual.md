# Estado actual

## Retomar despues del 26 de noviembre de 2026

La tarea 1 de la auditoria quedo cerrada. La corrida nueva del 13 y 14 de
septiembre genero 15.003 filas y dio `R10_COTEJO_REAL_OK`: asignaciones, base y
features identicas a la referencia. El contexto de 90 dias mas estado previo
redujo 3.766.042 filas a 611.445 y la suma medida de etapas fue 789,43 s. La
[guia de regeneracion](comandos_regeneracion.md) usa ahora un comparador R
estable.

Las tareas 2A, 2B y 2C quedaron cerradas en alcance local/S3 simulado. 2A fijo la
cobertura explicita y el archivo inmutable bajo `archivo/<delivery_id>/`. 2B
agrego staging, particiones canonicas direccionadas por contenido, inventarios
versionados y activacion final mediante `crudos/current.json`. Preserva filas
fuera del intervalo `month_to_date`, meses no afectados y la version anterior
si una corrida falla antes de activar. Pasaron `T2_ARCHIVO_CRUDOS_OK`,
`T2_RECONCILIACION_CRUDOS_OK` y la regresion R09. Las pruebas usaron almacenes
temporales. 2C incorporo los originales al almacen local y cotejo 42
particiones: `T2_BOOTSTRAP_LOCAL_OK`, 2.116.835 filas COM y 3.766.042 levantes.

La preparacion historica ya no reconstruye una tabla por dia. Usa cambios por
`fecha_fact` y joins temporales para resolver todos los cortes de la 01:00. Paso
R04 y el cotejo real del 13-14/09 dio `R10_COTEJO_REAL_OK` exacto en
asignaciones, base y features. La carga completa termino en 43 min 42 s y dio
`HISTORICO_VALIDO_OK`: 689.923 asignaciones, 4.811.463 filas de base/features,
9.168 clusters y 621 dias continuos hasta el 14/09/2026. La actualizacion de
octubre ya tiene un ejecutable local que continua el historico sin recalcular
el prefijo. Paso `T2_INCREMENTO_DATOS_OK` contra un calculo continuo, incluida
la preservacion de asignaciones, base y features, repeticion y rechazo de un
rango discontinuo. La corrida real 15/09-08/10 queda a cargo del usuario;
checkpoint, scoring y publicacion siguen pendientes.

La salida hasta el 08/10 se convirtio en 2 min 25 s a
`data/procesado/parquet_octubre_20261130_174221`: assignments, base y features
particionadas por mes, manifiesto y checkpoint pequeno. El actualizador acepta
ahora un almacen versionado con puntero `derivados/current.json`. Cada
incremento crea objetos inmutables solo para los meses afectados, conserva en
el manifiesto las referencias a los meses restantes y activa al final. Pasaron
`DERIVADOS_PARQUET_OK` y `DERIVADOS_VERSIONADOS_OK`; el segundo verifico que un
mes no afectado conserva exactamente su `object_key`. La carpeta real de
octubre aun no se importo al almacen versionado; no se ejecuto otra corrida
real ni se publico.

El proyecto nuevo de Cloudera ya tiene el commit inicial `9e23020`. Pasaron el arranque de R y una escritura y lectura de un objeto pequeño en S3. La validación integral de R09 sigue pendiente. Los cambios posteriores al commit están en la copia local. Las notas del 22 de octubre que siguen son un registro histórico.

La primera etapa de limpieza para Cloudera definio
`config/despliegue_cloudera.json`: codigo operativo incluido y carpetas de
pruebas, migracion, documentacion, runtime y datos excluidas del despliegue sin
borrarlas. `scripts/validar_entorno_cloudera.R` valida rutas personales,
configuracion, paquetes y cliente CML sin conectar ni publicar. Paso
`CLOUDERA_CODIGO_OK` para 55 archivos; tambien pasaron R02 y R09 local/S3
simulado. El ejemplo DCF incorpora los cuatro prefijos confirmados y la
configuracion exige ambos prefijos de salida cuando S3 esta activo.

Fecha: 22 de octubre de 2026.

## Confirmado al cierre de R05

R00 y R01 están finalizadas. R01 congeló una referencia local con cuatro modelos inspeccionados, 19 hashes y muestras pequeñas. No se copiaron modelos ni se implementaron pipeline o app. Véase [referencia local](referencia_local_r01.md).

R02 finalizada: configuración independiente, contratos mínimos y arranque con R base. Pasaron 26 comprobaciones y el arranque de una copia mínima sin importar código anterior. Véase [evidencia R02](base_r02.md).

R03 finalizada: bundle COM de inferencia propio, receta migrada y app de muestra con mapa/lista/scores. Para 50 clusters del 31/03/2026 hay error de score cero y ranking idéntico. Pruebas automáticas aprobadas y revisión visual general del usuario confirmada tras abrir la app local. Véase [evidencia R03](recorrido_com_r03.md).

Ordenamiento acordado aplicado: scripts/ contiene ejecución (predecir_com.R y run_app.R), tests/ las verificaciones y herramientas_migracion/ las inspecciones/importaciones. Código normalizado con dos espacios y descripción de funciones. Ver [convenciones](convenciones_codigo.md). No es todavía un pipeline completo.

R04 finalizada: nueve funciones migradas de preparación/asignación/base/historia y un ejecutable preparar_datos_com.R. Bloque real con 22.013 filas y 57 variables equivalentes; inferencia consume esas features propias y conserva los 50 scores. Pasaron 16 casos de reglas y regresiones R02/R03. Nuevos levantes con corte 01:00 Montevideo, corregido por aprobación explícita; historia preparada no recalculada. Ver [evidencia R04](datos_com_r04.md).

R05 finalizada en alcance local: motor de scoring por días pendientes, estado COM, controles de frescura y observados posteriores. Tres días de bloque equivalen a tres llamadas sucesivas; repetición conserva scores; cierre insuficiente bloquea sin avanzar; cierre posterior completa observados sin cambiar scores. Pasaron pruebas R02-R05. El test usa marcas sinteticas; snapshot real sigue sin cierre declarado y la compatibilidad del corte 01:00 con el bundle legado no está comprobada. Ver [evidencia R05](operacion_com_r05.md).

## R06 finalizada

El 22/10 se acordó aceptar la migración comparando código original y reconstruido con el mismo modelo e insumos actuales. Esa prueba ZL pasó: ocho filas, 36 variables, scores con diferencia cero, rankings y flags top iguales. El usuario ejecutó los entrenamientos completos COM/ZL (21,15 y 8,61 s); se revisaron claves, splits y métricas. El AUC COM desbordaba enteros: se corrigió y recalculó sobre predicciones existentes sin reentrenar. AUC de test COM 0,7547719 y ZL 0,6298416. Consultar los CSV `metricas_corregidas.csv` de la corrida `20261022_102731`; los artefactos originales se preservaron. Los tres desvíos contra la publicación histórica siguen como procedencia pendiente para R10. Véanse [ficha R06](../tareas/R06_zona_limpia_entrenamiento.md) y [entrenamiento](entrenamiento_r06.md).

## Decisión de diseño acordada

Las piezas se desarrollarán y validarán una por una. Al completar R10, una corrida operativa coordinará actualización de datos, features, scoring, productos, validación y publicación para la app. El reentrenamiento será separado y ocasional: permitirá evaluar degradación con datos nuevos, comparar un candidato con el modelo activo y volver atrás usando versiones anteriores identificables. No se fijaron todavía frecuencia, umbrales ni política de retención. Véase [decisiones vigentes](decisiones.md).

## R07 finalizada

Receta canónica de A0/P3, adaptador de predicción, OOF mensual y selección/refit implementados. Los targets se construyen desde COM, sin consultar la app. La muestra fija del 24/05/2026 reproduce 924 segmentos y 62 barrios: diferencia total frente al CSV de 3,41e-13. Las features propias coinciden con bloques originales en 2.508 filas de fixture. Pasaron pruebas D-2, exposición, territorios, puente canónico sin app y entrenamiento pequeño de nueve folds OOF. La corrida completa del usuario 20261022_111500 fue revisada: 469.817 filas A0, 380.815 filas P3, nueve folds OOF temporalmente correctos y 44 iteraciones P3; duración 264,97 s. Claves, probabilidades y sumas barrio/Montevideo verificadas. Candidato no promovido. Véanse [evidencia y comandos R07](agregado_r07.md).

## R08 finalizada

Se migraron los modulos operativos e historicos y el constructor de productos locales. La publicacion piloto `runtime/r08_app/publicacion_piloto` esta lista para dos fechas del snapshot vigente (31/03 y 24/05/2026; 31.694 filas), con scores importados, no recalculados, y candidatos sin promover. El arranque se corrigio y `tests/test_app_r08.R` paso, incluyendo ida y vuelta de productos, servidor operativo, evolucion, evaluaciones COM/ZL, render de UI en entorno aislado y cargador de Shiny. Shiny informa que escucha en el puerto 3843. Revision visual del piloto aprobada. Intermitencia de validacion resuelta: indice heredado de Arrow, con regresion y 60 lecturas aprobadas. Snapshot completo construido y manifiesto ready verificado (509 dias, 7.902.058 filas); revision visual de la publicacion completa aprobada por el usuario; el comando aislado esta en [productos e interfaz R08](productos_app_r08.md). La verificacion HTTP desde el proceso de herramientas fue bloqueada por permisos de socket. No iniciar R09 hasta cerrar R08 y recibir instruccion.

## R09 en proceso

Acceso por propietario, entregas fuentes_v2 con cierre explicito, extractor mensual Impala y publicacion versionada recuperable implementados. La app fija una version y descarga detalle por fecha/modelo; fechas cerradas iguales en local y S3. Pasaron matriz local/S3 simulada, fallos/recuperacion, integridad, caché y HTTP de app versionada; regresion R08 y 26 comprobaciones R02 aprobadas. El usuario confirmo que aun no hay ubicaciones ni acceso remoto: Impala/S3 reales y app remota siguen pendientes obligatorios. No se ejecutaron conexiones ni se inicio R10. [Evidencia y comandos R09](acceso_publicacion_r09.md).

## Próximo paso

R10 está en proceso. COM quedó coherente y puntuado al 08/10/2026. Zona Limpia
quedó registrada con sus referencias y el usuario activó
`scoring_zl_20261008_47c149202931`, con 7.487 predicciones. A0/P3 activó
`scoring_aggregate_20261008_7d9ab253eb8d`, con 879 segmentos y 62 barrios. La
publicacion local fue construida, activada y revisada visualmente. El entrypoint
`scripts/ejecutar_pipeline_operativo.R` ya coordina entrega, crudos, derivados,
los tres scorings y publicacion mediante configuracion local/S3. La referencia
espacial activa es `pipeline_ref_v2026_05_25_d1cd58d0ec96`. Falta que el
usuario ejecute `reconstruir_historico_app.R`: reutiliza la publicacion R08
hasta 2026-05-24 y calcula en bloque el tramo hasta 2026-10-08. Despues debe
abrir la app y confirmar continuidad antes de la aceptacion real en Cloudera.
R09 conserva aparte la aceptacion Impala/S3 real.

## No verificado

La equivalencia numérica COM se comprobó únicamente en el bloque de marzo. En mayo los siete campos resumidos coinciden, pero sigue la diferencia de score (máximo 0,00873078); falta el vector completo para atribuir causa. No ampliar equivalencia ni corregir scores históricos por inferencia. Nuevas fuentes con corte local requieren evaluación del efecto antes de operación. Persisten tres diferencias ZL frente a la publicación histórica, aunque con insumos iguales su implementación coincide. A0/P3 pasa en muestra fija, fixtures y corrida completa; su candidato no se promovió. No se probó Cloudera ni cobertura espacial integral. Cierre contractual del snapshot desconocido: no habilita scoring diario.

## Convivencia con la versión original

El backlog T034-T040 permanece en el [plan original](../../tareas/PLAN_pipeline_local_s3.md): T034 finalizada y T035-T040 pendientes. No se copia aquí ni se considera completado por avances R. Consultarlo solo cuando una tarea R necesite una capacidad concreta; registrar entonces procedencia y evidencia en esa ficha. No ejecutar una tarea T sin indicación explícita. Los otros pendientes originales siguen en [TAREAS.md](../../TAREAS.md).

Al retomar: R09, con validacion local aprobada y comprobacion remota diferida por el usuario porque los datos de ingesta aun no estan subidos. Configuracion reunida en [`.Renviron.example`](../.Renviron.example) y lectura real comprobada con readRenviron/rf_config (R09_ENV_EXAMPLE_OK). --vanilla omite .Renviron. R10 no iniciado: cualquier cambio de alcance/secuencia requiere indicacion del usuario. Preservar los limites R04-R06 y la politica de tests rapidos/corridas largas por el usuario.

## Cierre de sesion 22/10/2026

Mini auditoria de wiki realizada segun AGENTS: revisados estado y terminos de pendientes; corregidas referencias obsoletas a R02 y validaciones R08. Backlog original T034-T040 conservado aparte. No repetir entrenamientos ni construir otra vez el historico: publicacion completa en `runtime/r08_app_completa_20261022_150057/publicacion`; piloto versionado R09 en `runtime/r09_piloto_20261022_153807/almacen`. Para retomar leer este estado, tareas/actual.md y la ficha R09. Pendiente remoto detallado en [R09](acceso_publicacion_r09.md). No hubo nuevas corridas funcionales en el cierre; solo comprobaciones documentales. Git sigue ignorando reconstruccion/; inclusion pendiente, no se modifico .gitignore ni se hicieron commits.

## Cierre de sesión 04/12/2026

Mini auditoría de wiki realizada según AGENTS. Se corrigió el puntero de tarea
actual y se registraron las salidas COM/ZL efectivamente activas. No se ejecutó
el registro real A0/P3 ni se inició su scoring. Al retomar, leer
`tareas/actual.md`, R10 y `cerebro_rf/modelos_app_r10.md`; no reconstruir el
histórico ni reentrenar modelos. Las corridas largas y la aceptación remota
siguen a cargo del usuario.

## Límites

Se migraron procesamiento e inferencia en alcances acotados y se validaron los entrenamientos COM/ZL completos ejecutados por el usuario. Los candidatos no se promovieron ni se modificó el sistema original. Esto no demuestra autonomía del pipeline completo ni conexiones reales; esas pruebas siguen pendientes en sus tareas. Se debe resolver el versionado de reconstruccion/ antes de depender de su persistencia en Git.




