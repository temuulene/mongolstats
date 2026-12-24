## PXWeb client for data.1212.mn

.px_base_url <- function() {
  getOption("mongolstats.px_base_url", default = "https://data.1212.mn/api/v1")
}

.px_lang <- function() {
  lng <- getOption("mongolstats.lang", default = "en")
  # Validated here too because options() bypasses nso_options(); silently
  # falling back to English would return the wrong language's labels.
  .nso_check_option("mongolstats.lang", lng)
  lng
}

.px_db <- function() {
  getOption("mongolstats.px_db", default = "NSO")
}

.px_url <- function(..., lang = .px_lang(), db = .px_db()) {
  segs <- unlist(list(...), recursive = TRUE, use.names = FALSE)
  parts <- c(.px_base_url(), lang, db, segs)
  parts <- vapply(
    parts,
    function(p) gsub("^/+|/+$", "", as.character(p)),
    character(1)
  )
  if (length(parts) > 1) {
    parts[-1] <- vapply(parts[-1], curl::curl_escape, character(1))
  }
  paste(parts, collapse = "/")
}

#' List PXWeb children under a path
#' @param paths Character vector of path segments.
#' @param lang Language code ("en" or "mn").
#' @return A data frame of child items with columns `id`, `type`, `text`.
#' @keywords internal
#' @noRd
.px_list <- function(paths = character(), lang = .px_lang()) {
  url <- do.call(.px_url, as.list(c(paths, lang = lang)))
  res <- .nso_perform(.nso_request(url))
  txt <- .px_strip_bom(httr2::resp_body_string(res))
  jsonlite::parse_json(txt, simplifyVector = TRUE)
}

#' Get PXWeb table metadata
#' @param paths Character vector of path segments.
#' @param table Table filename (e.g., "DT_NSO_0300_001V2.px").
#' @param lang Language code ("en" or "mn").
#' @return A list of table metadata including title and variables.
#' @keywords internal
#' @noRd
.px_meta <- function(paths, table, lang = .px_lang()) {
  url <- .px_url(paths, table, lang = lang)
  res <- .nso_perform(.nso_request(url))
  txt <- .px_strip_bom(httr2::resp_body_string(res))
  meta <- jsonlite::parse_json(txt, simplifyVector = FALSE)
  # A valid response also carries the session cookie that data queries need
  .px_keep_session_cookie(res, lang)
  meta
}

# Evaluate `code`, requesting each table's metadata at most once. Every
# request waits its turn in the shared schedule, and fetching labelled data
# reads the same metadata for the selections and again for the labels. Use it
# around one fetch only: a new period shifts the positional time codes, so
# metadata must not outlive the data it describes.
.px_reuse_meta <- function(code) {
  if (is.null(.mongolstats_px_env$meta_in_use)) {
    .mongolstats_px_env$meta_in_use <- new.env(parent = emptyenv())
    on.exit(.mongolstats_px_env$meta_in_use <- NULL, add = TRUE)
  }
  force(code)
}

# Internal cached wrappers
.px_list_cached <- function(paths = character(), lang = .px_lang()) {
  if (
    isTRUE(.mongolstats_cache_env$enabled) &&
      !is.null(.mongolstats_cache_env$px_list_memo)
  ) {
    .mongolstats_cache_env$px_list_memo(paths, lang, .px_base_url(), .px_db())
  } else {
    .px_list(paths, lang)
  }
}

.px_meta_cached <- function(paths, table, lang = .px_lang()) {
  in_use <- .mongolstats_px_env$meta_in_use
  if (is.null(in_use)) {
    return(.px_meta_stored(paths, table, lang))
  }
  key <- paste(c(.px_base_url(), .px_db(), lang, paths, table), collapse = "\r")
  if (is.null(in_use[[key]])) {
    in_use[[key]] <- .px_meta_stored(paths, table, lang)
  }
  in_use[[key]]
}

# Table metadata from the disk cache when it is enabled, else the server.
.px_meta_stored <- function(paths, table, lang) {
  if (
    isTRUE(.mongolstats_cache_env$enabled) &&
      !is.null(.mongolstats_cache_env$px_meta_memo)
  ) {
    .mongolstats_cache_env$px_meta_memo(
      paths, table, lang, .px_base_url(), .px_db()
    )
  } else {
    .px_meta(paths, table, lang)
  }
}

## Note: .px_strip_bom, .px_first_nonempty, and .px_chr are defined in aaa_px_helpers.R
