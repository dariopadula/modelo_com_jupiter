# Prueba que un bloque nuevo extienda una semilla sin recalcular sus dias.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/features/com_receta.R"))
source(file.path(root, "R/features/agregado_receta.R"))
source(file.path(root, "R/modelos/com_logistico.R"))
source(file.path(root, "R/publicacion/productos_app.R"))
source(file.path(root, "R/publicacion/historico_bloques.R"))

temporary <- tempfile("historico_bloques_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
master <- data.table::data.table(
  version_cluster = "v1", cluster_id = c("a", "b"),
  barrio = c("A", "B"), cod_barrio_ine = c("1", "2"),
  x = 1:2, y = 3:4
)
shape_path <- file.path(temporary, "barrios.gpkg")
writeBin(as.raw(1:10), shape_path)

# Una sola reconstruccion causal del bloque equivale a puntuar cada corte.
history_days <- seq(data.table::as.IDate("2025-11-01"),
  data.table::as.IDate("2025-12-10"), by = "day")
history <- data.table::CJ(cluster_id = c("a", "b"), dia = history_days)
history[, n_reclamos := as.integer((seq_len(.N) %% 9L) == 0L),
  by = cluster_id]
history[, `:=`(
  tuvo_reclamo = n_reclamos > 0L,
  n_contenedores_activos = 1L,
  version_cluster = "v1",
  dias_historia_observada_cluster = seq_len(.N)
), by = cluster_id]
model <- list(
  version_cluster = "v1", rezago_reclamos_dias = 2L,
  model_version = "com_v1", features_modelo = "n_reclamos_sum_7d",
  prep = list(n_reclamos_sum_7d = list(
    mediana = 0, media = 0, desvio = 1, agregar_na = FALSE
  )),
  coeficientes_prediccion = c(intercept = 0, n_reclamos_sum_7d = 0.2)
)
target_days <- tail(history_days, 3L)
block_scores <- rf_score_com_processed_block(history, model,
  min(target_days), max(target_days))
daily_scores <- data.table::rbindlist(lapply(target_days, function(day) {
  data.table::as.data.table(rf_score_com(
    history[dia <= day], model, as.Date(day), 2L
  ))
}))
data.table::setorder(block_scores, dia_objetivo, cluster_id)
data.table::setorder(daily_scores, dia_objetivo, cluster_id)
stopifnot(
  identical(block_scores$ranking_dia, daily_scores$ranking_dia),
  max(abs(block_scores$pred_prob - daily_scores$pred_prob)) < 1e-12
)

# La elegibilidad A0/P3 cuenta solo observaciones de los ultimos 130 dias.
anchor_days <- seq(data.table::as.IDate("2025-01-01"),
  data.table::as.IDate("2025-07-20"), by = "day")
anchor_features <- data.table::rbindlist(list(
  data.table::data.table(cluster_id = "a", dia = anchor_days),
  data.table::data.table(cluster_id = "b", dia = c(
    head(anchor_days, 20L), tail(anchor_days, 91L)
  ))
))
anchor_features[, `:=`(
  version_cluster = "v1",
  mean_tiempo_desde_ultimo_levante_pred = 2,
  mean_levante_periodo = 1,
  mean_ratio_tiempo_periodo_pred = 2
)]
anchor_geo <- data.table::data.table(
  version_cluster = "v1", cluster_id = c("a", "b"),
  barrio = c("A", "B"), segmento = c("1", "2")
)
anchor <- rf_historic_aggregate_anchor(anchor_features, anchor_geo,
  max(anchor_days), max(anchor_days))
stopifnot(identical(anchor$segmento, "1"))

# La ventana vectorizada reproduce el recorte diario aun con dias faltantes.
rolling_days <- data.table::as.IDate("2025-01-01") +
  c(0:75, 100:115, 140:205)
rolling_values <- seq_along(rolling_days) %% 5L
rolling_block <- rf_rolling_aggregate_context(
  rolling_values, rolling_days, 60L, context_days = 130L
)
rolling_daily <- vapply(seq_along(rolling_days), function(index) {
  keep <- rolling_days >= rolling_days[[index]] - 130L &
    rolling_days <= rolling_days[[index]]
  tail(rf_rolling_aggregate(rolling_values[keep], 60L), 1L)
}, numeric(1))
stopifnot(max(abs(rolling_block - rolling_daily)) < 1e-12)

make_scores <- function(days) {
  scores <- data.table::CJ(
    dia_objetivo = as.Date(days),
    modelo_id = c("com_reclamo", "zl_problema"),
    cluster_id = c("a", "b")
  )
  scores[, `:=`(
    version_modelo = data.table::fifelse(
      modelo_id == "com_reclamo", "com_v1", "zl_v1"
    ),
    version_cluster = "v1",
    pred_prob = data.table::fifelse(cluster_id == "a", 0.8, 0.2),
    ranking_dia = data.table::fifelse(cluster_id == "a", 1L, 2L),
    percentil_riesgo = data.table::fifelse(cluster_id == "a", 0.5, 1),
    estado_prediccion = "generada",
    estado_periodo_app = "validacion_actualizacion",
    estado_observacion = "pendiente_validacion",
    tuvo_reclamo_observado = NA_integer_,
    n_reclamos_observado = NA_integer_,
    hay_zl_visita_efectiva = NA_integer_,
    problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = NA_integer_,
    estado_observacion_zl = data.table::fifelse(
      modelo_id == "com_reclamo", "no_aplica", "pendiente"
    ),
    timestamp_ejecucion = as.POSIXct(
      "2026-01-01 12:00:00", tz = "America/Montevideo"
    ),
    n_contenedores_activos = 1L
  )]
  scores
}

make_series <- function(days) {
  barrio <- data.table::CJ(
    dia_objetivo = as.Date(days), barrio = c("A", "B")
  )
  barrio[, `:=`(
    escenario = "P3_compacto", split_modelo = "fuera_split",
    observado = NA_real_, predicho = 0.5, n_clusters = 1L,
    nivel_territorial = "barrio", territorio_id = barrio,
    territorio_nombre = barrio, clusters_estimados = 0.5,
    clusters_observados = NA_real_, clusters_evaluados = 1,
    estado_observacion = "pendiente_validacion"
  )]
  city <- unique(barrio[, .(dia_objetivo)])
  city[, `:=`(
    barrio = NA_character_, escenario = "P3_compacto",
    split_modelo = "fuera_split", observado = NA_real_, predicho = 1,
    n_clusters = 2L, nivel_territorial = "montevideo",
    territorio_id = "montevideo", territorio_nombre = "Montevideo",
    clusters_estimados = 1, clusters_observados = NA_real_,
    clusters_evaluados = 2, estado_observacion = "pendiente_validacion"
  )]
  data.table::rbindlist(list(barrio, city), use.names = TRUE, fill = TRUE)
}

seed_scores_path <- file.path(temporary, "seed_scores")
seed_day <- as.Date("2026-01-01")
arrow::write_dataset(make_scores(seed_day), seed_scores_path,
  format = "parquet", partitioning = c("dia_objetivo", "modelo_id"))
seed <- file.path(temporary, "seed")
seed_manifest <- rf_build_app_products(list(
  scores_path = seed_scores_path,
  series = make_series(seed_day), master = master, shape_path = shape_path,
  provenance = list(fixture = "seed"), label = "semilla"
), seed)

new_days <- as.Date(c("2026-01-02", "2026-01-03"))
new_scores_path <- file.path(temporary, "new_scores")
arrow::write_dataset(make_scores(new_days), new_scores_path,
  format = "parquet", partitioning = c("dia_objetivo", "modelo_id"))
output <- file.path(temporary, "extended")
result <- rf_extend_app_publication(
  seed, new_scores_path,
  make_series(new_days)[, dia_objetivo := data.table::as.IDate(dia_objetivo)],
  master, shape_path, output,
  provenance = list(fixture = "block"), label = "historico"
)

published <- arrow::open_dataset(
  file.path(output, "historico/detalle_cluster_dia"),
  partitioning = arrow::hive_partition(
    dia_objetivo = arrow::date32(), modelo_id = arrow::utf8()
  )
) |>
  dplyr::collect() |>
  data.table::as.data.table()
stopifnot(
  identical(result$status, "ready"),
  identical(result$dates, as.character(seq(seed_day, max(new_days), by = "day"))),
  result$detail_rows == seed_manifest$detail_rows + 8L,
  nrow(published) == 12L,
  nrow(published[dia_objetivo == seed_day]) == 4L
)
cat("HISTORICO_APP_BLOQUES_OK\n")
