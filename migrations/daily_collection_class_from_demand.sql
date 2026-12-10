-- ============================================================================
-- DAILY COLLECTION: show the STANDARD + SECTION the student PAID UNDER, not
-- their current class.
--
-- WHY
-- A receipt's Standard (courname) and Section (stuclass) were read from the
-- STUDENT's current record (s.courname / s.stuclass). When a student is
-- transferred to a new standard/section after (or before) a collection, every
-- past receipt then printed under the NEW class -- so a daily-collection report
-- re-run for an old date no longer matched what was actually collected in each
-- standard that day.
--
-- FIX
-- Take Standard + Section from the DEMAND the receipt paid (the "Demand No"
-- row): feedemand carries the class the fee was raised for -- fd.courname /
-- fd.stuclass -- which is the class the student was in when they paid. Fall
-- back to the student's current class (COALESCE) only for a receipt with no
-- demand line (e.g. a pure advance), which has no demand class to borrow.
--
-- Everything else is reproduced verbatim from the live definitions (the
-- school_fine_model per-line fine and public.ist_date date handling), so only
-- the Standard/Section source changes; amounts, fines and dates are untouched.
--
-- SAFE TO RE-RUN (CREATE OR REPLACE). No data is touched. TEST on esgg first.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_daily_collection_report(
    p_schema TEXT, p_ins_id INT, p_from DATE, p_to DATE
) RETURNS TABLE (
    pay_id BIGINT, paynumber TEXT, stuadmno TEXT, stuname TEXT,
    courname TEXT, stuclass TEXT, semester TEXT, type TEXT, paymethod TEXT, createdby TEXT,
    fees_json JSONB, fine NUMERIC, total NUMERIC, paydate DATE
) LANGUAGE plpgsql AS $$
BEGIN
    RETURN QUERY EXECUTE format($f$
        SELECT  p.pay_id::BIGINT,
                p.paynumber::TEXT,
                s.stuadmno::TEXT,
                s.stuname::TEXT,
                -- Standard + Section the receipt PAID UNDER: from the demand
                -- it settled, not the student's current (post-transfer) class.
                COALESCE(MAX(fd.courname), MAX(s.courname))::TEXT AS courname,
                COALESCE(MAX(fd.stuclass), MAX(s.stuclass))::TEXT AS stuclass,
                COALESCE(fd.demfeeterm, '')::TEXT AS semester,
                (CASE WHEN BOOL_OR(UPPER(COALESCE(fd.demseqtype,''))='ARREAR') THEN 'Arrear' ELSE 'Regular' END)::TEXT AS type,
                p.paymethod::TEXT,
                COALESCE(p.createdby, '')::TEXT AS createdby,
                (SELECT COALESCE(jsonb_object_agg(t.ft, t.amt)
                                 FILTER (WHERE t.ft IS NOT NULL), '{}'::jsonb)
                   FROM (SELECT d.demfeetype AS ft, SUM(d.amt) AS amt
                           FROM (SELECT fd2.demfeetype,
                                        -- fee part of each line (school_fine_model.sql)
                                        SUM(pd2.transtotalamount - COALESCE(pd2.fineamount, 0)) AS amt
                                   FROM %1$I.paymentdetails pd2
                                   JOIN %1$I.feedemand fd2 ON fd2.dem_id = pd2.dem_id
                                  WHERE pd2.pay_id = p.pay_id
                                    AND COALESCE(fd2.demfeeterm, '') = COALESCE(fd.demfeeterm, '')
                                  GROUP BY fd2.demfeetype, fd2.dem_id) d
                          GROUP BY d.demfeetype) t) AS fees_json,
                -- the fine THIS receipt collected (its own lines), not the
                -- demand's latest fine (school_fine_model.sql)
                (SELECT COALESCE(SUM(pd2.fineamount), 0)
                   FROM %1$I.paymentdetails pd2
                   JOIN %1$I.feedemand fd2 ON fd2.dem_id = pd2.dem_id
                  WHERE pd2.pay_id = p.pay_id
                    AND COALESCE(fd2.demfeeterm, '') = COALESCE(fd.demfeeterm, ''))::NUMERIC AS fine,
                COALESCE(SUM(pd.transtotalamount), MAX(p.transtotalamount), 0)::NUMERIC AS total,
                public.ist_date(p.paydate)
        FROM    %1$I.payment p
        LEFT JOIN %1$I.paymentdetails pd ON pd.pay_id = p.pay_id
        LEFT JOIN %1$I.feedemand fd ON fd.dem_id = pd.dem_id
        LEFT JOIN %1$I.students s ON s.stu_id = p.stu_id
        WHERE   p.ins_id = %2$L AND p.activestatus = 1
            AND p.paystatus IN ('C','R') AND p.recon_status = 'R'
            AND public.ist_date(p.paydate) >= %3$L AND public.ist_date(p.paydate) <= %4$L
        GROUP BY p.pay_id, p.paynumber, p.paymethod, p.createdby, p.paydate,
                 fd.demfeeterm,
                 s.stuadmno, s.stuname
        ORDER BY p.paynumber, COALESCE(fd.demfeeterm, '')
    $f$, p_schema, p_ins_id, p_from, p_to);
END $$;
GRANT EXECUTE ON FUNCTION public.get_daily_collection_report(TEXT, INT, DATE, DATE) TO anon, authenticated;


CREATE OR REPLACE FUNCTION public.get_daily_collection_unreconciled(
    p_schema TEXT, p_ins_id INT, p_from DATE, p_to DATE
) RETURNS TABLE (
    pay_id BIGINT, paynumber TEXT, stuadmno TEXT, stuname TEXT,
    courname TEXT, stuclass TEXT, semester TEXT, type TEXT, paymethod TEXT, createdby TEXT,
    fees_json JSONB, fine NUMERIC, total NUMERIC, paydate DATE
) LANGUAGE plpgsql AS $$
BEGIN
    RETURN QUERY EXECUTE format($f$
        SELECT  p.pay_id::BIGINT,
                p.paynumber::TEXT,
                s.stuadmno::TEXT,
                s.stuname::TEXT,
                -- Standard + Section the receipt PAID UNDER: from the demand
                -- it settled, not the student's current (post-transfer) class.
                COALESCE(MAX(fd.courname), MAX(s.courname))::TEXT AS courname,
                COALESCE(MAX(fd.stuclass), MAX(s.stuclass))::TEXT AS stuclass,
                COALESCE(fd.demfeeterm, '')::TEXT AS semester,
                (CASE WHEN BOOL_OR(UPPER(COALESCE(fd.demseqtype,''))='ARREAR') THEN 'Arrear' ELSE 'Regular' END)::TEXT AS type,
                p.paymethod::TEXT,
                COALESCE(p.createdby, '')::TEXT AS createdby,
                (SELECT COALESCE(jsonb_object_agg(t.ft, t.amt)
                                 FILTER (WHERE t.ft IS NOT NULL), '{}'::jsonb)
                   FROM (SELECT d.demfeetype AS ft, SUM(d.amt) AS amt
                           FROM (SELECT fd2.demfeetype,
                                        -- fee part of each line (school_fine_model.sql)
                                        SUM(pd2.transtotalamount - COALESCE(pd2.fineamount, 0)) AS amt
                                   FROM %1$I.paymentdetails pd2
                                   JOIN %1$I.feedemand fd2 ON fd2.dem_id = pd2.dem_id
                                  WHERE pd2.pay_id = p.pay_id
                                    AND COALESCE(fd2.demfeeterm, '') = COALESCE(fd.demfeeterm, '')
                                  GROUP BY fd2.demfeetype, fd2.dem_id) d
                          GROUP BY d.demfeetype) t) AS fees_json,
                -- the fine THIS receipt collected (its own lines), not the
                -- demand's latest fine (school_fine_model.sql)
                (SELECT COALESCE(SUM(pd2.fineamount), 0)
                   FROM %1$I.paymentdetails pd2
                   JOIN %1$I.feedemand fd2 ON fd2.dem_id = pd2.dem_id
                  WHERE pd2.pay_id = p.pay_id
                    AND COALESCE(fd2.demfeeterm, '') = COALESCE(fd.demfeeterm, ''))::NUMERIC AS fine,
                COALESCE(SUM(pd.transtotalamount), MAX(p.transtotalamount), 0)::NUMERIC AS total,
                public.ist_date(p.paydate)
        FROM    %1$I.payment p
        LEFT JOIN %1$I.paymentdetails pd ON pd.pay_id = p.pay_id
        LEFT JOIN %1$I.feedemand fd ON fd.dem_id = pd.dem_id
        LEFT JOIN %1$I.students s ON s.stu_id = p.stu_id
        WHERE   p.ins_id = %2$L AND p.activestatus = 1
            AND p.paystatus IN ('C','R')
            AND p.recon_status IS DISTINCT FROM 'R'
            AND public.ist_date(p.paydate) >= %3$L AND public.ist_date(p.paydate) <= %4$L
        GROUP BY p.pay_id, p.paynumber, p.paymethod, p.createdby, p.paydate,
                 fd.demfeeterm,
                 s.stuadmno, s.stuname
        ORDER BY p.paynumber, COALESCE(fd.demfeeterm, '')
    $f$, p_schema, p_ins_id, p_from, p_to);
END $$;
GRANT EXECUTE ON FUNCTION public.get_daily_collection_unreconciled(TEXT, INT, DATE, DATE) TO anon, authenticated;


NOTIFY pgrst, 'reload schema';

-- ============================================================================
-- VERIFY -- expect both rows t (Standard/Section now taken from the demand).
-- ============================================================================
SELECT p.proname,
       p.prosrc LIKE '%MAX(fd.courname)%' AS class_from_demand
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN ('get_daily_collection_report', 'get_daily_collection_unreconciled')
 ORDER BY p.proname;
