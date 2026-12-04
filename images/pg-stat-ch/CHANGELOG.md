# pg-stat-ch changelog

## 0.2.2 — 2026-12-04

- pg_stat_ch v0.4.3: crash and memory-safety fixes. Capturing a PostgreSQL
  error no longer crashes the backend, the queue lock is cleaned up and sizes
  are checked, allocations larger than `MaxAllocHugeSize` no longer longjmp out
  of the client, and stray NULs are stripped from exported strings. GUCs and
  the extension SQL (0.4) are unchanged.

## 0.2.1 — 2026-11-12

- pg_stat_ch v0.4.2: internal changes only. The worker appends events straight
  to the export sink instead of copying them through a dequeue buffer, and DSA
  strings drop their headers. GUCs and the extension SQL (0.4) are unchanged.

## 0.2.0 — 2026-11-10

- pg_stat_ch v0.4.1. Fixes a double free when an interrupted dequeue is
  retried, clamps `batch_max` to `queue_capacity`, and decodes ZSTD responses
  from ClickHouse, so the writer no longer needs an LZ4-only profile. Adds the
  `pg_stat_ch.track_labels` GUC (sqlcommenter labels, off by default; needs a
  `labels` column in `events_raw` before it is turned on). The control file
  stays at `default_version = '0.4'`: no `ALTER EXTENSION` step.

## 0.1.0 — 2026-10-13

- First image: pg_stat_ch v0.4.0 for PostgreSQL 18 (amd64 + arm64) from the
  upstream release tarballs, laid out as a CloudNativePG image-volume extension
  and `ldd`-checked against `postgresql:18.6-system-trixie`.
