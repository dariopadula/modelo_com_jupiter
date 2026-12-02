# Prueba el bootstrap local, el cotejo por contenido y la repeticion idempotente.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

run_tests <- function() {
  temporary <- tempfile("t2_bootstrap_", tmpdir = file.path(root, "runtime"))
  dir.create(temporary)
  on.exit(unlink(temporary, recursive = TRUE), add = TRUE)

  com <- data.frame(id = c("c1", "c2", "c3"), municipio = "A", circuito = "1",
    # Reproduce el snapshot real: reloj civil guardado como timestamp UTC sin zona.
    fecha_de_reclamo = as.POSIXct(c("2026-01-10 12:00:00", "2026-02-01 00:00:00",
      "2026-02-06 14:00:00"), tz = "UTC"),
    estado = "resuelto", repetido = FALSE, fecha_resuelto = as.POSIXct(NA),
    incidente = "Contenedor desbordado", latitud = -34.9, longitud = -56.16,
    tipo_de_reclamo = "Limpieza", anio = 2026L, anio_mes = c(202601L, 202602L, 202602L))
  levante <- data.frame(levante_contenedor_id = c("l1", "l2", "l3"),
    levante_fecha_levante = c("2026-01-01 00:30:00", "2026-02-01 00:30:00",
      "2026-02-06 00:30:00"), levante_circuito = "1",
    levante_posicion_en_circuito = 1L, levante_activo = 1L,
    levante_motivo_no_levante_id = NA_integer_,
    levante_motivo_no_levante_descripcion = NA_character_,
    levante_fact = c("2026-01-01 00:30:00", "2026-01-31 22:00:00",
      "2026-02-06 00:30:00"), levante_porcentaje_llenado = 50,
    levante_periodo = 1, levante_longitud = 573000, levante_latitud = 6139000,
    anio = 2026L, anio_mes = c(202601L, 202602L, 202602L))

  # Reproduce la referencia real: clase data.table y particion Hive entera,
  # mientras el Parquet original conserva anio_mes como double.
  com <- data.table::as.data.table(com)
  levante <- data.table::as.data.table(levante)
  com[, anio_mes := as.numeric(anio_mes)]
  levante[, anio_mes := as.numeric(anio_mes)]

  com_path <- file.path(temporary, "datos_com.parquet")
  levante_path <- file.path(temporary, "datos_levante.parquet")
  reference_com <- file.path(temporary, "reference_com")
  reference_levante <- file.path(temporary, "reference_levante")
  arrow::write_parquet(com, com_path)
  arrow::write_parquet(levante, levante_path)
  arrow::write_dataset(com, reference_com, partitioning = "anio_mes")
  arrow::write_dataset(levante, reference_levante, partitioning = "anio_mes")

  output <- file.path(temporary, "output")
  first <- rf_bootstrap_local(com_path, levante_path, reference_com,
    reference_levante, output, "fixture_bootstrap")
  second <- rf_bootstrap_local(com_path, levante_path, reference_com,
    reference_levante, output, "fixture_bootstrap")

  stopifnot(first$archive_status == "archivada",
    first$reconcile_status == "reconciliada",
    identical(unname(first$totals), c(3, 3)),
    second$archive_status == "sin_cambios",
    second$reconcile_status == "sin_cambios",
    file.exists(file.path(output, "procesado", "archivo", "fixture_bootstrap",
      "manifest.json")),
    file.exists(file.path(output, "procesado", "crudos", "current.json")))

  cat("T2_BOOTSTRAP_LOCAL_RAPIDO_OK: contenido e idempotencia\n")
}

run_tests()
