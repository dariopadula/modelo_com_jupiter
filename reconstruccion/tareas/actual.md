# Tarea actual

Tarea actual en proceso: [R10 - Autonomia y aceptacion](R10_autonomia_aceptacion.md).
El inventario quedo fijado y el almacen local ya tiene COM y Zona Limpia
activos. COM esta puntuado al 2026-10-08. Zona Limpia activo la version
`scoring_zl_20261008_47c149202931` para ese dia, con 7487 predicciones.

El modelo `a0_p3_compacto_r07` esta activo. Sus referencias de barrio,
segmento y feriados quedaron versionadas como
`aggregate_ref_v2026_05_25_ef21d13125ff`. El scoring agregado real activo
`scoring_aggregate_20261008_7d9ab253eb8d`, con 879 segmentos y 62 barrios. El
maestro y mapa de la app quedaron registrados como
`app_ref_v2026_05_25_5ad9106aa793`. El preflight de publicacion unificada paso.

R09 conserva pendiente la validacion real Impala/S3 en Cloudera. Ese pendiente
no modifica la identidad local de los modelos, pero debe completarse antes de
la aceptacion remota final de R10.

La corrida local idempotente del entrypoint completo paso al 2026-10-08. La
publicacion activa actual contiene solo ese dia. Se agrego el constructor
historico por bloques: reutiliza la semilla validada hasta 2026-05-24 y calcula
en un unico tramo 2026-05-25 a 2026-10-08. El siguiente paso es que el usuario
ejecute esa corrida larga. Despues corresponde abrir la app y confirmar la
cobertura continua antes de la aceptacion real en Cloudera.
[Inventario acordado](../cerebro_rf/modelos_app_r10.md) | [Indice](index.md).
