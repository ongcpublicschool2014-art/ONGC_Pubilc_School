-- =====================================================================
--  SCHOOL TRANSPORT - notification templates become a master, in public
--
--  tr_notification_template (the text of each parent alert, one per event,
--  channel and language, with its DLT template id) was a year record
--  (transport20262027): every new year would have started with no templates
--  and each one typed again. The texts do not change with the year, so the
--  table now lives in public with the other masters, shared by every year.
--  The send log (tr_notification_log) stays a year record; its template_id
--  points at public.tr_notification_template.
--
--  What moves with the table, unchanged: rows, the identity sequence (IDs
--  carry on), the one-text-per-event-channel-language rule (uq_template),
--  the event and channel checks, the RLS flag, and the key from that year's
--  log. Years started later get no copy (transport_05 copies the year tables
--  only), and their log's key is copied pointing at public.
--
--  A year schema started before this change has its own copy. An empty copy
--  is dropped and its log pointed at public; a copy with templates stops the
--  run, so nothing is changed.
--
--  Safe to run again: once the table is in public it only checks.
-- =====================================================================

BEGIN;

DO $$
DECLARE src text; s record; k record; cnt bigint; clash text; rel regclass;
BEGIN
  -- 1. Move a year's copy (the first run only): the first year that has
  --    templates, else the first year that has the table.
  IF to_regclass('public.tr_notification_template') IS NULL THEN
    FOR s IN SELECT ns.nspname FROM pg_namespace ns
              WHERE ns.nspname ~ '^transport\d{8}$' AND to_regclass(format('%I.tr_notification_template', ns.nspname)) IS NOT NULL
              ORDER BY ns.nspname LOOP
      EXECUTE format('SELECT count(*) FROM %I.tr_notification_template', s.nspname) INTO cnt;
      IF src IS NULL OR cnt > 0 THEN src := s.nspname; END IF;
      EXIT WHEN cnt > 0;
    END LOOP;
    IF src IS NULL THEN
      RAISE EXCEPTION 'tr_notification_template is in neither public nor a year schema. Run the files before this one first.';
    END IF;

    -- the table, its indexes and its identity sequence all take public names
    rel := format('%I.tr_notification_template', src)::regclass;
    SELECT x.relname INTO clash
      FROM (SELECT c.relname FROM pg_class c WHERE c.oid = rel
            UNION ALL
            SELECT i.relname FROM pg_index ix JOIN pg_class i ON i.oid = ix.indexrelid WHERE ix.indrelid = rel
            UNION ALL
            SELECT q.relname FROM pg_depend d JOIN pg_class q ON q.oid = d.objid AND q.relkind = 'S'
             WHERE d.refobjid = rel AND d.classid = 'pg_class'::regclass AND d.deptype IN ('a', 'i')) x
     WHERE to_regclass(format('public.%I', x.relname)) IS NOT NULL
     LIMIT 1;
    IF clash IS NOT NULL THEN
      RAISE EXCEPTION 'Cannot move %.tr_notification_template: public already has a table, index or sequence named "%". Nothing was changed.', src, clash;
    END IF;

    -- the key from that year's log follows the table
    EXECUTE format('ALTER TABLE %I.tr_notification_template SET SCHEMA public', src);
  END IF;

  -- 2. Copies left in other year schemas: an empty one is dropped (after its
  --    log's key to it), one with templates stops the run.
  FOR s IN SELECT ns.nspname FROM pg_namespace ns
            WHERE ns.nspname ~ '^transport\d{8}$' AND to_regclass(format('%I.tr_notification_template', ns.nspname)) IS NOT NULL
            ORDER BY ns.nspname LOOP
    EXECUTE format('SELECT count(*) FROM %I.tr_notification_template', s.nspname) INTO cnt;
    IF cnt > 0 THEN
      RAISE EXCEPTION '%.tr_notification_template has % template(s) of its own. Copy them into public.tr_notification_template and empty it by hand first; nothing was changed.',
        s.nspname, cnt;
    END IF;
    FOR k IN SELECT c.conname, c.conrelid::regclass AS tbl FROM pg_constraint c
              WHERE c.contype = 'f' AND c.confrelid = format('%I.tr_notification_template', s.nspname)::regclass LOOP
      EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', k.tbl, k.conname);
    END LOOP;
    EXECUTE format('DROP TABLE %I.tr_notification_template', s.nspname);
  END LOOP;

  -- 3. Every year's log points its template_id at public.
  FOR s IN SELECT ns.nspname FROM pg_namespace ns
            WHERE ns.nspname ~ '^transport\d{8}$' AND to_regclass(format('%I.tr_notification_log', ns.nspname)) IS NOT NULL
            ORDER BY ns.nspname LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_constraint c
                    WHERE c.contype = 'f' AND c.conrelid = format('%I.tr_notification_log', s.nspname)::regclass
                      AND c.confrelid = 'public.tr_notification_template'::regclass) THEN
      EXECUTE format('ALTER TABLE %I.tr_notification_log ADD CONSTRAINT tr_notification_log_template_id_fkey
                        FOREIGN KEY (template_id) REFERENCES public.tr_notification_template(template_id)', s.nspname);
    END IF;
  END LOOP;

  -- 4. Locked like every master: RLS on, no grants to the app roles.
  ALTER TABLE public.tr_notification_template ENABLE ROW LEVEL SECURITY;
  REVOKE ALL ON TABLE public.tr_notification_template FROM PUBLIC, anon, authenticated;
END $$;

COMMIT;
