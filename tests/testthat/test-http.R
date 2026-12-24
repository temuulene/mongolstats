# Error classes from the HTTP layer. Both tests run offline.

test_that("the default retry delay does not need stats on the search path", {
  withr::local_options(mongolstats.retry_backoff = NULL)
  backoff <- .nso_retry_backoff()
  environment(backoff) <- baseenv()
  delay <- rlang::as_function(backoff)(1L)
  expect_type(delay, "double")
  expect_gte(delay, 0.25)
  expect_lte(delay, 0.75)
})

test_that("network failures raise mongolstats_http_error, not offline error", {
  skip_on_cran()
  old <- options(
    mongolstats.px_base_url = "http://127.0.0.1:9/api/v1",
    mongolstats.retry_tries = 1L,
    mongolstats.timeout = 2
  )
  on.exit(options(old), add = TRUE)
  err <- tryCatch(.px_list(character(), lang = "en"), error = function(e) e)
  expect_s3_class(err, "mongolstats_http_error")
  expect_false(inherits(err, "mongolstats_offline_error"))
})

test_that("HTTP errors include the request URL", {
  skip_on_cran()
  old <- options(
    mongolstats.px_base_url = "http://127.0.0.1:9/api/v1",
    mongolstats.retry_tries = 1L,
    mongolstats.timeout = 2
  )
  on.exit(options(old), add = TRUE)
  err <- tryCatch(.px_list(character(), lang = "en"), error = function(e) e)
  expect_s3_class(err, "mongolstats_http_error")
  expect_match(conditionMessage(err), "127.0.0.1", fixed = TRUE)
})

test_that("verbose mode logs the request URL", {
  skip_on_cran()
  old <- options(
    mongolstats.px_base_url = "http://127.0.0.1:9/api/v1",
    mongolstats.verbose = TRUE,
    mongolstats.retry_tries = 1L,
    mongolstats.timeout = 2
  )
  on.exit(options(old), add = TRUE)
  expect_message(
    tryCatch(.px_list(character(), lang = "en"), error = function(e) NULL),
    "127.0.0.1"
  )
})

test_that("offline mode raises mongolstats_offline_error", {
  withr::local_options(mongolstats.offline = TRUE)
  expect_error(
    .px_list(character(), lang = "en"),
    class = "mongolstats_offline_error"
  )
})

test_that("upstream error text is not interpolated as a cli template", {
  local_mocked_bindings(
    req_perform = function(req, ...) stop("server said {oops}"),
    .package = "httr2"
  )
  err <- tryCatch(.px_list(character(), lang = "en"), error = function(e) e)
  expect_s3_class(err, "mongolstats_http_error")
  expect_match(conditionMessage(err), "server said {oops}", fixed = TRUE)
})

test_that("NSO request spacing has a one-second floor", {
  withr::local_options(mongolstats.request_interval = 0.01)
  expect_equal(.nso_request_interval(), 1)
  withr::local_options(mongolstats.request_interval = 2)
  expect_equal(.nso_request_interval(), 2)
  expect_true(.nso_is_nso_url("https://metadata.nso.mn/api/database"))
  expect_true(.nso_is_nso_url("https://data.1212.mn/api/v1/en"))
  expect_false(.nso_is_nso_url("https://metadata.nso.mn.example/api"))
  expect_false(.nso_is_nso_url("https://px/en/table.px"))
})

test_that("request reservations persist across scheduling calls", {
  directory <- withr::local_tempdir()
  now <- 100
  sleeps <- numeric()
  local_mocked_bindings(
    .nso_clock = function() now,
    .nso_sleep = function(seconds) {
      sleeps <<- c(sleeps, seconds)
      now <<- now + seconds
    }
  )
  .nso_rate_schedule(directory, 1)
  .nso_rate_schedule(directory, 1)
  .nso_rate_schedule(directory, 2)
  expect_equal(sleeps, c(1, 2))
  expect_equal(as.numeric(readLines(file.path(directory, "last-request"))), 103)
})

test_that("queued reservations are spaced without holding the lock", {
  directory <- withr::local_tempdir()
  local_mocked_bindings(.nso_clock = function() 100)
  # Workers that arrive together each get the next free slot
  expect_equal(.nso_rate_reserve(directory, 1), 100)
  expect_equal(.nso_rate_reserve(directory, 1), 101)
  expect_equal(.nso_rate_reserve(directory, 2), 103)
  # Long queues keep distinct slots
  writeLines("200", file.path(directory, "last-request"))
  expect_equal(.nso_rate_reserve(directory, 1), 201)
  # A reservation far in the future (clock moved back) is discarded
  writeLines("1e9", file.path(directory, "last-request"))
  expect_equal(.nso_rate_reserve(directory, 1), 101)
})

test_that("the scheduling lock is released before the transfer and its wait", {
  skip_if_not_installed("filelock")
  directory <- withr::local_tempdir()
  withr::local_options(mongolstats.rate_limit_dir = directory)
  writeLines(sprintf("%.6f", .nso_clock() + 30), file.path(directory, "last-request"))
  lock_free <- logical()
  check_lock <- function() {
    lock <- filelock::lock(file.path(directory, "requests.lock"), timeout = 0)
    lock_free <<- c(lock_free, !is.null(lock))
    if (!is.null(lock)) filelock::unlock(lock)
  }
  local_mocked_bindings(.nso_sleep = function(seconds) check_lock())
  local_mocked_bindings(
    req_perform = function(...) {
      signalCondition(structure(
        list(message = "attempt"),
        class = c("httr2_perform", "condition")
      ))
      check_lock()
      httr2::response(status_code = 200)
    },
    .package = "httr2"
  )
  .nso_perform(.nso_request("https://data.nso.mn/api/indicator"))
  expect_equal(lock_free, c(TRUE, TRUE))
})

test_that("each retry is scheduled and the request lock is released on error", {
  skip_if_not_installed("filelock")
  directory <- withr::local_tempdir()
  withr::local_options(mongolstats.rate_limit_dir = directory)
  attempts <- 0L
  local_mocked_bindings(.nso_rate_schedule = function(...) {
    attempts <<- attempts + 1L
  })
  local_mocked_bindings(
    req_perform = function(...) {
      signalCondition(structure(
        list(message = "attempt"),
        class = c("httr2_perform", "condition")
      ))
      signalCondition(structure(
        list(message = "attempt"),
        class = c("httr2_perform", "condition")
      ))
      stop("unavailable")
    },
    .package = "httr2"
  )
  expect_error(
    .nso_perform(.nso_request("https://data.nso.mn/api/indicator")),
    class = "mongolstats_http_error"
  )
  expect_equal(attempts, 2L)
  lock <- filelock::lock(file.path(directory, "requests.lock"), timeout = 0)
  expect_false(is.null(lock))
  filelock::unlock(lock)
})

test_that("offline requests do not create scheduling files", {
  directory <- file.path(tempdir(), paste0("request-offline-", Sys.getpid()))
  withr::local_options(
    mongolstats.offline = TRUE,
    mongolstats.rate_limit_dir = directory
  )
  expect_error(
    .nso_perform(.nso_request("https://metadata.nso.mn/api/database")),
    class = "mongolstats_offline_error"
  )
  expect_false(dir.exists(directory))
})

test_that("fixture hosts avoid the shared scheduler", {
  local_mocked_bindings(.nso_with_request_lock = function(...) {
    stop("unexpected lock")
  })
  local_mocked_bindings(
    req_perform = function(...) "fixture",
    .package = "httr2"
  )
  expect_identical(
    .nso_perform(.nso_request("https://px/en/table.px")),
    "fixture"
  )
})

test_that("NSO redirects are performed and scheduled separately", {
  skip_if_not_installed("filelock")
  withr::local_options(mongolstats.rate_limit_dir = withr::local_tempdir())
  attempts <- 0L
  requests <- list()
  local_mocked_bindings(.nso_rate_schedule = function(...) {
    attempts <<- attempts + 1L
  })
  local_mocked_bindings(
    req_perform = function(req, ...) {
      requests[[length(requests) + 1L]] <<- req
      signalCondition(structure(
        list(message = "attempt"),
        class = c("httr2_perform", "condition")
      ))
      if (length(requests) == 1L) {
        httr2::response(
          status_code = 303,
          headers = list(location = "/api/new")
        )
      } else {
        httr2::response(status_code = 200)
      }
    },
    .package = "httr2"
  )
  req <- .nso_request("https://data.nso.mn/api/old") |>
    httr2::req_body_json(list(query = "value"))
  response <- .nso_perform(req)
  expect_equal(httr2::resp_status(response), 200)
  expect_equal(attempts, 2L)
  expect_false(requests[[1]]$options$followlocation)
  expect_identical(requests[[2]]$url, "https://data.nso.mn/api/new")
  expect_identical(requests[[2]]$method, "GET")
  expect_null(requests[[2]]$body)
})

test_that("redirects cannot disclose NSO credentials to another service", {
  skip_if_not_installed("filelock")
  withr::local_options(mongolstats.rate_limit_dir = withr::local_tempdir())
  local_mocked_bindings(
    req_perform = function(req, ...) {
      httr2::response(
        status_code = 307,
        headers = list(location = "https://other.example/path")
      )
    },
    .package = "httr2"
  )
  expect_error(
    .nso_perform(.nso_request("https://data.nso.mn/api/old")),
    "outside the NSO services"
  )
})

test_that("cross-host NSO redirects drop sensitive headers and retain 307 bodies", {
  skip_if_not_installed("filelock")
  withr::local_options(mongolstats.rate_limit_dir = withr::local_tempdir())
  requests <- list()
  local_mocked_bindings(
    req_perform = function(req, ...) {
      requests[[length(requests) + 1L]] <<- req
      if (length(requests) == 1L) {
        httr2::response(
          status_code = 307,
          headers = list(location = "https://metadata.nso.mn/api/new")
        )
      } else {
        httr2::response(status_code = 200)
      }
    },
    .package = "httr2"
  )
  req <- .nso_request("https://data.nso.mn/api/old") |>
    httr2::req_body_json(list(query = "value")) |>
    httr2::req_headers(Cookie = "session=private", Authorization = "private")
  .nso_perform(req)
  expect_null(requests[[2]]$headers$Cookie)
  expect_null(requests[[2]]$headers$Authorization)
  expect_identical(requests[[2]]$body, requests[[1]]$body)
})

test_that("request lock waiting is bounded by the validated timeout", {
  skip_if_not_installed("filelock")
  withr::local_options(mongolstats.timeout = 2)
  observed <- NULL
  local_mocked_bindings(
    lock = function(path, timeout, ...) {
      observed <<- timeout
      NULL
    },
    .package = "filelock"
  )
  expect_error(
    .nso_with_request_lock(TRUE, withr::local_tempdir()),
    "scheduling lock"
  )
  expect_equal(observed, 2000)
})

test_that("absolute NSO domain names retain scheduling and redirect protection", {
  expect_true(.nso_is_nso_url("https://data.nso.mn./api/indicator"))
  expect_true(.nso_is_nso_url("https://DATA.1212.MN.:443/api/v1/en/"))
  expect_false(.nso_is_nso_url("https://data.nso.mn.example./api/indicator"))
  skip_if_not_installed("filelock")
  withr::local_options(mongolstats.rate_limit_dir = withr::local_tempdir())
  attempts <- 0L
  local_mocked_bindings(.nso_rate_schedule = function(...) {
    attempts <<- attempts + 1L
  })
  local_mocked_bindings(
    req_perform = function(req, ...) {
      signalCondition(structure(
        list(message = "attempt"),
        class = c("httr2_perform", "condition")
      ))
      httr2::response(status_code = 200)
    },
    .package = "httr2"
  )
  expect_equal(
    httr2::resp_status(.nso_perform(.nso_request(
      "https://data.nso.mn./api/indicator"
    ))),
    200
  )
  expect_equal(attempts, 1L)
})

# Answers metadata and data requests for a two-dimension table and records
# each request as "<method> <language>".
local_table_server <- function(env = parent.frame()) {
  sent <- new.env()
  sent$log <- character()
  sent$cookies <- character()
  old <- as.list(.mongolstats_px_env)[c("idx", "cookies")]
  .mongolstats_px_env$cookies <- NULL
  .mongolstats_px_env$idx <- tibble::tibble(
    px_path = "A", px_file = c("T1.px", "T2.px"), tbl_id = c("T1", "T2"),
    tbl_eng_nm = c("One", "Two"), tbl_nm = NA_character_
  )
  withr::defer(
    {
      .mongolstats_px_env$idx <- old$idx
      .mongolstats_px_env$cookies <- old$cookies
    },
    envir = env
  )
  dimension <- function(code, values, labels) {
    list(code = code, text = code, values = values, valueTexts = labels)
  }
  testthat::local_mocked_bindings(
    .nso_perform = function(req, path = NULL) {
      post <- !is.null(req$body)
      lang <- if (grepl("/mn/", req$url, fixed = TRUE)) "mn" else "en"
      sent$log <- c(sent$log, paste(if (post) "POST" else "GET", lang))
      if (post) {
        sent$cookies <- c(sent$cookies, httr2::req_get_headers(req, "reveal")$Cookie)
      }
      body <- if (post) {
        list(
          columns = list(
            list(code = "Sex", text = "Sex", type = "d"),
            list(code = "Year", text = "Year", type = "d"),
            list(code = "v", text = "v", type = "c")
          ),
          data = list(list(key = list("0", "0"), values = list("5")))
        )
      } else {
        list(title = "One", variables = list(
          dimension("Sex", list("0", "1"), list("Male", "Female")),
          dimension("Year", list("0", "1"), list("2024", "2023"))
        ))
      }
      httr2::response_json(headers = list(`Set-Cookie` = "rxid=abc; path=/"), body = body)
    },
    .package = "mongolstats", .env = env
  )
  sent
}

test_that("a labelled fetch requests each table description once", {
  sent <- local_table_server()
  out <- nso_data(
    "T1", list(Sex = "Male", Year = nso_latest_periods("T1")),
    labels = "both"
  )
  expect_equal(out$Sex_en, "Male")
  expect_equal(out$Year, "2024")
  expect_equal(sent$log, c("GET en", "POST en", "GET mn"))
  # The description's cookie is sent with the data query
  expect_equal(sent$cookies, "rxid=abc")
})

test_that("table descriptions are not kept between calls", {
  sent <- local_table_server()
  nso_data("T1", list(Year = "2024"))
  nso_data("T1", list(Year = "2024"))
  expect_equal(sent$log, rep(c("GET en", "POST en"), 2))
  expect_null(.mongolstats_px_env$meta_in_use)
  expect_error(nso_data("T1", list(Year = "1800")), class = "mongolstats_selection_error")
  expect_null(.mongolstats_px_env$meta_in_use)
})

test_that("nso_package() reads a fresh description for every request", {
  sent <- local_table_server()
  request <- function(id) list(tbl_id = id, selections = list(Year = "2024"))
  out <- nso_package(list(request("T1"), request("T1"), request("T2")), labels = "en")
  expect_equal(out$tbl_id, c("T1", "T1", "T2"))
  expect_equal(sent$log, rep(c("GET en", "POST en"), 3))
})

test_that("an unreadable table description leaves no session cookie behind", {
  sent <- local_table_server()
  local_mocked_bindings(.nso_perform = function(...) httr2::response(body = charToRaw("<html>")))
  expect_error(.px_meta("A", "T1.px", "en"))
  expect_null(.mongolstats_px_env$cookies)
})

test_that("the session cookie is requested only when no response has set it", {
  # With the disk cache on, a description can arrive without a response
  sent <- local_table_server()
  expect_equal(.px_session_cookie("A", "T1.px", "en"), "rxid=abc")
  expect_equal(.px_session_cookie("A", "T1.px", "en"), "rxid=abc")
  expect_equal(sent$log, "GET en")
})

test_that("a server without session cookies is asked once", {
  local_table_server()
  asked <- 0
  local_mocked_bindings(.nso_perform = function(...) {
    asked <<- asked + 1
    httr2::response(body = charToRaw("{}"))
  })
  expect_null(.px_session_cookie("A", "T1.px", "en"))
  expect_null(.px_session_cookie("A", "T1.px", "en"))
  expect_equal(asked, 1)
})

test_that("a failed cookie request is tried again on the next fetch", {
  local_table_server()
  asked <- 0
  local_mocked_bindings(.nso_perform = function(...) {
    asked <<- asked + 1
    cli::cli_abort("unavailable", class = "mongolstats_http_error")
  })
  expect_null(.px_session_cookie("A", "T1.px", "en"))
  expect_null(.px_session_cookie("A", "T1.px", "en"))
  expect_equal(asked, 2)
})

test_that("a rejected query reports the server's reason and drops the cookie", {
  sent <- local_table_server()
  answer <- .nso_perform
  local_mocked_bindings(.nso_perform = function(req, path = NULL) {
    if (is.null(req$body)) {
      return(answer(req))
    }
    sent$log <- c(sent$log, "rejected")
    cli::cli_abort(
      "mongolstats HTTP error.",
      class = "mongolstats_http_error", status = 400L,
      parent = structure(
        class = c("httr2_http", "error", "condition"),
        list(
          message = "HTTP 400", call = NULL,
          resp = httr2::response(400, body = charToRaw("Too many {values}"))
        )
      )
    )
  })
  err <- expect_error(
    nso_data("T1", list(Year = "2024")), "Too many {values}",
    fixed = TRUE, class = "mongolstats_http_error"
  )
  expect_equal(err$status, 400L)
  # Both forms of the address are tried
  expect_equal(sent$log, c("GET en", "rejected", "rejected"))
  expect_null(.mongolstats_px_env$cookies[[.px_cookie_key("en")]])
})
