# Prueba registro inicial, lectura y rechazo de reemplazo del modelo ZL.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/registro_modelo_zl.R"))
source(file.path(root, "R/registro/modelo_activo.R"))

temporary <- tempfile("registro_modelo_zl_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
bundle_path <- file.path(temporary, "bundle.rds")
features <- c("feature_a", "feature_b")
bundle <- list(model_id = "zl_problema",
  model_version = "xgboost_operativo_segmento_random_dia",
  version_cluster = "v1", scenario = "random_dia_estratificado_mes",
  feature_set_zl = "operativo_segmento", features_numericas = features,
  features_categoricas = character(),
  random_dia_estratificado_mes = list(fit = list(fixture = TRUE),
    prep = list(medianas = stats::setNames(c(0, 0), features),
      niveles = list())))
saveRDS(bundle, bundle_path)

canonical_version <- "xgboost_operativo_segmento_random_dia_estratificado_mes"
result <- rf_register_initial_zl_model(store, bundle_path,
  canonical_version, "fixture_sintetico", file.path(temporary, "cache"),
  activated_at = "2026-12-04T12:00:00-03:00")
active <- rf_read_active_zl_model(store, file.path(temporary, "readback"))
stopifnot(identical(result$status, "activado"),
  identical(active$descriptor$model_version, canonical_version),
  identical(active$descriptor$cluster_version, "v1"),
  identical(active$bundle$features_numericas, features),
  file.exists(file.path(store$root, "modelos/zona_limpia/current.json")))
stopifnot(inherits(try(rf_register_initial_zl_model(store, bundle_path,
  canonical_version, "fixture_2", file.path(temporary, "cache")),
  silent = TRUE), "try-error"))
bad <- bundle
bad$feature_set_zl <- "otro"
stopifnot(inherits(try(rf_initial_zl_bundle_contract(bad), silent = TRUE),
  "try-error"))
cat("REGISTRO_MODELO_ZL_OK\n")
