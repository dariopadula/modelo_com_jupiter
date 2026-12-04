# Prueba la publicacion versionada del scoring ZL con predicciones sinteticas.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))

temporary <- tempfile("scoring_zl_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)

store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)

plan <- list(
  day = as.Date("2026-10-08"),
  processed = list(manifest = list(version_id = "procesado_fixture")),
  model = list(descriptor = list(
    model_version = "xgboost_operativo_segmento_random_dia_estratificado_mes",
    cluster_version = "v1"
  )),
  references = list(manifest = list(reference_version = "referencias_fixture"))
)
predictions <- data.table::data.table(
  cluster_id = c("a", "b"),
  dia_objetivo = as.Date("2026-10-08"),
  modelo_id = "zl_problema",
  version_modelo = plan$model$descriptor$model_version,
  version_cluster = "v1",
  pred_prob = c(0.8, 0.2),
  ranking_dia = 1:2,
  percentil_riesgo = c(0.5, 1)
)

active <- rf_write_zl_scoring(
  store,
  predictions,
  plan,
  file.path(temporary, "cache")
)
pointer <- rf_store_json(store, "scoring/zona_limpia/current.json")
prediction_record <- active$manifest$predictions
prediction_path <- file.path(store$root, prediction_record$object_key)
persisted <- data.table::as.data.table(arrow::read_parquet(prediction_path))

stopifnot(
  identical(pointer$version_id, active$manifest$version_id),
  identical(active$manifest$state_day, "2026-10-08"),
  identical(active$manifest$processed_version_id, "procesado_fixture"),
  identical(active$manifest$reference_version, "referencias_fixture"),
  prediction_record$row_count == 2L,
  nrow(persisted) == 2L,
  identical(as.character(persisted$cluster_id), c("a", "b"))
)

cat("SCORING_ZL_VERSIONADO_OK\n")
