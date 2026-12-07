# Tarea actual

Tarea actual en proceso: [R10 - Autonomia y aceptacion](R10_autonomia_aceptacion.md).
El inventario quedo fijado y el almacen local ya tiene COM y Zona Limpia
activos. COM esta puntuado al 2026-10-08. Zona Limpia activo la version
`scoring_zl_20261008_47c149202931` para ese dia, con 7487 predicciones.

El modelo `a0_p3_compacto_r07` esta activo. Sus referencias de barrio,
segmento y feriados quedaron versionadas como
`aggregate_ref_v2026_05_25_ef21d13125ff`. El preflight para 2026-10-08 esta
listo; no se ejecuto aun la inferencia real.

R09 conserva pendiente la validacion real Impala/S3 en Cloudera. Ese pendiente
no modifica la identidad local de los modelos, pero debe completarse antes de
la aceptacion remota final de R10.

Siguiente componente: ejecutar el scoring A0/P3 para 2026-10-08 y verificar su
puntero. Despues corresponde componer los productos de la app y validar una
publicacion unica COM/ZL/agregado.
[Inventario acordado](../cerebro_rf/modelos_app_r10.md) | [Indice](index.md).
