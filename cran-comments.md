## Release

This updates the CRAN release 0.4.0 to 0.4.1. It fixes label, selection and
metadata handling, reduces the number of requests sent to the statistical
service, and reworks the vignettes; see NEWS.md. No functions were removed.

The package now bundles two unmodified Source Sans 3 font files (copyright
Adobe, SIL Open Font License 1.1) for its teaching plots. Adobe is listed with
the cph role, and the licence is in inst/fonts/LICENSE.md and inst/COPYRIGHTS.
The maintainer and the MIT software license are unchanged.

## Check results

Local Windows 11 x86_64, R 4.6.1, with CRAN mongolmaps 0.2.0:

0 errors | 0 warnings | 0 notes

The source archive was checked with --as-cran and remote incoming checks,
including the PDF reference manual, examples, tests and vignette rebuilding.

## Reverse dependencies

The only CRAN reverse dependency is mongolmaps (reverse Suggests), which has
the same maintainer. CRAN mongolmaps 0.2.0 was checked against this version and
showed no new problems.

## External services

Live API examples and integration tests are guarded off on CRAN. Core behavior
is tested with offline and recorded-response tests. The metadata homepage is
documented as verbatim text because the upstream certificate chain fails
validation on some Linux systems.
