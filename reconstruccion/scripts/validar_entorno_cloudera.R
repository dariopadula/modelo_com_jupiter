# Valida codigo y configuracion de Cloudera sin conectar, leer datos ni publicar.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R", "configuracion", "runtime_r07.R"), encoding = "UTF-8")
rf_init_r07()

manifest_path <- file.path(root, "config", "despliegue_cloudera.json")
manifest <- jsonlite::read_json(manifest_path, simplifyVector = TRUE)
required_paths <- c(
  file.path(root, manifest$include_directories),
  file.path(root, manifest$include_files)
)
missing_paths <- required_paths[!file.exists(required_paths) & !dir.exists(required_paths)]
if (length(missing_paths)) {
  stop("Faltan archivos del despliegue: ", paste(basename(missing_paths), collapse = ", "))
}

code_files <- c(
  list.files(file.path(root, "R"), pattern = "\\.R$", recursive = TRUE,
    full.names = TRUE),
  file.path(root, manifest$include_files[grepl("\\.R$", manifest$include_files)])
)
scan_files <- setdiff(normalizePath(code_files, winslash = "/", mustWork = TRUE),
  normalizePath(script, winslash = "/", mustWork = TRUE))
personal_paths <- vapply(scan_files, function(path) {
  any(grepl("C:/Users/|C:\\\\Users\\\\", readLines(path, warn = FALSE)))
}, logical(1L))
if (any(personal_paths)) {
  stop("Hay rutas personales en codigo desplegable: ",
    paste(basename(scan_files[personal_paths]), collapse = ", "))
}

if (identical(Sys.getenv("RF_VALIDATE_CODE_ONLY"), "1")) {
  cat("CLOUDERA_CODIGO_OK archivos=", length(code_files), "\n", sep = "")
  quit(save = "no", status = 0L)
}

source(file.path(root, "R", "acceso", "configuracion.R"), encoding = "UTF-8")
config <- rf_config(root)
if (!identical(config$values[["RF_ENVIRONMENT"]], "cloudera") ||
    !all(config$values[c("INGESTA_INPUT_BACKEND", "PIPELINE_STORAGE_BACKEND",
      "APP_DATA_SOURCE")] == "cloudera_s3")) {
  stop("Los selectores activos no corresponden a Cloudera/S3")
}

required_packages <- c("arrow", "data.table", "dplyr", "jsonlite", "digest", "openssl",
  "lubridate", "sf", "zoo", "shiny", "bslib", "leaflet", "DT", "plotly",
  "reticulate", "tidyselect", "xgboost")
missing_packages <- required_packages[!vapply(required_packages,
  requireNamespace, logical(1L), quietly = TRUE)]
if (length(missing_packages)) {
  stop("Faltan paquetes R: ", paste(missing_packages, collapse = ", "))
}
if (!identical(as.character(utils::packageVersion("xgboost")), "1.7.11.1")) {
  stop("Version xgboost incompatible: se requiere 1.7.11.1")
}
if (!requireNamespace("FNN", quietly = TRUE) &&
    !requireNamespace("nabor", quietly = TRUE)) {
  stop("Falta FNN o nabor para asignacion espacial")
}

python <- Sys.getenv("RETICULATE_PYTHON", unset = "")
if (!nzchar(python) || !file.exists(python)) {
  stop("RETICULATE_PYTHON no apunta a un interprete existente")
}
if (!reticulate::py_module_available("cml.data_v1")) {
  stop("El interprete configurado no contiene cml.data_v1")
}

cat("CLOUDERA_ENTORNO_OK paquetes=", length(required_packages),
  " codigo=", length(code_files), "\n", sep = "")
