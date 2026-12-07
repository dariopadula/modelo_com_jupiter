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

La publicacion local COM/ZL/agregado para 2026-10-08 ya fue construida,
publicada y validada visualmente. Se agrego el entrypoint operativo unico y la
referencia espacial que necesita para continuar derivados. El siguiente paso
es que el usuario ejecute una corrida local idempotente; despues corresponde la
aceptacion real en Cloudera con la entrega S3 y los prefijos definitivos.
[Inventario acordado](../cerebro_rf/modelos_app_r10.md) | [Indice](index.md).
