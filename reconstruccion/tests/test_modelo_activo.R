all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "", grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))

hash <- paste(rep("a", 64L), collapse = "")
pointer <- list(
  contract_version = "rf_active_model_pointer_v1",
  model_id = "com_reclamo",
  descriptor_key = "modelos/com/versions/com_d2_v1/descriptor.json",
  descriptor_sha256 = hash
)
descriptor <- list(
  contract_version = "rf_model_v1",
  model_id = "com_reclamo",
  model_version = "com_d2_v1",
  adapter = "com_logistico",
  target = "reclamo_com",
  unit = "cluster_dia",
  cluster_version = "v2026_05_25",
  features = c("n_reclamos_ultimos_7_dias", "dias_desde_ultimo_reclamo"),
  preprocessing_id = "logistico_reducido_d2",
  training_reference = "r03_bundle_reducido_validado",
  availability = list(
    timezone = "America/Montevideo",
    com_lag_days = 2,
    levante_cutoff = "01:00:00"
  ),
  bundle_key = "modelos/com/versions/com_d2_v1/bundle.rds",
  bundle_sha256 = paste(rep("b", 64L), collapse = ""),
  status = "activo",
  activated_at = "2026-12-02T12:00:00-03:00"
)

stopifnot(identical(rf_active_com_model(pointer, descriptor, hash), descriptor))

bad <- pointer
bad$descriptor_sha256 <- paste(rep("c", 64L), collapse = "")
stopifnot(inherits(try(rf_active_com_model(bad, descriptor, hash), silent = TRUE), "try-error"))
bad <- descriptor
bad$status <- "candidato"
stopifnot(inherits(try(rf_active_com_model(pointer, bad, hash), silent = TRUE), "try-error"))
bad <- descriptor
bad$availability$com_lag_days <- 1
stopifnot(inherits(try(rf_active_com_model(pointer, bad, hash), silent = TRUE), "try-error"))
bad <- descriptor
bad$bundle_key <- "../bundle.rds"
stopifnot(inherits(try(rf_active_com_model(pointer, bad, hash), silent = TRUE), "try-error"))
bad <- descriptor
bad$bundle_sha256 <- "sin_hash"
stopifnot(inherits(try(rf_active_com_model(pointer, bad, hash), silent = TRUE), "try-error"))

cat("MODELO_COM_ACTIVO_CONTRATO_OK\n")
