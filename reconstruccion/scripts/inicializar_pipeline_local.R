# Inicializa y coteja el almacen local de crudos desde los Parquet originales.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

args <- commandArgs(trailingOnly = TRUE)
if (!length(args) %in% c(5L, 6L)) {
  stop(paste("Uso: inicializar_pipeline_local.R <com_original> <levante_original>",
    "<referencia_com> <referencia_levante> <salida_aislada> [delivery_id]"))
}
delivery_id <- if (length(args) == 6L) args[[6L]] else "bootstrap_20260915"
result <- rf_bootstrap_local(args[[1L]], args[[2L]], args[[3L]], args[[4L]],
  args[[5L]], delivery_id)

cat("T2_BOOTSTRAP_LOCAL_OK: delivery=", result$delivery_id,
  " meses=", length(result$months),
  " filas_com=", result$totals[["com"]],
  " filas_levante=", result$totals[["levante"]],
  " archivo=", result$archive_status,
  " reconciliacion=", result$reconcile_status,
  " salida=", result$output_root, "\n", sep = "")
