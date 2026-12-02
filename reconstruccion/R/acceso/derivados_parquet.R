# Persistencia particionada de asignaciones, base y features procesadas.

rf_write_derivados_parquet <- function(derivados, salida) {
  tablas <- c("assignments", "base", "features")
  if (!is.list(derivados) || !all(tablas %in% names(derivados))) {
    stop("Derivados incompletos")
  }
  if (file.exists(salida) || dir.exists(salida)) stop("La salida ya existe")
  dir.create(salida, recursive = TRUE)

  detalle <- list()
  for (nombre in tablas) {
    tabla <- data.table::as.data.table(derivados[[nombre]])
    if (!"dia" %in% names(tabla)) stop("Tabla sin dia: ", nombre)
    mes <- as.integer(format(as.Date(tabla$dia), "%Y%m"))
    if ("anio_mes" %in% names(tabla) &&
        !identical(as.integer(tabla$anio_mes), mes)) {
      stop("anio_mes inconsistente en ", nombre)
    }
    columnas <- setdiff(names(tabla), "anio_mes")
    conteos <- data.table::data.table(anio_mes = mes)[,
      .(filas = .N), by = anio_mes][order(anio_mes)]
    if (!nrow(tabla)) {
      destino <- file.path(salida, nombre)
      dir.create(destino, recursive = TRUE)
      arrow::write_parquet(tabla[, ..columnas],
        file.path(destino, "empty.parquet"), compression = "snappy")
    } else {
      for (valor_mes in conteos$anio_mes) {
        destino <- file.path(salida, nombre, paste0("anio_mes=", valor_mes))
        dir.create(destino, recursive = TRUE)
        arrow::write_parquet(
          tabla[mes == valor_mes, ..columnas],
          file.path(destino, "part-00000.parquet"),
          compression = "snappy"
        )
      }
    }
    detalle[[nombre]] <- list(
      filas = nrow(tabla), columnas = names(tabla), conteos = conteos)
  }

  estado <- derivados[setdiff(names(derivados), tablas)]
  saveRDS(estado, file.path(salida, "checkpoint.rds"))
  jsonlite::write_json(list(
    formato = "derivados_parquet_v1",
    processed_through = as.character(derivados$processed_through),
    cutoff_policy = derivados$cutoff_policy,
    closure_status = derivados$closure_status,
    tablas = detalle
  ), file.path(salida, "manifest.json"), pretty = TRUE, auto_unbox = TRUE,
  null = "null")
  invisible(salida)
}

rf_read_derivados_parquet <- function(entrada) {
  manifest_path <- file.path(entrada, "manifest.json")
  checkpoint_path <- file.path(entrada, "checkpoint.rds")
  if (!file.exists(manifest_path) || !file.exists(checkpoint_path)) {
    stop("Almacen Parquet de derivados incompleto")
  }
  manifest <- jsonlite::read_json(manifest_path, simplifyVector = FALSE)
  estado <- readRDS(checkpoint_path)
  tablas <- c("assignments", "base", "features")
  for (nombre in tablas) {
    ruta <- file.path(entrada, nombre)
    if (!dir.exists(ruta)) stop("Falta tabla Parquet: ", nombre)
    dataset <- arrow::open_dataset(ruta)
    tabla <- data.table::as.data.table(dplyr::collect(
      dataset))
    columnas <- if (!is.null(manifest$tablas[[nombre]]$columnas)) {
      unlist(manifest$tablas[[nombre]]$columnas, use.names = FALSE)
    } else if (identical(nombre, "assignments")) {
      setdiff(names(tabla), "anio_mes")
    } else {
      names(tabla)
    }
    if (!all(columnas %in% names(tabla))) stop("Esquema Parquet incompleto: ", nombre)
    tabla <- tabla[, ..columnas]
    data.table::setcolorder(tabla, columnas)
    claves <- if (identical(nombre, "assignments")) c("dia", "id") else c("dia", "cluster_id")
    data.table::setorderv(tabla, claves)
    estado[[nombre]] <- tabla
  }
  estado
}

rf_read_derivados <- function(entrada) {
  if (file.exists(entrada) && !dir.exists(entrada)) return(readRDS(entrada))
  rf_read_derivados_parquet(entrada)
}
