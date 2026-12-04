# Prueba una entrega incremental acotada y su contexto de levantes.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

run_tests <- function() {
  temporary <- tempfile("t2_snapshot_", tmpdir = file.path(root, "runtime"))
  dir.create(temporary)
  on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
  month_dates <- seq(as.Date("2026-08-01"), as.Date("2026-10-01"), by = "month")
  months <- as.integer(format(month_dates, "%Y%m"))
  event_times <- paste(month_dates, "00:30:00")

  com <- data.frame(id = paste0("c", seq_along(months)), municipio = "A",
    circuito = "1", fecha_de_reclamo = as.POSIXct(paste(month_dates, "12:00:00"),
      tz = "UTC"), estado = "resuelto",
    repetido = FALSE, fecha_resuelto = as.POSIXct(NA), incidente = "Incidente",
    latitud = -34.9, longitud = -56.16, tipo_de_reclamo = "Limpieza",
    anio = 2026L, anio_mes = months)
  levante <- data.frame(levante_contenedor_id = paste0("l", seq_along(months)),
    levante_fecha_levante = event_times,
    levante_circuito = "1", levante_posicion_en_circuito = 1L,
    levante_activo = 1L, levante_motivo_no_levante_id = NA_integer_,
    levante_motivo_no_levante_descripcion = NA_character_,
    levante_fact = event_times,
    levante_porcentaje_llenado = 50, levante_periodo = 1,
    levante_longitud = 573000, levante_latitud = 6139000,
    anio = 2026L, anio_mes = months)
  com_path <- file.path(temporary, "com.parquet")
  levante_path <- file.path(temporary, "levante.parquet")
  arrow::write_parquet(com, com_path)
  arrow::write_parquet(levante, levante_path)

  output <- file.path(temporary, "entrega")
  result <- rf_prepare_snapshot_delivery(com_path, levante_path, output,
    "snapshot_octubre_fixture", "202609", "2026-09-30", context_days = 0L)
  manifest <- rf_store_json(list(backend = "local", root = output), "manifest.json")
  rf_validate_delivery(manifest, context_days = 0L)
  com_object <- rf_delivery_objects(manifest$com)[[1L]]
  levante_object <- rf_delivery_objects(manifest$levante)[[1L]]
  late <- data.table::data.table(anio_mes = 202610L,
    levante_fact = "2026-07-26 12:51:32-03:00", valor = 1L)
  coverage <- list(source_row_count = 1, anio_mes = "202610",
    replacement_scope = "month_to_date",
    coverage_from = "2026-10-01T00:00:00-03:00",
    coverage_through = "2026-10-08T11:35:58-03:00")
  reused <- rf_raw_merge_partition(late, data.table::copy(late), coverage,
    "levante")

  stopifnot(identical(result$target_months, c("202609", "202610")),
    identical(result$context_months, c("202608", "202609", "202610")),
    identical(unlist(manifest$com$replacement_scope_by_partition),
      c(`202609` = "complete", `202610` = "month_to_date")),
    identical(as.character(unlist(com_object$partitions)), c("202609", "202610")),
    identical(as.character(unlist(levante_object$partitions)),
      c("202608", "202609", "202610")),
    identical(reused, late))

  cat("T2_ENTREGA_SNAPSHOT_RAPIDO_OK: alcance y contexto\n")
}

run_tests()
