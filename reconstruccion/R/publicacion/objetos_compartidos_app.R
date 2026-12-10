# Almacen de publicaciones app con objetos compartidos direccionados por SHA-256.
# Las versiones contienen solo manifiestos; current.json se activa al final.

rf_app_shared_contract <- function() "app_publication_store_v2"

rf_app_sha256_file <- function(path) {
  if (!file.exists(path) || dir.exists(path)) stop("Falta archivo para calcular SHA-256")
  connection <- file(path, open = "rb")
  on.exit(close(connection), add = TRUE)
  # El hash sobre una conexion evita cargar objetos grandes en memoria. El
  # cierre explicito tambien impide que Arrow encuentre el archivo bloqueado
  # en Windows durante la lectura de metadatos posterior.
  tolower(unname(unclass(as.character(openssl::sha256(connection)))))
}

rf_app_shared_object_key <- function(sha256) {
  if (length(sha256) != 1L || is.na(sha256) ||
      !grepl("^[0-9a-f]{64}$", sha256)) {
    stop("SHA-256 invalido para objeto app")
  }
  paste0("objects/sha256/", substr(sha256, 1L, 2L), "/", sha256)
}

rf_app_file_role <- function(path) {
  if (path == "publicacion.rds") return("manifest_source")
  if (startsWith(path, "historico/detalle_cluster_dia/")) return("detail")
  if (startsWith(path, "historico/serie_historica_com/")) return("series")
  if (startsWith(path, "operacional/")) return("operational")
  if (startsWith(path, "referencia/")) return("reference")
  "support"
}

# Obtiene metadatos Parquet sin transformar el contenido. Otros formatos no
# declaran filas ni esquema porque su integridad queda cubierta por SHA-256.
rf_app_file_metadata <- function(path) {
  if (!grepl("\\.parquet$", path, ignore.case = TRUE)) {
    return(list(row_count = NA_real_, schema_sha256 = NA_character_))
  }
  # Arrow en Windows puede rechazar rutas que mezclan separadores, aunque
  # file.exists() y digest las acepten.
  path <- gsub("\\\\", "/",
    normalizePath(path, winslash = "/", mustWork = TRUE))
  table <- arrow::read_parquet(path, as_data_frame = FALSE)
  schema_text <- paste(capture.output(print(table$schema)), collapse = "\n")
  list(
    row_count = as.numeric(table$num_rows),
    schema_sha256 = digest::digest(schema_text, algo = "sha256",
      serialize = FALSE)
  )
}

# Construye el manifiesto definitivo desde una publicacion legacy congelada.
# Reescribe solamente su publicacion.rds para fijar la nueva identidad.
rf_app_shared_manifest <- function(source, id, scratch) {
  id <- rf_version_id(id)
  source <- gsub("\\\\", "/",
    normalizePath(source, winslash = "/", mustWork = TRUE))
  source_manifest <- readRDS(file.path(source, "publicacion.rds"))
  if (!identical(source_manifest$status, "ready")) {
    stop("La publicacion legacy no esta ready")
  }
  required <- c("operacional", "historico/detalle_cluster_dia",
    "historico/serie_historica_com", "referencia/maestro_clusters")
  if (any(!dir.exists(file.path(source, required))) ||
      !file.exists(file.path(source, "referencia/barrios_mvd_23_pg.gpkg"))) {
    stop("La publicacion legacy no contiene todas las capas requeridas")
  }
  paths <- list.files(source, recursive = TRUE, full.names = FALSE)
  paths <- paths[!file.info(file.path(source, paths))$isdir]
  # Una version legacy ya publicada contiene su inventory.json. Ese metadato
  # describe el formato anterior y no forma parte de la vista app convertida.
  paths <- setdiff(paths, "inventory.json")
  if (!length(paths)) {
    stop("Inventario legacy invalido")
  }
  invisible(lapply(paths, rf_object_key))
  history_days <- rf_history_days(source)
  source_manifest$source_publication_id <- source_manifest$publication_id
  source_manifest$publication_id <- id
  published_manifest <- file.path(scratch, "publicacion.rds")
  saveRDS(source_manifest, published_manifest)

  rows <- lapply(paths, function(logical_path) {
    source_path <- if (logical_path == "publicacion.rds") {
      published_manifest
    } else {
      file.path(source, logical_path)
    }
    sha256 <- rf_app_sha256_file(source_path)
    metadata <- rf_app_file_metadata(source_path)
    data.frame(
      path = logical_path,
      object_key = rf_app_shared_object_key(sha256),
      bytes = as.numeric(file.info(source_path)$size),
      sha256 = sha256,
      row_count = metadata$row_count,
      schema_sha256 = metadata$schema_sha256,
      role = rf_app_file_role(logical_path),
      stringsAsFactors = FALSE
    )
  })
  files <- do.call(rbind, rows)

  list(
    contract_version = rf_app_shared_contract(),
    publication_id = id,
    status = "ready",
    operational_day = as.character(source_manifest$operational_day),
    detail_rows = as.numeric(source_manifest$detail_rows),
    cluster_version = as.character(source_manifest$cluster_version),
    history_days = history_days,
    provenance = source_manifest$provenance,
    files = files
  )
}

rf_validate_app_shared_manifest <- function(manifest, id = NULL) {
  if (!identical(manifest$contract_version, rf_app_shared_contract()) ||
      !identical(manifest$status, "ready") ||
      !is.data.frame(manifest$files) || !nrow(manifest$files)) {
    stop("Manifiesto compartido app incompatible")
  }
  publication_id <- rf_version_id(manifest$publication_id)
  if (!is.null(id) && !identical(publication_id, rf_version_id(id))) {
    stop("Identidad de manifiesto app incompatible")
  }
  required <- c("path", "object_key", "bytes", "sha256", "row_count",
    "schema_sha256", "role")
  if (length(setdiff(required, names(manifest$files))) ||
      anyDuplicated(manifest$files$path) || any(manifest$files$bytes < 0) ||
      anyNA(manifest$files[, c("path", "object_key", "bytes", "sha256", "role")])) {
    stop("Inventario compartido app invalido")
  }
  invisible(lapply(manifest$files$path, rf_object_key))
  invisible(lapply(manifest$files$object_key, rf_object_key))
  expected_keys <- unname(vapply(manifest$files$sha256,
    rf_app_shared_object_key, character(1L)))
  if (!identical(expected_keys, manifest$files$object_key)) {
    stop("Claves de objetos app no coinciden con su SHA-256")
  }
  invisible(manifest)
}

rf_app_shared_manifest_key <- function(id) {
  paste0("versions/", rf_version_id(id), "/manifest.json")
}

rf_write_app_shared_manifest <- function(manifest, path) {
  rf_validate_app_shared_manifest(manifest)
  rf_write_json(manifest, path)
}

rf_read_app_shared_manifest <- function(store, id, cache,
    expected_sha256 = NULL) {
  key <- rf_app_shared_manifest_key(id)
  path <- file.path(cache, paste0(rf_version_id(id), "_manifest.json"))
  rf_store_get(store, key, path)
  sha256 <- rf_app_sha256_file(path)
  if (!is.null(expected_sha256) && !identical(sha256, expected_sha256)) {
    stop("SHA-256 incorrecto para manifiesto app")
  }
  manifest <- jsonlite::read_json(path, simplifyVector = TRUE)
  rf_validate_app_shared_manifest(manifest, id)
  list(manifest = manifest, path = path, sha256 = sha256)
}

# Publica solo objetos ausentes. Un mismo hash siempre resuelve a una unica
# clave fisica, incluso si varias rutas logicas lo reutilizan.
rf_publish_shared_app_version <- function(source, store, id,
    fail_after = Inf) {
  id <- rf_version_id(id)
  if (store$backend == "local") {
    source_root <- gsub("\\\\", "/",
      normalizePath(source, winslash = "/", mustWork = TRUE))
    store_root <- gsub("\\\\", "/",
      normalizePath(store$root, winslash = "/", mustWork = TRUE))
    if (store_root == source_root ||
        startsWith(store_root, paste0(source_root, "/"))) {
      stop("El almacen compartido debe quedar fuera de la publicacion fuente")
    }
    lock <- file.path(store$root, paste0(".shared_version_", id, ".lock"))
    if (!dir.create(lock, showWarnings = FALSE)) {
      stop("La version compartida tiene otro publicador local")
    }
    on.exit(unlink(lock, recursive = TRUE), add = TRUE)
  }
  scratch <- tempfile("rf_app_shared_")
  dir.create(scratch)
  on.exit(unlink(scratch, recursive = TRUE), add = TRUE)

  manifest <- rf_app_shared_manifest(source, id, scratch)
  manifest_path <- rf_write_app_shared_manifest(manifest,
    file.path(scratch, "manifest.json"))
  manifest_sha256 <- rf_app_sha256_file(manifest_path)
  manifest_key <- rf_app_shared_manifest_key(id)

  if (rf_store_has(store, manifest_key)) {
    existing <- rf_read_app_shared_manifest(store, id,
      file.path(scratch, "existing"))
    if (!identical(existing$sha256, manifest_sha256)) {
      stop("La version app existente tiene otro contenido")
    }
    unique_files <- manifest$files[!duplicated(manifest$files$object_key), ]
    return(list(status = "sin_cambios", publication_id = id,
      manifest_sha256 = manifest_sha256,
      objects_total = nrow(unique_files), objects_new = 0L,
      objects_reused = nrow(unique_files), bytes_new = 0,
      bytes_referenced = sum(unique_files$bytes),
      manifest_bytes = as.numeric(file.info(manifest_path)$size)))
  }

  existing_keys <- rf_store_list(store, "objects/")
  unique_files <- manifest$files[!duplicated(manifest$files$object_key), ]
  objects_new <- 0L
  bytes_new <- 0
  for (index in seq_len(nrow(unique_files))) {
    item <- unique_files[index, ]
    if (item$object_key %in% existing_keys) next
    source_row <- match(item$object_key, manifest$files$object_key)
    logical_path <- manifest$files$path[[source_row]]
    source_path <- if (logical_path == "publicacion.rds") {
      file.path(scratch, "publicacion.rds")
    } else {
      file.path(source, logical_path)
    }
    rf_store_put(store, item$object_key, source_path)
    check <- rf_store_get(store, item$object_key,
      file.path(scratch, "verify_object"))
    if (rf_app_sha256_file(check) != item$sha256 ||
        file.info(check)$size != item$bytes) {
      stop("Integridad incorrecta al publicar objeto app")
    }
    objects_new <- objects_new + 1L
    bytes_new <- bytes_new + item$bytes
    if (objects_new >= fail_after) {
      stop("Fallo de publicacion app inyectado antes del manifiesto")
    }
  }

  rf_store_put(store, manifest_key, manifest_path)
  list(status = "publicada", publication_id = id,
    manifest_sha256 = manifest_sha256,
    objects_total = nrow(unique_files), objects_new = objects_new,
    objects_reused = nrow(unique_files) - objects_new,
    bytes_new = bytes_new,
    bytes_referenced = sum(unique_files$bytes),
    manifest_bytes = as.numeric(file.info(manifest_path)$size))
}

rf_app_shared_pointer <- function(id, manifest_sha256, path) {
  rf_write_json(list(
    contract_version = rf_app_shared_contract(),
    publication_id = rf_version_id(id),
    manifest_key = rf_app_shared_manifest_key(id),
    manifest_sha256 = manifest_sha256
  ), path)
}

rf_activate_shared_app_version <- function(store, id, cache,
    fail_before_pointer = FALSE) {
  if (store$backend == "local") {
    lock <- file.path(store$root, ".shared_publication_lock")
    if (!dir.create(lock, showWarnings = FALSE)) {
      stop("Publicacion compartida local bloqueada")
    }
    on.exit(unlink(lock, recursive = TRUE), add = TRUE)
  }
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  loaded <- rf_read_app_shared_manifest(store, id,
    file.path(cache, "manifest"))
  available <- rf_store_list(store, "objects/")
  missing <- setdiff(unique(loaded$manifest$files$object_key), available)
  if (length(missing)) stop("Faltan objetos para activar la publicacion app")

  scratch <- tempfile("rf_app_pointer_", tmpdir = cache)
  dir.create(scratch)
  on.exit(unlink(scratch, recursive = TRUE), add = TRUE)
  if (rf_store_has(store, "current.json")) {
    current <- rf_store_get(store, "current.json",
      file.path(scratch, "previous.json"))
    rf_store_put(store, "previous.json", current)
  }
  if (fail_before_pointer) {
    stop("Fallo de activacion inyectado; puntero app previo preservado")
  }
  pointer <- rf_app_shared_pointer(id, loaded$sha256,
    file.path(scratch, "current.json"))
  if (store$backend == "local") {
    target <- file.path(store$root, "current.json")
    stage <- file.path(store$root, "current.next.json")
    on.exit(unlink(stage), add = TRUE)
    if (!file.copy(pointer, stage, overwrite = TRUE)) {
      stop("No se pudo preparar el puntero compartido")
    }
    if (file.exists(target) && !file.remove(target)) {
      stop("No se pudo retirar el puntero compartido previo")
    }
    if (!file.rename(stage, target)) {
      stop("Fallo al activar el puntero compartido; restaurar previous.json")
    }
  } else {
    rf_store_put(store, "current.json", pointer)
  }
  invisible(id)
}

rf_restore_shared_app_publication <- function(store, cache) {
  previous <- rf_store_json(store, "previous.json")
  if (!identical(previous$contract_version, rf_app_shared_contract())) {
    stop("El puntero previo no pertenece al contrato compartido")
  }
  rf_activate_shared_app_version(store, previous$publication_id, cache)
}

rf_open_shared_app_publication <- function(store, cache, id = NULL) {
  pointer <- if (is.null(id)) rf_store_json(store, "current.json") else NULL
  if (is.null(id)) {
    if (!identical(pointer$contract_version, rf_app_shared_contract())) {
      stop("Puntero app compartido incompatible")
    }
    id <- pointer$publication_id
  }
  expected_sha256 <- if (is.null(pointer)) NULL else pointer$manifest_sha256
  loaded <- rf_read_app_shared_manifest(store, id,
    file.path(cache, "manifest"), expected_sha256)
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  root <- tempfile(paste0(id, "_"), tmpdir = cache)
  dir.create(root)
  inventory <- list(
    contract = rf_app_shared_contract(),
    publication_id = id,
    status = "ready",
    operational_day = loaded$manifest$operational_day,
    files = loaded$manifest$files,
    history_days = loaded$manifest$history_days
  )
  view <- list(id = id, inventory = inventory, manifest = loaded$manifest,
    root = root, store = store, contract = rf_app_shared_contract())
  rf_fetch_shared_app_files(view, "publicacion.rds")
  publication <- readRDS(file.path(root, "publicacion.rds"))
  if (!identical(publication$status, "ready") ||
      !identical(publication$publication_id, id)) {
    stop("Publicacion app compartida no ready")
  }
  view
}

rf_fetch_shared_app_files <- function(view, paths) {
  files <- view$manifest$files
  if (length(setdiff(paths, files$path))) {
    stop("Objeto no declarado en manifiesto app compartido")
  }
  for (logical_path in paths) {
    item <- files[match(logical_path, files$path), ]
    destination <- file.path(view$root, logical_path)
    valid <- file.exists(destination) &&
      file.info(destination)$size == item$bytes &&
      rf_app_sha256_file(destination) == item$sha256
    if (!valid) {
      rf_store_get(view$store, item$object_key, destination)
      if (file.info(destination)$size != item$bytes ||
          rf_app_sha256_file(destination) != item$sha256) {
        stop("Checksum incorrecto para objeto app compartido")
      }
    }
  }
  invisible(view$root)
}

# Compatibilidad de lectura durante la transicion. El escritor nuevo siempre
# usa el contrato compartido; el lector aun puede abrir un current legacy.
rf_open_app_publication <- function(store, cache, id = NULL) {
  if (!is.null(id)) {
    if (rf_store_has(store, rf_app_shared_manifest_key(id))) {
      return(rf_open_shared_app_publication(store, cache, id))
    }
    return(rf_open_publication(store, cache, id))
  }
  pointer <- rf_store_json(store, "current.json")
  if (identical(pointer$contract_version, rf_app_shared_contract())) {
    return(rf_open_shared_app_publication(store, cache))
  }
  rf_open_publication(store, cache)
}

rf_fetch_app_files <- function(view, paths) {
  if (identical(view$contract, rf_app_shared_contract())) {
    return(rf_fetch_shared_app_files(view, paths))
  }
  rf_fetch_files(view, paths)
}
