# Preparacion del scoring COM

Estado: herramientas preparadas; inicializacion real pendiente de seleccion y
confirmacion del usuario.

## Auditoria 2026-12-02

El almacen local mas avanzado esta en
`runtime/bootstrap_local_20261127_111942/procesado`. Contiene crudos
versionados y una entrega archivada, pero no contiene todavia
`derivados/current.json` ni `modelos/com/current.json`.

La entrega archivada declara COM cerrado hasta `2026-08-31` y levantes
disponibles hasta `2026-09-15 06:59:57 -03:00`. Por cierre COM, el dia de
bootstrap no puede ser posterior a `2026-09-02`; los derivados seleccionados
pueden imponer un limite anterior.

No se encontro un directorio Parquet completo listo para importar. Los
directorios `runtime/piloto_oct08_parquet` y
`runtime/piloto_oct08_validado` contienen archivos `derivados.rds`, no el
contrato `manifest.json` + `checkpoint.rds` + tablas Parquet. La cache de
derivados conserva objetos aislados, pero no debe usarse como fuente porque no
preserva el inventario tabla/mes.

Hay dos bundles visibles:

- `runtime/r03_com/modelo_com.rds`: piloto pequeno usado en la reconstruccion;
- `../../data/processed/modelos/logistico_cluster_dia_reducido_reclamos_d2/modelo_logistico_reducido.rds`:
  bundle completo registrado en la referencia R01, de aproximadamente 439 MB.

Ninguno fue activado. Elegir el bundle es una decision explicita; el inventario
no autoriza promover automaticamente el archivo mas grande.

## Secuencia preparada

Ejecutar desde la raiz del repositorio. Las asignaciones con texto
`REEMPLAZAR_...` deben completarse antes de ejecutar cada comando.

```powershell
$rscript = "C:\Program Files\R\R-4.5.1\bin\Rscript.exe"
$almacenScoring = "C:\DARIO\Git\modelo_com_jupiter\reconstruccion\runtime\bootstrap_local_20261127_111942\procesado"
$derivadosRds = "REEMPLAZAR_RUTA_DERIVADOS_RDS_CONFIRMADA"
$parquetNuevo = "REEMPLAZAR_RUTA_NUEVA_PARA_PARQUET"
$bundleCom = "REEMPLAZAR_RUTA_BUNDLE_COM_CONFIRMADO"
$versionModelo = "REEMPLAZAR_VERSION_MODELO"
$referenciaEntrenamiento = "REEMPLAZAR_REFERENCIA_ENTRENAMIENTO"
```

Convertir derivados heredados a un directorio nuevo. Este paso lee el RDS
completo y no debe ejecutarse sin confirmar fuente, destino, tiempo y espacio:

```powershell
& $rscript --vanilla .\reconstruccion\scripts\convertir_derivados_parquet.R `
  $derivadosRds $parquetNuevo
```

Importar el Parquet validado al mismo almacen que ya contiene los crudos. Este
paso escribe objetos y activa `derivados/current.json` al final:

```powershell
& $rscript --vanilla .\reconstruccion\scripts\inicializar_derivados_versionados.R `
  $parquetNuevo $almacenScoring
```

Registrar el primer modelo COM. Este paso lee y calcula SHA-256 del bundle,
escribe bundle/descriptor inmutables y activa `modelos/com/current.json` al
final. Se rechaza si ya existe un modelo activo:

```powershell
& $rscript --vanilla .\reconstruccion\scripts\registrar_modelo_com_inicial.R `
  $bundleCom $almacenScoring $versionModelo $referenciaEntrenamiento
```

Solo despues de confirmar ambos punteros se elige un dia compatible y se
ejecuta el preflight. El bootstrap sigue siendo una accion separada del
usuario.

## Controles antes de autorizar

- confirmar cual `derivados.rds` representa la fuente aceptada;
- confirmar que el destino Parquet sea nuevo y tenga espacio suficiente;
- confirmar bundle, version del modelo y referencia de entrenamiento;
- verificar que la version espacial del bundle coincida con los derivados;
- elegir `bootstrap_day` no posterior al minimo entre derivados disponibles y
  `2026-09-02`;
- no reutilizar la cache de Parquet como inventario canonico;
- no ejecutar bootstrap si el preflight no devuelve `READY`.
