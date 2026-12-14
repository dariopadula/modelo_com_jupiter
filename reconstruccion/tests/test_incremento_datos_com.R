# Prueba continuidad, ventanas y preservacion del historico en un incremento.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/ingesta/cargar_componentes.R"))
rf_load_com_components(root)
source(file.path(root, "tests/fixtures/datos_com.R"))

same_table <- function(x, y, keys) {
  x <- data.table::copy(data.table::as.data.table(x))
  y <- data.table::copy(data.table::as.data.table(y))
  data.table::setorderv(x, keys)
  data.table::setorderv(y, keys)
  identical(names(x), names(y)) &&
    all(vapply(names(x), function(col) identical(x[[col]], y[[col]]), logical(1L)))
}

# Las ventanas incrementales deben coincidir con una construccion continua.
days <- data.table::as.IDate(seq(as.Date("2026-01-01"), as.Date("2026-02-20"), by = "day"))
synthetic <- data.table::CJ(cluster_id = c("A", "B"), dia = days)
synthetic <- synthetic[!(cluster_id == "B" & as.integer(dia) %% 5L == 0L)]
synthetic[, `:=`(
  n_reclamos = as.integer((as.integer(dia) + match(cluster_id, c("A", "B"))) %% 7L == 0L),
  n_contenedores_activos = 1L
)]
synthetic[, tuvo_reclamo := n_reclamos > 0L]
split_day <- data.table::as.IDate("2026-02-04")
full_features <- construir_features_historicas_cluster_dia(synthetic,
  rezago_reclamos_dias = 2L)$features_cluster_dia
incremental_features <- construir_features_historicas_incrementales(
  synthetic[dia <= split_day], synthetic[dia > split_day],
  rezago_reclamos_dias = 2L)
if (!same_table(full_features[dia > split_day], incremental_features,
  c("dia", "cluster_id"))) {
  esperado <- data.table::copy(full_features[dia > split_day])
  obtenido <- data.table::copy(incremental_features)
  data.table::setorder(esperado, dia, cluster_id)
  data.table::setorder(obtenido, dia, cluster_id)
  print(names(esperado)[!vapply(names(esperado), function(col) {
    identical(esperado[[col]], obtenido[[col]])
  }, logical(1L))])
}
stopifnot(same_table(full_features[dia > split_day], incremental_features,
  c("dia", "cluster_id")))

# Un checkpoint serializado puede conservar Date sobre double, mientras que
# IDate usa integer. La continuidad depende del valor de fecha, no del tipo de
# almacenamiento interno.
state <- construir_estado_features_incrementales(
  synthetic[dia <= split_day], split_day)
state$processed_through <- structure(as.numeric(state$processed_through),
  class = "Date")
state$contexto_desde <- structure(as.numeric(state$contexto_desde),
  class = "Date")
incremental_from_state <- construir_features_historicas_incrementales(
  state$base_contexto, synthetic[dia > split_day],
  rezago_reclamos_dias = 2L, estado_previo = state)
stopifnot(same_table(full_features[dia > split_day], incremental_from_state,
  c("dia", "cluster_id")))

# El recorrido crudo dividido conserva exactamente la salida continua.
fixture <- rf_fixture_com()
reclamo_segundo_dia <- fixture$raw_com[1L, ]
reclamo_segundo_dia$id <- "E02"
reclamo_segundo_dia$fecha_de_reclamo <- "2026-01-02 00:45:00"
fixture$raw_com <- rbind(fixture$raw_com, reclamo_segundo_dia)
fixture$daily_cutoffs <- TRUE
fixture$pilot_prediction_day <- FALSE
fixture$from <- as.Date("2026-01-02")
full <- rf_process_raw_com(fixture)

initial <- fixture
initial$through <- as.Date("2026-01-02")
previous <- rf_process_raw_com(initial)
increment <- fixture
increment$from <- as.Date("2026-01-03")
result <- rf_process_raw_com_incremental(previous, increment)
repeat_result <- rf_process_raw_com_incremental(previous, increment)

stopifnot(
  same_table(full$assignments, result$assignments, c("dia", "id")),
  same_table(full$base, result$base, c("dia", "cluster_id")),
  same_table(full$features, result$features, c("dia", "cluster_id")),
  same_table(previous$assignments,
    result$assignments[dia <= previous$processed_through], c("dia", "id")),
  same_table(previous$base,
    result$base[dia <= previous$processed_through], c("dia", "cluster_id")),
  same_table(previous$features,
    result$features[dia <= previous$processed_through], c("dia", "cluster_id")),
  identical(result, repeat_result),
  identical(result$previous_processed_through, as.Date("2026-01-02")),
  identical(result$incremental_from, as.Date("2026-01-03")),
  inherits(try(rf_process_raw_com_incremental(previous,
    within(increment, from <- as.Date("2026-01-04"))), silent = TRUE), "try-error")
)

cat("T2_INCREMENTO_DATOS_OK: continuo, reanudado e idempotente\n")
