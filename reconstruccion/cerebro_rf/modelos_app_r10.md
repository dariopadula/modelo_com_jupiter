# Modelos activos de referencia para la app

Fecha de decisión: 2026-12-04.

## Regla de transición

La primera versión autónoma debe reproducir los modelos que consume hoy
`app_operativa_v2`. No se eligen candidatos nuevos ni se reentrena durante la
corrida operativa. El objetivo inmediato es comprobar el recorrido completo.

Un reentrenamiento posterior produce un candidato independiente. Cambiar el
modelo productivo requiere validación, aprobación explícita y activación de un
puntero versionado. La versión anterior debe quedar disponible para rollback.

## Inventario fijado

| Familia | Identidad para la app | Artefacto de referencia | Estado en el almacén nuevo |
|---|---|---|---|
| COM por clúster/día | `com_reclamo`; logístico reducido D-2 | `modelo_logistico_reducido.rds`, SHA-256 `9d0ba10347f21b999f7347c4e9556b2456815fef221167dce2c9dbf2fe20007d` | Activo como `com_logistico_reducido_d2_r01` |
| Zona Limpia | `zl_problema`; `operativo_segmento`; escenario `random_dia_estratificado_mes`; versión `xgboost_operativo_segmento_random_dia_estratificado_mes` | Fuente SHA-256 `09af41e1936795c90e581a0c12888d1d6894f6334d16f97bcd3bd1e86d315656`; bundle R06 SHA-256 `98178893e407c89556ff10a4faad5209266185adc08afb2fae4151c81a5228fd` | Activo y puntuado al 2026-10-08: `scoring_zl_20261008_47c149202931`, 7487 filas |
| Pronóstico agregado COM | A0 + corrector `P3_compacto` | A0 SHA-256 `01caa8cf931e21d96aaf06b3c68e7f6a586c8685d0b25057269f0127fce2dd78`; P3 SHA-256 `2e2b2c7bb28b68b39353b1c1018786030c52896ab68512dfd263235262230c1b`; bundle R07 SHA-256 `a84de59145ddd1c4d6ca4eb0be7d6bc99674753aeb8fc67004ddf2dd4b45fda1` | Modelo y referencias activos; preflight listo al 2026-10-08; inferencia real pendiente |

El bundle migrado R06 conserva el alias interno
`xgboost_operativo_segmento_random_dia`; la identidad publicada por la app y
usada en el descriptor activo es
`xgboost_operativo_segmento_random_dia_estratificado_mes`. No se modifica el
binario congelado: el descriptor explicita la identidad canónica.

Las tres familias usan la referencia territorial `v2026_05_25` en la
publicación. No se incorpora en esta transición el candidato ZL demográfico ni
los candidatos de la reevaluación T032.

## Contrato de consumo vigente

La app sigue siendo de solo lectura:

- detalle operativo e histórico por `cluster_id`, `dia_objetivo`, `modelo_id`
  y `version_modelo` para `com_reclamo` y `zl_problema`;
- serie agregada `P3_compacto` por día para Montevideo y barrios;
- maestro territorial y shape como referencias versionadas compatibles;
- ausencia de visita ZL no equivale a ausencia de problema observado.

La referencia local documenta COM/ZL desde 2025-01-01 hasta 2026-05-24 y la
serie agregada desde 2025-04-02 hasta 2026-05-24. Los datos de ejecución están
fuera de Git; la fecha exacta de la publicación desplegada se verificará en
Cloudera antes de calcular faltantes.

## Separación entre operación y entrenamiento

La corrida operativa solamente:

1. lee el puntero de cada modelo activo;
2. genera scores o pronósticos pendientes;
3. construye y valida productos;
4. publica una versión coherente para la app.

El recorrido de entrenamiento queda separado. Produce un candidato sin cambiar
punteros. La promoción debe registrar versión, hashes, métricas, aprobación y
modelo anterior recuperable.

## Resultado del punto 1

Quedan cerradas la identidad de los tres modelos y la regla de reemplazo futuro.
Los siguientes trabajos son registrar y operar ZL, registrar y operar el
agregado, y luego componer la publicación única de la app.

Zona Limpia ya quedó registrada y puntuada en el almacén local. A0/P3 y sus
referencias también están activos, y su preflight pasó para el 08/10/2026. El
siguiente trabajo es ejecutar esa inferencia y luego componer la publicación
única consumida por la app.
