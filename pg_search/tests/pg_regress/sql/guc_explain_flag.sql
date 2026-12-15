-- Every paradedb.* and pdb.* setting that can change how a query plans or runs
-- is flagged GUC_EXPLAIN, so EXPLAIN (SETTINGS) and auto_explain.log_settings
-- report it when it differs from its default. The settings listed below are
-- deliberately left unflagged: they only affect index builds, writes or DDL,
-- only control logging or display, only raise an error when a limit is
-- exceeded, or are not read. A new setting must either be flagged or be added
-- to this list. paradedb.mpp_test_panic_in_worker only exists in debug builds.

CREATE EXTENSION IF NOT EXISTS pg_search;

SELECT name
FROM pg_settings
WHERE (name LIKE 'paradedb.%' OR name LIKE 'pdb.%')
  AND name <> 'paradedb.mpp_test_panic_in_worker'
  AND NOT ('EXPLAIN' = ANY (pg_settings_get_flags(name)))
ORDER BY name;

SET paradedb.max_scan_levels = 1;
SET paradedb.vector_adaptive_probing = off;
EXPLAIN (COSTS OFF, SETTINGS) SELECT 1;
RESET paradedb.max_scan_levels;
RESET paradedb.vector_adaptive_probing;
