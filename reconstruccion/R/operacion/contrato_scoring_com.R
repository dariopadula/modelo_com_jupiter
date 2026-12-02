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
