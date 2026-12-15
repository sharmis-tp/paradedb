-- Every paradedb.* and pdb.* GUC that changes how a query plans or runs is
-- flagged GUC_EXPLAIN, so EXPLAIN (SETTINGS) and auto_explain.log_settings
-- report it whenever it differs from its default.
--
-- This lists the GUCs that do NOT carry the flag: ones that only affect index
-- builds, writes or DDL, only control logging or display, only raise an error
-- when a limit is exceeded, are not read by anything, or are fixed at server
-- start. A new GUC must either be flagged with GucFlags::EXPLAIN or be added
-- to the expected output here. mpp_test_panic_in_worker only exists in debug
-- builds, so it is skipped.
CREATE EXTENSION IF NOT EXISTS pg_search;

SELECT name
FROM pg_settings
WHERE (name LIKE 'paradedb.%' OR name LIKE 'pdb.%')
  AND name <> 'paradedb.mpp_test_panic_in_worker'
  AND NOT ('EXPLAIN' = ANY (pg_settings_get_flags(name)))
ORDER BY name;

-- A flagged GUC shows up in EXPLAIN (SETTINGS) once it differs from its default.
SET paradedb.max_scan_levels = 1;
SET paradedb.vector_adaptive_probing = off;
EXPLAIN (COSTS OFF, SETTINGS) SELECT 1;
RESET paradedb.max_scan_levels;
RESET paradedb.vector_adaptive_probing;
