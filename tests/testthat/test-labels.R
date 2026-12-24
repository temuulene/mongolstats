# .px_add_labels() attaches labels by dimension *code*, not display text:
# data columns carry the fetch-language text ("Sex") while both languages
# share the code ("Хүйс"), so mn labels must be routed through the code map.

fake_meta <- function(lang) {
  sex_texts <- if (lang == "en") list("Total", "Male") else list("Бүгд", "Эрэгтэй")
  year_texts <- list("2023", "2024")
  list(variables = list(
    list(
      code = "Хүйс",
      text = if (lang == "en") "Sex" else "Хүйс",
      values = list("0", "1"),
      valueTexts = sex_texts
    ),
    list(
      code = "Он",
      text = if (lang == "en") "Year" else "Он",
      values = list("21", "22"),
      valueTexts = year_texts
    )
  ))
}

with_fake_meta <- function() {
  testthat::local_mocked_bindings(
    .px_resolve_table = function(tbl_id, ...) {
      list(px_file = "T.px", row = NULL, paths = character())
    },
    .px_meta_cached = function(paths, table, lang = .px_lang()) fake_meta(lang),
    .package = "mongolstats",
    .env = parent.frame()
  )
}

test_that("labels = 'mn' attaches Mongolian labels to English-named columns", {
  with_fake_meta()
  # nso_px_data() has already replaced the time codes with their labels
  df <- tibble::tibble(Sex = c("0", "1"), Year = c("2023", "2024"), value = c(1, 2))
  out <- .px_add_labels(df, "T", which = "mn")
  expect_equal(out$Sex_mn, c("Бүгд", "Эрэгтэй"))
  expect_equal(out$Year_mn, c("2023", "2024"))
  expect_false("Sex_en" %in% names(out))
})

test_that("labels = 'both' attaches both languages", {
  with_fake_meta()
  df <- tibble::tibble(Sex = c("1", "0"), value = c(1, 2))
  out <- .px_add_labels(df, "T", which = "both")
  expect_equal(out$Sex_en, c("Male", "Total"))
  expect_equal(out$Sex_mn, c("Эрэгтэй", "Бүгд"))
})

test_that("labels = 'en' works when data was fetched in Mongolian", {
  with_fake_meta()
  old <- options(mongolstats.lang = "mn")
  on.exit(options(old), add = TRUE)
  # With lang = "mn" the data columns carry the Mongolian display text
  df <- tibble::tibble(
    "Хүйс" = c("0", "1"),
    value = c(1, 2)
  )
  out <- .px_add_labels(df, "T", which = "en")
  expect_equal(out[["Хүйс_en"]], c("Total", "Male"))
})

test_that("mismatched code/label lengths are skipped, not an error", {
  testthat::local_mocked_bindings(
    .px_resolve_table = function(tbl_id, ...) {
      list(px_file = "T.px", row = NULL, paths = character())
    },
    .px_meta_cached = function(paths, table, lang = .px_lang()) {
      list(variables = list(list(
        code = "X",
        text = "X",
        values = list("0", "1"),
        valueTexts = list("only-one")
      )))
    },
    .package = "mongolstats"
  )
  df <- tibble::tibble(X = c("0", "1"), value = c(1, 2))
  out <- .px_add_labels(df, "T", which = "en")
  expect_identical(out, df)
})

test_that("labels = 'both' attaches mn labels with recorded metadata", {
  with_px_fixtures("px_meta", {
    # Codes "0" = Total in both languages for DT_NSO_0300_001V2
    df <- tibble::tibble(
      Sex = "0", Age = "0", Year = "1",
      value = 3448838
    )
    out <- .px_add_labels(df, "DT_NSO_0300_001V2", which = "both")
    expect_true(all(c("Sex_en", "Sex_mn", "Year_en", "Year_mn") %in% names(out)))
    expect_false(any(is.na(out$Sex_mn)))
    expect_equal(out$Sex_en, "Total")
  })
})

test_that("nso_itms_detail() joins Mongolian labels on the dimension code", {
  with_fake_meta()
  d <- nso_itms_detail("T")
  mn <- fake_meta("mn")$variables
  expect_equal(d$field, c("Sex", "Sex", "Year", "Year"))
  expect_equal(d$scr_mn, unlist(c(mn[[1]]$valueTexts, mn[[2]]$valueTexts)))
})

# Two dimensions share a display name, and the Mongolian metadata repeats a
# code in one dimension and misses a label in another.
with_awkward_meta <- function(env = parent.frame()) {
  dimension <- function(code, text, values, labels) {
    list(code = code, text = text, values = as.list(values), valueTexts = as.list(labels))
  }
  en <- list(title = "T", variables = list(
    dimension("A", "Indicator", c("0", "1"), c("Births", "Deaths")),
    dimension("B", "Indicator", c("0", "1"), c("Urban", "Rural")),
    dimension("Y", "Year", c("0", "1"), c("2024", "2023"))
  ))
  mn <- en
  mn$variables[[2]] <- dimension("B", "Indicator", c("0", "0", "1"), c("u", "u2", "r"))
  mn$variables[[3]]$valueTexts <- list("2024")
  testthat::local_mocked_bindings(
    .px_table_meta = function(tbl_id, lang = "en", ...) {
      list(
        meta = if (lang == "en") en else mn, px_file = "T.px", paths = "x",
        row = tibble::tibble(px_path = "x", px_file = "T.px")
      )
    },
    .px_session_cookie = function(...) NULL,
    .px_post = function(tbl_id, paths, px_file, body, ...) {
      keys <- expand.grid(
        lapply(body$query, function(q) unclass(q$selection$values)),
        stringsAsFactors = FALSE
      )
      list(
        columns = c(
          lapply(en$variables, function(v) list(code = v$code, text = v$text, type = "d")),
          list(list(code = "v", text = "v", type = "c"))
        ),
        data = lapply(seq_len(nrow(keys)), function(i) {
          list(key = unname(as.list(keys[i, ])), values = list(as.character(i)))
        })
      )
    },
    .package = "mongolstats",
    .env = env
  )
}

test_that("dimensions that share a display name get their own labels", {
  with_awkward_meta()
  out <- nso_data("T", list(Year = "2024"), labels = "en")
  expect_equal(out$Indicator_en, unname(c("0" = "Births", "1" = "Deaths")[out$Indicator]))
  expect_equal(out$Indicator.1_en, unname(c("0" = "Urban", "1" = "Rural")[out$Indicator.1]))
})

test_that("nso_variables() keeps one row per value when metadata is irregular", {
  with_awkward_meta()
  out <- nso_variables("T")
  expect_named(out, c("field", "itm_id", "scr_eng", "scr_mn", "px_path", "px_file"))
  expect_equal(out$scr_eng, c("Births", "Deaths", "Urban", "Rural", "2024", "2023"))
  expect_equal(out$scr_mn, c("Births", "Deaths", "u", "r", NA, NA))

  # A repeated code keeps its own English label
  withr::local_options(mongolstats.lang = "en")
  local_mocked_bindings(.px_table_meta = function(...) {
    list(
      meta = list(variables = list(list(
        code = "B", text = "B", values = list("0", "0", "1"), valueTexts = list("u", "u2", "r")
      ))),
      row = tibble::tibble(px_path = "x", px_file = "T.px")
    )
  })
  expect_equal(nso_variables("T")$scr_eng, c("u", "u2", "r"))

  # English labels that do not align with their codes are missing too
  local_mocked_bindings(.px_table_meta = function(...) {
    list(
      meta = list(variables = list(list(
        code = "B", text = "B", values = list("0", "1"), valueTexts = list("u")
      ))),
      row = tibble::tibble(px_path = "x", px_file = "T.px")
    )
  })
  expect_equal(nso_variables("T")$itm_id, c("0", "1"))
  expect_equal(nso_variables("T")$scr_eng, c(NA_character_, NA_character_))
})

test_that("a value selected by code and by label is requested once", {
  with_awkward_meta()
  withr::local_options(mongolstats.max_cells = 1)
  out <- nso_data("T", list(A = c("0", "Births"), B = "0", Year = "2024"))
  expect_equal(nrow(out), 1)
})
