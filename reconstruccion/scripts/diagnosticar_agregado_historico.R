# Compara el corte A0/P3 diario contra el construido con contexto de bloque.
# No publica, activa ni calcula COM/ZL.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_modelo_agregado.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/registro/registro_referencias_agregado.R"))
source(file.path(root, "R/features/agregado_receta.R"))
source(file.path(root, "R/modelos/agregado_a0_p3.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))
source(file.path(root, "R/operacion/pipeline_operativo.R"))
source(file.path(root, "R/publicacion/historico_bloques.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1L) {
  stop("Uso: diagnosticar_agregado_historico.R <dia>")
}
day <- as.Date(args[[1L]])
config <- rf_config(root)
store <- rf_store(config, "archive",
  rf_pipeline_local_path(config, "PIPELINE_LOCAL_ROOT"))
cache <- tempfile("diagnostico_agregado_",
  tmpdir = config$values[["RF_RUNTIME_PATH"]])
dir.create(cache, recursive = TRUE)

processed <- rf_processed_current(store)
model <- rf_read_active_aggregate_model(store, file.path(cache, "modelo"))
references <- rf_read_aggregate_references(store, file.path(cache, "referencias"))
columns <- rf_aggregate_source_columns()
calendar <- list(train = integer(), valid = integer(), test = integer())

daily_source <- rf_read_aggregate_context(store, processed, day,
  file.path(cache, "diario"))
daily_prepared <- rf_build_aggregate(daily_source, references$geography,
  calendar, references$holidays, include_outside_split = TRUE)
daily_base <- daily_prepared$p3_base[
  dia_objetivo == data.table::as.IDate(day)
]

block_from <- as.Date("2026-05-25")
block_source <- rf_read_historic_features(store, processed,
  block_from - 130L, day, columns, file.path(cache, "bloque"))
block_source <- block_source[cluster_existente_dia == TRUE]
block_prepared <- rf_build_aggregate(block_source, references$geography,
  calendar, references$holidays, include_outside_split = TRUE,
  context_days = 130L)
anchor <- rf_historic_aggregate_anchor(block_source, references$geography,
  block_from, day)
block_base <- block_prepared$p3_base[
  dia_objetivo == data.table::as.IDate(day)
][anchor, on = c("dia_objetivo", "barrio", "segmento"), nomatch = 0]

keys <- c("dia_objetivo", "barrio", "segmento")
columns_compare <- c("n_clusters", "media_tiempo_levante", "rms_q_7",
  "rms_w_7", "delta_q_7_60", "es_feriado")
comparison <- merge(
  daily_base[, c(keys, columns_compare), with = FALSE],
  block_base[, c(keys, columns_compare), with = FALSE],
  by = keys, all = TRUE, suffixes = c("_daily", "_block")
)
missing_daily <- sum(is.na(comparison$n_clusters_daily))
missing_block <- sum(is.na(comparison$n_clusters_block))
differences <- vapply(columns_compare, function(column) {
  left <- comparison[[paste0(column, "_daily")]]
  right <- comparison[[paste0(column, "_block")]]
  max(abs(left - right), na.rm = TRUE)
}, numeric(1))

cat("AGREGADO_HISTORICO_DIAGNOSTICO",
  " daily_rows=", nrow(daily_base),
  " block_rows=", nrow(block_base),
  " missing_daily=", missing_daily,
  " missing_block=", missing_block,
  " diffs=", paste(names(differences), format(differences,
    scientific = TRUE), sep = ":", collapse = ","),
  "\n", sep = "")

unlink(cache, recursive = TRUE)
