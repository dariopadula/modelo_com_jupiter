# Construye derivados COM desde Parquet o desde un paquete historico RDS.
all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/ingesta/cargar_componentes.R"))
source(file.path(root, "R/acceso/configuracion.R"))
rf_load_com_components(root)

# Mide una etapa sin alterar su resultado. La medicion es optativa.
medir_etapas <- identical(Sys.getenv("RF_MEDIR_ETAPAS"), "1")
medir <- function(etapa, expresion) {
  if (!medir_etapas) return(force(expresion))
  inicio <- proc.time()[["elapsed"]]
  resultado <- force(expresion)
  message(sprintf("TIEMPO_ETAPA %s %.2f s", etapa, proc.time()[["elapsed"]] - inicio))
  resultado
}

args <- commandArgs(trailingOnly = TRUE)
piloto <- length(args) > 0L && identical(args[[1L]], "--piloto-parquet")
carga_inicial <- length(args) > 0L && identical(args[[1L]], "--carga-inicial")
desde_parquet <- piloto || carga_inicial
if (desde_parquet) {
  if (length(args) != 8L) {
    stop("Uso: preparar_datos_com.R <--carga-inicial|--piloto-parquet> ",
      "<ruta_com> <ruta_levante> <referencia> <version> <desde> <hasta> <salida_relativa>")
  }
  desde <- as.Date(args[[6L]])
  dia <- as.Date(args[[7L]])
  if (anyNA(c(desde, dia)) || desde > dia) stop("Rango de fechas invalido")
  if (piloto && desde > dia - 32L) stop("El piloto requiere al menos 32 dias previos")
  output_relative <- args[[8L]]
} else {
  if (length(args) > 2L) stop("Uso: preparar_datos_com.R [insumos_relativos.rds] [directorio_salida_relativo]")
  output_relative <- if (length(args) >= 2L) args[[2L]] else "runtime/r04_com"
}
path <- rf_config(root, env = c(RF_RUNTIME_PATH = output_relative))$values[["RF_RUNTIME_PATH"]]
if (desde_parquet) {
  if (file.exists(path)) stop("La salida ya existe; elegir un directorio nuevo")
  version <- args[[5L]]
  referencia <- medir("lectura_referencia", dplyr::collect(dplyr::filter(
    arrow::open_dataset(args[[4L]]), version_cluster == !!version)))
  if (!nrow(referencia)) stop("No hay referencia para la version solicitada")
  inputs <- list(raw_com = medir("lectura_com", rf_read_raw_parquet(args[[2L]])),
    raw_levante = medir("lectura_levantes", rf_read_raw_parquet(args[[3L]])),
    cluster_members_ref = referencia,
    from = desde, through = dia, target_clusters = unique(referencia$cluster_id),
    pilot_prediction_day = piloto, daily_cutoffs = carga_inicial,
    marks = list(source_id = if (piloto) "piloto_parquet" else "carga_inicial_parquet",
      timezone = "America/Montevideo", complete_through = NULL,
      available_through_timestamp = NULL))
} else {
  input_relative <- if (length(args) >= 1L) args[[1L]] else "runtime/r04_com/insumos.rds"
  input <- rf_config(root, env = c(RF_RUNTIME_PATH = input_relative))$values[["RF_RUNTIME_PATH"]]
  if (!file.exists(input)) stop("Faltan insumos historicos propios de R04")
  inputs <- readRDS(input)
}
result <- if (!is.null(inputs$raw_levante)) {
  rf_process_raw_com(inputs, medir = medir)
} else {
  rf_process_prepared_com(inputs)
}
dir.create(path, recursive = TRUE, showWarnings = FALSE)
medir("escritura_rds", saveRDS(result, file.path(path, "derivados.rds")))
cat("COM_DATOS_OK:", nrow(result$features), "filas de features; cierre", result$closure_status,
  "\n")
