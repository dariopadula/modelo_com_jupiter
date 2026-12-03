# Gestión de modelos

Estado: R02 valida descriptores y compatibilidad mínima. El lector operativo
verifica descriptor y bundle por SHA-256. El registro inicial COM está
implementado, pero la selección y activación del bundle real siguen pendientes
de confirmación. Véanse [base R02](../base_r02.md) y
[preparación del scoring COM](../preparacion_scoring_com.md).

Identificar bundles compatibles y su procedencia.

## Entrada y salida

Modelo, receta y metadatos; salida: versión explícita validada para inferencia.

## Contrato y límites

No elegir archivo más reciente implícitamente; A0/P3 es un compuesto y requiere ambos artefactos compatibles.

`registrar_modelo_com_inicial.R` solo puede crear el primer puntero COM. Publica
objetos inmutables y activa al final; rechaza reemplazar un modelo existente.
Las promociones posteriores requieren otro flujo explícito con recuperación y
no deben simularse mediante este comando.

## Fuentes para migrar

- [scripts/construir_app_modelos_largo_historico.R](../../../scripts/construir_app_modelos_largo_historico.R)
- [scripts/probar_xgboost_correccion_estructural_com.R](../../../scripts/probar_xgboost_correccion_estructural_com.R)
- [scripts/comparar_poda_xgboost_com.R](../../../scripts/comparar_poda_xgboost_com.R)

Tareas: R01, R02, R03, R06, R07. Ver [índice](../../tareas/index.md). Evidencia de migración y equivalencia: pendiente; registrar en la ficha correspondiente.

[Volver al cerebro](../index.md)

