# Construye observados Zona Limpia desde el snapshot COM completo.
# La salida contiene solo visitas efectivas asignadas; los no visitados se
# completan contra el universo puntuado al publicar la app.

rf_zl_observation_mapping <- function() {
  data.table::data.table(
    incidente_normalizado = c(
      "Zona limpia",
      "Zona limpia - No visitado",
      "Zona limpia - Limpio - No intervenido",
      "Zona limpia - Basura fuera del contenedor",
      "Zona limpia - Basura fuera",
      "Zona limpia - No se encuentra",
      "Zona limpia - Contenedor desbordado",
      "Zona limpia - Voluminosos",
      "Zona limpia - No se pudo realizar",
      "Zona limpia - Sucio no realizado",
      "Zona limpia - Omitido"
    ),
    incidente_canonico = c(
      "Zona limpia - No visitado",
      "Zona limpia - No visitado",
      "Zona limpia - Limpio - No intervenido",
      "Zona limpia - Basura fuera",
      "Zona limpia - Basura fuera",
      "Zona limpia - No se encuentra",
      "Zona limpia - Contenedor desbordado",
      "Zona limpia - Voluminosos",
      "Zona limpia - No se pudo realizar",
      "Zona limpia - No se pudo realizar",
      "Zona limpia - No visitado"
    )
  )
}

rf_normalize_zl_incident <- function(value) {
  value <- as.character(value)
  value <- gsub("[\u2010\u2011\u2012\u2013\u2014\u2212]", "-", value,
    perl = TRUE)
  value <- gsub("[[:space:]]+", " ", value)
  value <- gsub("[[:space:]]*-[[:space:]]*", " - ", value)
  trimws(value)
}

rf_zl_observation_type <- function(canonical) {
  data.table::fcase(
    canonical == "Zona limpia - Basura fuera", "basura_fuera",
    canonical == "Zona limpia - Contenedor desbordado",
      "contenedor_desbordado",
    canonical == "Zona limpia - Voluminosos", "voluminosos",
    canonical == "Zona limpia - Limpio - No intervenido", "limpio",
    canonical == "Zona limpia - No visitado", "no_visitado",
    canonical == "Zona limpia - No se encuentra", "no_se_encuentra",
    canonical == "Zona limpia - No se pudo realizar", "no_se_pudo_realizar",
    default = NA_character_
  )
}

rf_prepare_zl_observation_events <- function(raw_com) {
  data <- data.table::copy(data.table::as.data.table(raw_com))
  required <- c("id", "fecha_de_reclamo", "fecha_resuelto", "incidente",
    "repetido", "latitud", "longitud")
  missing <- setdiff(required, names(data))
  if (length(missing)) {
    stop("Fuente ZL incompleta: ", paste(missing, collapse = ", "))
  }

  data[, incidente_normalizado := rf_normalize_zl_incident(incidente)]
  data <- data[
    grepl("^zona limpia", tolower(incidente_normalizado))
  ]
  if (!nrow(data)) {
    return(data.table::data.table())
  }

  mapping <- rf_zl_observation_mapping()
  data <- mapping[data, on = "incidente_normalizado"]
  unmapped <- sort(unique(data[is.na(incidente_canonico),
    incidente_normalizado]))
  if (length(unmapped)) {
    stop("Etiquetas ZL sin mapeo: ", paste(unmapped, collapse = ", "))
  }

  data[, tipo_zl := rf_zl_observation_type(incidente_canonico)]
  data[, `:=`(
    es_zl_problema_comparable = tipo_zl %in%
      c("basura_fuera", "contenedor_desbordado"),
    es_zl_voluminosos = tipo_zl == "voluminosos",
    es_zl_limpio = tipo_zl == "limpio"
  )]
  data[, es_zl_visita_efectiva :=
    es_zl_problema_comparable | es_zl_voluminosos | es_zl_limpio]

  prepared <- preparar_datos_com(data,
    incidentes_keep = unique(data$incidente), excluir_repetidos = TRUE)
  prepared[, incidente := incidente_canonico]
  prepared[]
}

rf_empty_zl_observations <- function() {
  data.table::data.table(
    version_cluster = character(), cluster_id = character(),
    dia = data.table::as.IDate(character()),
    n_zl_visitas_efectivas = integer(),
    n_zl_problema_comparable = integer(),
    hay_zl_visita_efectiva = logical(),
    hay_zl_problema_comparable = logical()
  )
}

rf_summarize_zl_observations <- function(assignments, events,
    cluster_version, target_clusters) {
  assigned <- data.table::copy(data.table::as.data.table(assignments))
  events <- data.table::copy(data.table::as.data.table(events))
  if (!nrow(assigned) || !nrow(events)) return(rf_empty_zl_observations())

  keys <- c("id", "dia")
  if (anyDuplicated(events, by = keys)) {
    stop("Eventos ZL duplicados por id y dia")
  }
  metadata <- events[, .(
    id, dia, es_zl_visita_efectiva, es_zl_problema_comparable
  )]
  assigned <- metadata[assigned, on = keys]
  assigned <- assigned[
    estado_asignacion_com %in% c("asignado", "revision") &
      !is.na(cluster_id) & cluster_id %in% target_clusters
  ]
  if (!nrow(assigned)) return(rf_empty_zl_observations())

  result <- assigned[, .(
    n_zl_visitas_efectivas = data.table::uniqueN(
      id[es_zl_visita_efectiva == TRUE]
    ),
    n_zl_problema_comparable = data.table::uniqueN(
      id[es_zl_problema_comparable == TRUE]
    )
  ), by = .(cluster_id, dia)]
  result <- result[n_zl_visitas_efectivas > 0L]
  result[, `:=`(
    version_cluster = as.character(cluster_version),
    cluster_id = as.character(cluster_id),
    hay_zl_visita_efectiva = TRUE,
    hay_zl_problema_comparable = n_zl_problema_comparable > 0L
  )]
  data.table::setcolorder(result, names(rf_empty_zl_observations()))
  data.table::setorder(result, dia, cluster_id)
  result[]
}

rf_build_zl_observations <- function(events, levante, position_map,
    cluster_version, target_clusters) {
  events <- data.table::copy(data.table::as.data.table(events))
  if (!nrow(events)) return(rf_empty_zl_observations())

  assignments <- asignar_com_a_contenedores_activos(
    events, levante, position_map
  )$asignaciones_com
  rf_summarize_zl_observations(assignments, events, cluster_version,
    target_clusters)
}
