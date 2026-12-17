-- Tantivy Aggregate Scan keeps the NULL group of a GROUP BY key apart from every real
-- value, and puts it where the ORDER BY of that sort key position asks for it (#7938).
--
-- Covers the regressions consolidated into #7938:
--   #6627: real BIGINT and FLOAT8 extrema must not merge with, or read as, the NULL group.
--   #7236: empty text and NULL stay distinct and in order under ASC/DESC x NULLS FIRST/LAST.
--   #7709: one JSON path grouped as text and as jsonb takes the NULL placement of each key.
-- and LIMIT over each of them, including the bucket cap that truncates before the scan
-- moves the NULL group into place.
--
-- Each case is compared with PostgreSQL's own plan (paradedb.enable_aggregate_custom_scan
-- off). Text keys use COLLATE "C" so the Aggregate Scan supplies the order itself.

SET paradedb.enable_aggregate_custom_scan TO on;
SET max_parallel_workers_per_gather = 0;

-- Runs `q` with and without the Aggregate Scan and reports whether the Aggregate Scan was
-- used, whether it supplied the order itself (no PostgreSQL Sort node above it), and whether
-- both runs returned the same rows in the same order.
CREATE FUNCTION null_bucket_check(q text)
RETURNS TABLE (aggregate_scan boolean, no_pg_sort boolean, matches_postgres boolean)
LANGUAGE plpgsql AS $$
DECLARE
    plan text := '';
    line text;
    rec record;
    pushed text := '';
    control text := '';
BEGIN
    PERFORM set_config('paradedb.enable_aggregate_custom_scan', 'on', true);
    FOR line IN EXECUTE 'EXPLAIN (COSTS OFF) ' || q LOOP
        plan := plan || line || E'\n';
    END LOOP;
    FOR rec IN EXECUTE q LOOP
        pushed := pushed || rec::text || ' ';
    END LOOP;
    PERFORM set_config('paradedb.enable_aggregate_custom_scan', 'off', true);
    FOR rec IN EXECUTE q LOOP
        control := control || rec::text || ' ';
    END LOOP;
    PERFORM set_config('paradedb.enable_aggregate_custom_scan', 'on', true);
    aggregate_scan := plan LIKE '%ParadeDB Aggregate Scan%';
    no_pg_sort := plan NOT LIKE '%Sort Key:%';
    matches_postgres := pushed = control;
    IF NOT matches_postgres THEN
        RAISE NOTICE 'Aggregate Scan: %', pushed;
        RAISE NOTICE 'PostgreSQL:     %', control;
    END IF;
    RETURN NEXT;
END;
$$;

-- =========================================
-- #6627: BIGINT and FLOAT8 extrema vs the NULL group
-- =========================================
CREATE TABLE null_bucket_numeric (id int PRIMARY KEY, i8 bigint, f8 float8, n int);
INSERT INTO null_bucket_numeric (id, i8, f8, n) VALUES
    (1, 10, 1.5, 1),
    (2, 9223372036854775807, 1.7976931348623157e308, 2),
    (3, -9223372036854775808, -1.7976931348623157e308, 3),
    (4, NULL, NULL, 4),
    (5, NULL, NULL, 5),
    (6, 10, 1.5, 6);
CREATE INDEX null_bucket_numeric_idx ON null_bucket_numeric
USING paradedb (id, i8, f8, n);

EXPLAIN (COSTS OFF)
SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8;

SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8;
SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8 ASC NULLS FIRST;
SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8 DESC;
SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8 DESC NULLS LAST;

SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY f8 ORDER BY f8;
SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY f8 ORDER BY f8 DESC;

-- Metrics of the NULL group and of the extrema stay apart too.
SELECT i8, SUM(n), MIN(n), MAX(n), COUNT(i8) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8;

SELECT * FROM null_bucket_check($q$
    SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY i8 ORDER BY i8 ASC NULLS LAST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY i8 ORDER BY i8 ASC NULLS FIRST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY i8 ORDER BY i8 DESC NULLS FIRST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY i8 ORDER BY i8 DESC NULLS LAST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY f8 ORDER BY f8 ASC NULLS LAST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY f8 ORDER BY f8 ASC NULLS FIRST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY f8 ORDER BY f8 DESC NULLS FIRST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY f8 ORDER BY f8 DESC NULLS LAST
$q$);

-- =========================================
-- #7236: empty text vs NULL under C collation
-- =========================================
CREATE TABLE null_bucket_text (id int PRIMARY KEY, s text COLLATE "C");
INSERT INTO null_bucket_text VALUES (1, ''), (2, NULL), (3, 'a'), (4, ''), (5, NULL), (6, NULL);
CREATE INDEX null_bucket_text_idx ON null_bucket_text
USING paradedb (id, (s::pdb.literal));

EXPLAIN (COSTS OFF)
SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
GROUP BY s ORDER BY s ASC NULLS FIRST;

SELECT s, s IS NULL AS is_null, COUNT(*) FROM null_bucket_text
WHERE null_bucket_text @@@ pdb.all()
GROUP BY s ORDER BY s ASC NULLS FIRST;
SELECT s, s IS NULL AS is_null, COUNT(*) FROM null_bucket_text
WHERE null_bucket_text @@@ pdb.all()
GROUP BY s ORDER BY s ASC NULLS LAST;
SELECT s, s IS NULL AS is_null, COUNT(*) FROM null_bucket_text
WHERE null_bucket_text @@@ pdb.all()
GROUP BY s ORDER BY s DESC NULLS FIRST;
SELECT s, s IS NULL AS is_null, COUNT(*) FROM null_bucket_text
WHERE null_bucket_text @@@ pdb.all()
GROUP BY s ORDER BY s DESC NULLS LAST;

SELECT * FROM null_bucket_check($q$
    SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
    GROUP BY s ORDER BY s ASC NULLS FIRST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
    GROUP BY s ORDER BY s ASC NULLS LAST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
    GROUP BY s ORDER BY s DESC NULLS FIRST
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
    GROUP BY s ORDER BY s DESC NULLS LAST
$q$);

-- =========================================
-- #7709: one JSON path grouped as text and as jsonb
-- =========================================
CREATE TABLE null_bucket_json (id int PRIMARY KEY, meta jsonb);
INSERT INTO null_bucket_json VALUES
    (1, '{"brand":"sony"}'), (2, '{"brand":"apple"}'), (3, NULL), (4, '{}');
CREATE INDEX null_bucket_json_idx ON null_bucket_json
USING paradedb (id, (meta::pdb.unicode_words('columnar=true')));

EXPLAIN (COSTS OFF)
SELECT meta->>'brand', meta->'brand', COUNT(*) FROM null_bucket_json WHERE id @@@ pdb.all()
GROUP BY meta->>'brand', meta->'brand'
ORDER BY meta->>'brand' DESC NULLS FIRST, meta->'brand' ASC NULLS FIRST;

SELECT meta->>'brand', meta->'brand', COUNT(*) FROM null_bucket_json WHERE id @@@ pdb.all()
GROUP BY meta->>'brand', meta->'brand'
ORDER BY meta->>'brand' DESC NULLS FIRST, meta->'brand' ASC NULLS FIRST;

-- All 16 combinations of the two sort keys.
SELECT first_key, second_key, c.*
FROM unnest(ARRAY['ASC NULLS FIRST', 'ASC NULLS LAST', 'DESC NULLS FIRST', 'DESC NULLS LAST'])
         WITH ORDINALITY AS a(first_key, i),
     unnest(ARRAY['ASC NULLS FIRST', 'ASC NULLS LAST', 'DESC NULLS FIRST', 'DESC NULLS LAST'])
         WITH ORDINALITY AS b(second_key, j),
     LATERAL null_bucket_check(format($q$
         SELECT meta->>'brand', meta->'brand', COUNT(*) FROM null_bucket_json
         WHERE id @@@ pdb.all()
         GROUP BY meta->>'brand', meta->'brand'
         ORDER BY meta->>'brand' %s, meta->'brand' %s
     $q$, first_key, second_key)) AS c
ORDER BY i, j;

-- =========================================
-- LIMIT over a pushed-down key order
-- =========================================
SELECT * FROM null_bucket_check($q$
    SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY i8 ORDER BY i8 ASC NULLS LAST LIMIT 3
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY i8 ORDER BY i8 DESC NULLS FIRST LIMIT 2
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT f8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
    GROUP BY f8 ORDER BY f8 DESC NULLS FIRST LIMIT 1
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
    GROUP BY s ORDER BY s ASC NULLS FIRST LIMIT 1
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT s, COUNT(*) FROM null_bucket_text WHERE null_bucket_text @@@ pdb.all()
    GROUP BY s ORDER BY s DESC NULLS LAST LIMIT 2
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT meta->>'brand', meta->'brand', COUNT(*) FROM null_bucket_json WHERE id @@@ pdb.all()
    GROUP BY meta->>'brand', meta->'brand'
    ORDER BY meta->>'brand' ASC NULLS LAST, meta->'brand' ASC NULLS FIRST LIMIT 2
$q$);

SELECT i8, COUNT(*) FROM null_bucket_numeric WHERE id @@@ pdb.all()
GROUP BY i8 ORDER BY i8 DESC LIMIT 2;
SELECT s, s IS NULL AS is_null, COUNT(*) FROM null_bucket_text
WHERE null_bucket_text @@@ pdb.all()
GROUP BY s ORDER BY s ASC NULLS FIRST LIMIT 2;

-- =========================================
-- LIMIT past the bucket cap
-- =========================================
-- Tantivy truncates a key-ordered GROUP BY at paradedb.max_term_agg_buckets before the scan
-- moves the NULL group into place. On a number key the NULL bucket sorts first under ASC and
-- last under DESC, so only the plans that keep it are left to Tantivy.
CREATE TABLE null_bucket_cap (id int PRIMARY KEY, k bigint);
INSERT INTO null_bucket_cap
SELECT g, CASE WHEN g % 10 = 0 THEN NULL ELSE g % 7 END FROM generate_series(1, 100) g;
CREATE INDEX null_bucket_cap_idx ON null_bucket_cap
USING paradedb (id, k);
ANALYZE null_bucket_cap;
SET paradedb.max_term_agg_buckets = 4;

-- ASC NULLS LAST with a LIMIT below the cap stays on Tantivy.
EXPLAIN (COSTS OFF)
SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
GROUP BY k ORDER BY k ASC NULLS LAST LIMIT 3;
SELECT * FROM null_bucket_check($q$
    SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
    GROUP BY k ORDER BY k ASC NULLS LAST LIMIT 3
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
    GROUP BY k ORDER BY k ASC NULLS FIRST LIMIT 4
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
    GROUP BY k ORDER BY k DESC NULLS LAST LIMIT 4
$q$);

-- DESC NULLS FIRST would lose the NULL group to truncation, and ASC NULLS LAST with a LIMIT
-- equal to the cap would lose the last real key: neither is bounded on Tantivy.
EXPLAIN (COSTS OFF)
SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
GROUP BY k ORDER BY k DESC NULLS FIRST LIMIT 3;
SELECT * FROM null_bucket_check($q$
    SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
    GROUP BY k ORDER BY k DESC NULLS FIRST LIMIT 3
$q$);
SELECT * FROM null_bucket_check($q$
    SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
    GROUP BY k ORDER BY k ASC NULLS LAST LIMIT 4
$q$);

-- A plan made for a larger cap must not return a misplaced NULL group once the cap
-- truncates at execution time: the scan raises the bucket-cap error instead.
RESET paradedb.max_term_agg_buckets;
SET plan_cache_mode = force_generic_plan;
PREPARE null_bucket_desc AS
SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
GROUP BY k ORDER BY k DESC NULLS FIRST LIMIT 3;
EXPLAIN (COSTS OFF) EXECUTE null_bucket_desc;
EXECUTE null_bucket_desc;
SET paradedb.max_term_agg_buckets = 4;
EXECUTE null_bucket_desc;
PREPARE null_bucket_asc AS
SELECT k, COUNT(*) FROM null_bucket_cap WHERE id @@@ pdb.all()
GROUP BY k ORDER BY k ASC NULLS LAST LIMIT 3;
EXECUTE null_bucket_asc;
DEALLOCATE null_bucket_desc;
DEALLOCATE null_bucket_asc;
RESET plan_cache_mode;
RESET paradedb.max_term_agg_buckets;

-- =========================================
-- Cleanup
-- =========================================
DROP FUNCTION null_bucket_check(text);
DROP TABLE null_bucket_numeric;
DROP TABLE null_bucket_text;
DROP TABLE null_bucket_json;
DROP TABLE null_bucket_cap;
RESET max_parallel_workers_per_gather;
RESET paradedb.enable_aggregate_custom_scan;
