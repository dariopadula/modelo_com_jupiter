# Prepara reclamos COM: filtra incidentes/repetidos y transforma coordenadas.  Entradas
# y parametros: ver firma; tablas en memoria y referencia explicita.  Salida: tabla o
# lista de derivados; no escribe archivos ni consulta servicios.  Procedencia:
# funciones/preparar_datos_com.R; migracion R04.

# Lee un archivo o directorio Parquet con anio_mes embebido o particionado.
# Si se indican meses, Arrow filtra antes de materializar para limitar memoria.
rf_read_raw_parquet <- function(path, months = NULL) {
  dataset <- arrow::open_dataset(path, partitioning = NULL)
  if (!"anio_mes" %in% names(dataset)) {
    dataset <- arrow::open_dataset(path, partitioning = "anio_mes")
  }
  if (!is.null(months)) {
    months <- sort(unique(as.integer(months)))
    if (!length(months) || anyNA(months)) stop("Meses crudos invalidos")
    dataset <- dplyr::filter(dataset, .data$anio_mes %in% .env$months)
  }
  dplyr::collect(dataset)
}

preparar_datos_com <- function(datos, incidentes_keep = c("Contenedor desbordado", "Basura fuera del contenedor",
  "Residuos esparcidos"), excluir_repetidos = TRUE, crs_origen = 4326, crs_destino = 32721) {
  data.table::setDT(datos)

  datos[, `:=`(fecha_de_reclamo = as.POSIXct(fecha_de_reclamo, format = "%Y-%m-%d %H:%M:%OS"),
    fecha_resuelto = as.POSIXct(fecha_resuelto, format = "%Y-%m-%d %H:%M:%OS"))]

  datos[, dia := data.table::as.IDate(fecha_de_reclamo)]

  datos <- datos[incidente %in% incidentes_keep]

  if (excluir_repetidos && "repetido" %in% names(datos)) {
    datos <- datos[is.na(repetido) | tolower(as.character(repetido)) != "true"]
  }

  if (!requireNamespace("sf", quietly = TRUE)) {
    stop("El paquete sf es necesario para transformar coordenadas COM a CRS ", crs_destino)
  }

  datos[, `:=`(longitud = as.numeric(longitud), latitud = as.numeric(latitud))]

  datos[, `:=`(x = NA_real_, y = NA_real_)]

  idx_coord <- which(!is.na(datos$longitud) & !is.na(datos$latitud))

  if (length(idx_coord) > 0) {
    pts <- sf::st_as_sf(datos[idx_coord], coords = c("longitud", "latitud"), crs = crs_origen,
      remove = FALSE)

    pts <- sf::st_transform(pts, crs_destino)
    coords <- sf::st_coordinates(pts)

    datos[idx_coord, `:=`(x = coords[, 1], y = coords[, 2])]
  }

  datos[, anio := as.integer(format(dia, "%Y"))]
  datos[, anio_mes := as.integer(format(dia, "%Y%m"))]

  datos[]
}
