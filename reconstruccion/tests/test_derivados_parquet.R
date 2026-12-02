# Prueba escritura, lectura y continuacion de derivados Parquet con fixture.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/ingesta/cargar_componentes.R"))
rf_load_com_components(root)
source(file.path(root, "R/acceso/derivados_parquet.R"))
source(file.path(root, "R/acceso/almacen.R"))
source(file.path(root, "R/acceso/derivados_versionados.R"))
source(file.path(root, "tests/fixtures/datos_com.R"))

same_columns <- function(x, y) {
  if (!identical(names(x), names(y)) || nrow(x) != nrow(y)) return(FALSE)
  if (!nrow(x)) return(TRUE)
  identical(names(x), names(y)) &&
    all(vapply(names(x), function(col) {
      if (inherits(x[[col]], "Date") || inherits(y[[col]], "Date")) {
        return(identical(as.Date(x[[col]]), as.Date(y[[col]])))
      }
      identical(as.vector(x[[col]]), as.vector(y[[col]]))
    }, logical(1L)))
}

fixture <- rf_fixture_com()
fixture$daily_cutoffs <- TRUE
fixture$pilot_prediction_day <- FALSE
fixture$from <- as.Date("2026-01-02")
fixture$through <- as.Date("2026-01-02")
initial <- rf_process_raw_com(fixture)
base_anterior <- data.table::copy(initial$base)
base_anterior[, `:=`(dia = data.table::as.IDate("2025-12-31"),
  anio = 2025L, anio_mes = 202512L)]
features_anteriores <- data.table::copy(initial$features)
features_anteriores[, `:=`(dia = data.table::as.IDate("2025-12-31"),
  anio = 2025L, anio_mes = 202512L)]
initial$base <- data.table::rbindlist(list(base_anterior, initial$base), use.names = TRUE)
initial$features <- data.table::rbindlist(list(features_anteriores, initial$features),
  use.names = TRUE)

store_initial <- tempfile("derivados_parquet_inicial_")
store_updated <- tempfile("derivados_parquet_actualizado_")
on.exit(unlink(c(store_initial, store_updated), recursive = TRUE, force = TRUE), add = TRUE)
rf_write_derivados_parquet(initial, store_initial)
reloaded <- rf_read_derivados(store_initial)

stopifnot(
  same_columns(initial$assignments, reloaded$assignments),
  same_columns(initial$base, reloaded$base),
  same_columns(initial$features, reloaded$features)
)

increment <- rf_fixture_com()
increment$daily_cutoffs <- TRUE
increment$pilot_prediction_day <- FALSE
increment$from <- as.Date("2026-01-03")
increment$through <- as.Date("2026-01-03")
updated <- rf_process_raw_com_incremental(reloaded, increment)
rf_write_derivados_parquet(updated, store_updated)
final <- rf_read_derivados(store_updated)

stopifnot(
  identical(as.Date(final$processed_through), as.Date("2026-01-03")),
  nrow(final$base) > nrow(reloaded$base),
  nrow(final$features) > nrow(reloaded$features),
  !anyDuplicated(final$base, by = c("dia", "cluster_id")),
  !anyDuplicated(final$features, by = c("dia", "cluster_id"))
)

cat("DERIVADOS_PARQUET_OK: escritura, lectura e incremento\n")

# El almacen versionado conserva diciembre y reemplaza solo enero.
store_root <- tempfile("derivados_store_")
dir.create(store_root)
on.exit(unlink(store_root, recursive = TRUE, force = TRUE), add = TRUE)
store <- list(backend = "local",
  root = normalizePath(store_root, winslash = "/", mustWork = TRUE))
cache <- tempfile("derivados_cache_")
dir.create(cache)
on.exit(unlink(cache, recursive = TRUE, force = TRUE), add = TRUE)
rf_import_processed_parquet(store, store_initial, cache)
current_initial <- rf_processed_current(store)
records_initial <- rf_processed_records(current_initial$manifest$partitions)
checkpoint <- rf_processed_checkpoint(store, current_initial, cache)

delta <- rf_process_raw_com_incremental_state(checkpoint, increment)
stopifnot(
  same_columns(updated$base[dia == data.table::as.IDate("2026-01-03")], delta$base),
  same_columns(updated$features[dia == data.table::as.IDate("2026-01-03")],
    delta$features)
)
rf_update_processed_partitions(store, delta, cache)
current_updated <- rf_processed_current(store)
records_updated <- rf_processed_records(current_updated$manifest$partitions)

record_key <- function(records, table, month) {
  found <- Filter(function(x) identical(x$table, table) &&
    identical(as.character(x$anio_mes), as.character(month)), records)
  if (!length(found)) return(NA_character_)
  found[[1L]]$object_key
}
stopifnot(
  identical(current_updated$manifest$previous_version_id,
    current_initial$manifest$version_id),
  identical(record_key(records_initial, "base", "202512"),
    record_key(records_updated, "base", "202512")),
  identical(record_key(records_initial, "features", "202512"),
    record_key(records_updated, "features", "202512")),
  !identical(record_key(records_initial, "base", "202601"),
    record_key(records_updated, "base", "202601")),
  !identical(record_key(records_initial, "features", "202601"),
    record_key(records_updated, "features", "202601"))
)

cat("DERIVADOS_VERSIONADOS_OK: meses no afectados reutilizados\n")
