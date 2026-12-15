all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "", grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/operacion/estado_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))

days <- as.Date("2026-01-01") + 0:2
features <- data.table::CJ(cluster_id = c("A", "B"), dia = days)
features[, `:=`(
  n_reclamos = as.integer(cluster_id == "A" & dia == days[[1L]]),
  tuvo_reclamo = cluster_id == "A" & dia == days[[1L]],
  n_contenedores_activos = 1L,
  version_cluster = "v1"
)]
model <- list(
  contract_version = "rf_model_v1", model_id = "com_reclamo",
  model_version = "com_v1", adapter = "com_logistico", target = "reclamo_com",
  unit = "cluster_dia", cluster_version = "v1", features = "feature_a",
  preprocessing_id = "prep_v1", training_reference = "fixture",
  availability = list(timezone = "America/Montevideo", com_lag_days = 2,
    levante_cutoff = "01:00:00")
)
snapshot <- rf_initialize_com_scoring_state(features, days[[3L]], days[[1L]],
  "procesado_v1", model)
stopifnot(rf_validate_com_scoring_snapshot(snapshot), nrow(snapshot$state) == 2L,
  snapshot$state_day == days[[3L]], snapshot$state_closed_through == days[[1L]],
  !nrow(snapshot$predictions), !nrow(snapshot$controls))

# Date puede conservar integer o double segun Arrow/plataforma; el contrato
# compara el dia, no el tipo de almacenamiento interno.
mixed_dates <- snapshot
mixed_dates$state_day <- structure(as.numeric(snapshot$state_day), class = "Date")
mixed_dates$state_closed_through <- structure(
  as.numeric(snapshot$state_closed_through), class = "Date")
mixed_dates$state$fecha_estado <- structure(
  as.integer(snapshot$state$fecha_estado), class = "Date")
mixed_dates$state$fecha_reclamos_cerrada_hasta <- structure(
  as.integer(snapshot$state$fecha_reclamos_cerrada_hasta), class = "Date")
stopifnot(rf_validate_com_scoring_snapshot(mixed_dates))

stopifnot(inherits(try(rf_initialize_com_scoring_state(features, days[[3L]],
  days[[1L]] - 1L, "procesado_v1", model), silent = TRUE), "try-error"))
bad <- snapshot
bad$state$version_cluster[[1L]] <- "otra"
stopifnot(inherits(try(rf_validate_com_scoring_snapshot(bad), silent = TRUE), "try-error"))

artifact <- function(table, rows) {
  hash_letter <- c(state = "a", predictions = "b", controls = "c")[[table]]
  list(table = table,
    object_key = paste0("scoring/com/objects/", table, ".parquet"),
    sha256 = paste(rep(hash_letter, 64L), collapse = ""),
    row_count = rows, format = "parquet")
}
manifest <- list(
  contract_version = "scoring_com_store_v1", status = "ready",
  version_id = "scoring_v1", previous_version_id = NULL,
  processed_version_id = "procesado_v1", model_id = "com_reclamo",
  model_version = "com_v1", cluster_version = "v1",
  state_day = "2026-01-03", state_closed_through = "2026-01-01",
  artifacts = list(artifact("state", 2L), artifact("predictions", 0L),
    artifact("controls", 0L))
)
stopifnot(rf_scoring_manifest_contract(manifest))
bad_manifest <- manifest
bad_manifest$artifacts <- bad_manifest$artifacts[-1L]
stopifnot(inherits(try(rf_scoring_manifest_contract(bad_manifest), silent = TRUE),
  "try-error"))

cat("ESTADO_SCORING_COM_OK\n")
