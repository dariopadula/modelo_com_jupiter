all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "",
  grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_modelo_com.R"))

temporary <- tempfile("registro_modelo_com_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
cache <- file.path(temporary, "cache")
bundle_path <- file.path(temporary, "bundle.rds")

bundle <- list(
  version_cluster = "v1",
  rezago_reclamos_dias = 2L,
  features_modelo = c("feature_a", "feature_b"),
  prep = list(
    feature_a = list(mediana = 0, media = 0, desvio = 1,
      agregar_na = FALSE),
    feature_b = list(mediana = 0, media = 0, desvio = 1,
      agregar_na = FALSE)
  ),
  coeficientes_prediccion = c(intercept = 0, feature_a = 1,
    feature_b = -1)
)
saveRDS(bundle, bundle_path)
stopifnot(grepl(
  "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}-03:00$",
  rf_activation_timestamp(as.POSIXct("2026-12-02 12:00:00",
    tz = "America/Montevideo"))
))

result <- rf_register_initial_com_model(
  store = store,
  bundle_path = bundle_path,
  model_version = "com_v1",
  training_reference = "fixture_sintetico",
  cache = cache,
  activated_at = "2026-12-02T12:00:00-03:00"
)
active <- rf_read_active_com_model(store, file.path(temporary, "readback"))
stopifnot(
  identical(result$status, "activado"),
  identical(active$descriptor$model_version, "com_v1"),
  identical(active$descriptor$cluster_version, "v1"),
  identical(active$bundle$features_modelo, bundle$features_modelo),
  file.exists(file.path(store$root, "modelos/com/current.json"))
)

# La herramienta inicial no reemplaza un modelo ya activado.
stopifnot(inherits(try(rf_register_initial_com_model(
  store, bundle_path, "com_v2", "fixture_2", cache
), silent = TRUE), "try-error"))

bad_bundle <- bundle
bad_bundle$rezago_reclamos_dias <- 1L
stopifnot(inherits(try(rf_initial_com_bundle_contract(bad_bundle),
  silent = TRUE), "try-error"))

cat("REGISTRO_MODELO_COM_OK\n")
