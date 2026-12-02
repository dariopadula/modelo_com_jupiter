all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "", grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/almacen.R"))
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/operacion/estado_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))

temporary <- tempfile("almacen_scoring_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
cache <- file.path(temporary, "cache")
dir.create(cache)

days <- as.Date("2026-01-01") + 0:2
features <- data.table::CJ(cluster_id = c("A", "B"), dia = days)
features[, `:=`(n_reclamos = 0L, tuvo_reclamo = FALSE,
  n_contenedores_activos = 1L, version_cluster = "v1")]
model <- list(contract_version = "rf_model_v1", model_id = "com_reclamo",
  model_version = "com_v1", adapter = "com_logistico", target = "reclamo_com",
  unit = "cluster_dia", cluster_version = "v1", features = "feature_a",
  preprocessing_id = "prep_v1", training_reference = "fixture",
  availability = list(timezone = "America/Montevideo", com_lag_days = 2,
    levante_cutoff = "01:00:00"))
snapshot <- rf_initialize_com_scoring_state(features, days[[3L]], days[[1L]],
  "procesado_v1", model)
activated <- rf_write_com_scoring_snapshot(store, snapshot, cache)
stopifnot(identical(activated$pointer$version_id, activated$manifest$version_id),
  file.exists(file.path(store$root, "scoring/com/current.json")))

readback <- rf_read_com_scoring_snapshot(store, activated,
  file.path(temporary, "cache_read"))
state_comparison <- all.equal(as.data.frame(readback$state),
  as.data.frame(snapshot$state), check.attributes = FALSE)
stopifnot(
  isTRUE(state_comparison),
  identical(names(readback$predictions), names(snapshot$predictions)),
  identical(names(readback$controls), names(snapshot$controls)),
  !nrow(readback$predictions), !nrow(readback$controls)
)

# No se puede reemplazar un estado existente con otro bootstrap.
stopifnot(inherits(try(rf_write_com_scoring_snapshot(store, snapshot, cache),
  silent = TRUE), "try-error"))

# Alterar un objeto canonico invalida una lectura con cache nueva.
artifacts <- activated$manifest$artifacts
if (is.data.frame(artifacts)) {
  artifacts <- lapply(seq_len(nrow(artifacts)), function(i) as.list(artifacts[i, ]))
}
state_record <- Filter(function(x) x$table == "state", artifacts)[[1L]]
writeLines("alterado", file.path(store$root, state_record$object_key))
stopifnot(inherits(try(rf_read_com_scoring_snapshot(store, activated,
  file.path(temporary, "cache_tamper")), silent = TRUE), "try-error"))

cat("ALMACEN_SCORING_COM_OK\n")
