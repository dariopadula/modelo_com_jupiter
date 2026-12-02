# Convierte un derivados.rds legado a tablas Parquet particionadas por mes.

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: convertir_derivados_parquet.R <derivados.rds> <salida_nueva>")
}

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
entrada <- normalizePath(args[[1L]], winslash = "/", mustWork = TRUE)
salida <- args[[2L]]
source(file.path(root, "R/acceso/derivados_parquet.R"))
derivados <- readRDS(entrada)
rf_write_derivados_parquet(derivados, salida)

cat("PARQUET_DERIVADOS_OK salida=", salida, "\n", sep = "")
