# Adapta las marcas declaradas por una entrega fuentes_v2 al motor COM.
# No infiere cierres desde eventos ni ejecuta scoring.
rf_scoring_com_marks <- function(manifest) {
  if (!is.list(manifest) ||
      !identical(manifest$contract_version, "fuentes_v2") ||
      !identical(manifest$timezone, "America/Montevideo") ||
      !is.character(manifest$delivery_id) || length(manifest$delivery_id) != 1L ||
      !nzchar(manifest$delivery_id) ||
      !is.list(manifest$com) || !is.list(manifest$levante)) {
    stop("Entrega incompatible con scoring COM")
  }
  if (is.null(manifest$levante$available_through_timestamp)) {
    stop("Disponibilidad de levantes no declarada")
  }
  levante_available <- rf_delivery_time(
    manifest$levante$available_through_timestamp)
  closed <- manifest$com$complete_through
  if (is.null(closed) || !length(closed)) {
    return(list(
      status = "bloqueado",
      reason = "cierre_com_no_declarado",
      delivery_id = manifest$delivery_id,
      marks = NULL
    ))
  }
  if (!is.character(closed) || length(closed) != 1L || is.na(closed) ||
      !nzchar(closed)) {
    stop("Cierre COM invalido")
  }
  com_closed <- as.Date(closed)
  if (length(com_closed) != 1L || is.na(com_closed)) {
    stop("Cierre COM invalido")
  }
  list(
    status = "listo",
    reason = NULL,
    delivery_id = manifest$delivery_id,
    marks = list(
      levante_available_through = levante_available,
      com_complete_through = com_closed,
      timezone = "America/Montevideo",
      cutoff_policy = "01:00_America/Montevideo_y_COM_D-2"
    )
  )
}

rf_scoring_archive_records <- function(value) {
  if (is.data.frame(value)) {
    return(lapply(seq_len(nrow(value)), function(i) as.list(value[i, ])))
  }
  if (!is.list(value)) stop("Cobertura archivada invalida")
  value
}

# Adapta las marcas conservadas por el archivo de crudos sin inferir cierres.
rf_scoring_com_marks_from_archive <- function(archive) {
  if (!is.list(archive) ||
      !identical(archive$archive_contract_version, "crudos_v1") ||
      !identical(archive$timezone, "America/Montevideo")) {
    stop("Archivo de crudos incompatible con scoring")
  }
  coverage <- rf_scoring_archive_records(archive$coverage)
  family_records <- function(family) Filter(function(x) {
    identical(as.character(x$family), family)
  }, coverage)
  com <- family_records("com")
  levante <- family_records("levante")
  if (!length(com) || !length(levante)) stop("Archivo sin cobertura COM/levante")
  unique_value <- function(records, field, label) {
    values <- unique(vapply(records, function(x) {
      value <- x[[field]]
      if (is.null(value) || !length(value) || is.na(value)) "" else as.character(value)
    }, character(1)))
    values <- values[nzchar(values)]
    if (length(values) != 1L) stop("Marca archivada ambigua: ", label)
    values[[1L]]
  }
  closed_values <- vapply(com, function(x) {
    value <- x$complete_through
    if (is.null(value) || !length(value) || is.na(value)) "" else as.character(value)
  }, character(1))
  closed <- if (any(!nzchar(closed_values))) {
    NULL
  } else {
    unique_closed <- unique(closed_values)
    if (length(unique_closed) != 1L) stop("Marca archivada ambigua: cierre COM")
    unique_closed[[1L]]
  }
  manifest <- list(contract_version = "fuentes_v2",
    delivery_id = archive$delivery_id, timezone = archive$timezone,
    com = list(complete_through = closed),
    levante = list(available_through_timestamp = unique_value(levante,
      "available_through_timestamp", "disponibilidad levante")))
  rf_scoring_com_marks(manifest)
}
