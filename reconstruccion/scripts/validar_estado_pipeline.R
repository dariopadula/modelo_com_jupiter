# Valida coherencia de punteros y manifiestos sin leer Parquet, RDS ni puntuar.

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
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1L) {
  stop("Uso: validar_estado_pipeline.R <almacen_local_o_cache>")
}

config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- tempfile("validacion_estado_pipeline_")
dir.create(cache)
on.exit(unlink(cache, recursive = TRUE), add = TRUE)

raw <- rf_raw_current(store)
processed <- rf_processed_current(store)
scoring <- rf_scoring_current(store)
if (is.null(raw) || is.null(processed) || is.null(scoring)) {
  stop("Falta un puntero activo de crudos, derivados o scoring")
}

archive_key <- paste("archivo", raw$manifest$delivery_id, "manifest.json",
  sep = "/")
if (!rf_store_has(store, archive_key)) stop("Falta la entrega cruda archivada")
archive <- rf_store_json(store, archive_key)
marks <- rf_scoring_com_marks_from_archive(archive)
if (!identical(marks$status, "listo")) {
  stop("Las marcas crudas no habilitan scoring: ", marks$reason)
}

model_pointer <- rf_store_json(store, "modelos/com/current.json")
descriptor_path <- rf_download_model_artifact(store,
  model_pointer$descriptor_key, model_pointer$descriptor_sha256,
  file.path(cache, "modelo"), ".json")
descriptor_sha256 <- rf_model_file_sha256(descriptor_path)
descriptor <- jsonlite::read_json(descriptor_path, simplifyVector = TRUE)
rf_active_com_model(model_pointer, descriptor, descriptor_sha256)

processed_manifest <- processed$manifest
scoring_manifest <- scoring$manifest
state_day <- as.Date(scoring_manifest$state_day)
processed_through <- as.Date(processed_manifest$processed_through)
state_closed <- as.Date(scoring_manifest$state_closed_through)
com_closed <- as.Date(marks$marks$com_complete_through)
required_levante <- as.POSIXct(paste(state_day, "01:00:00"),
  tz = "America/Montevideo")

if (!identical(scoring_manifest$processed_version_id,
    processed_manifest$version_id)) {
  stop("Scoring no corresponde a los derivados activos")
}
if (!identical(scoring_manifest$model_id, descriptor$model_id) ||
    !identical(scoring_manifest$model_version, descriptor$model_version) ||
    !identical(scoring_manifest$cluster_version, descriptor$cluster_version)) {
  stop("Scoring no corresponde al modelo activo")
}
if (is.na(state_day) || is.na(processed_through) ||
    !identical(state_day, processed_through)) {
  stop("Scoring y derivados no llegan al mismo dia")
}
if (is.na(com_closed) || com_closed < state_day - 2L ||
    is.na(state_closed) || state_closed != state_day - 2L) {
  stop("Estado o cierre COM incompatible con D-2")
}
if (marks$marks$levante_available_through < required_levante) {
  stop("Levantes no cubren el dia activo de scoring")
}

cat("T2_PIPELINE_COHERENTE_OK",
  " raw=", raw$manifest$version_id,
  " processed=", processed_manifest$version_id,
  " model=", descriptor$model_version,
  " scoring=", scoring_manifest$version_id,
  " state_day=", as.character(state_day),
  " com_closed=", as.character(com_closed), "\n", sep = "")
