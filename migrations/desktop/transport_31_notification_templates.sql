-- =====================================================================
--  SCHOOL TRANSPORT - the Notification Templates screen's table
--
--  public.tr_notification_template (a master since transport_30) is now
--  typed in from the app (Transport -> Notification Templates, tr_save
--  'notification_template', file 02). For that it gets:
--
--    created_at, created_by, updated_at, updated_by
--        who made and who last changed a text, and when, as on the other
--        masters (transport_22); updated_at kept by trg_tr_notification_
--        template_upd (transport_core.fn_set_updated_at). Texts already
--        there get the time of this run as created_at.
--
--    two more alerts in the event check
--        NOT_BOARDED      a pickup trip: the student was marked Absent
--        VEHICLE_CHANGED  Replace Trip: another vehicle runs the trip
--
--    ck_template_language  a language code is two small letters (en, ta, ...)
--
--  Safe to run again: a column that is there is left as it is; the checks
--  are made again.
-- =====================================================================

BEGIN;

ALTER TABLE public.tr_notification_template
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS created_by BIGINT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS updated_by BIGINT;

CREATE OR REPLACE TRIGGER trg_tr_notification_template_upd
  BEFORE UPDATE ON public.tr_notification_template
  FOR EACH ROW EXECUTE FUNCTION transport_core.fn_set_updated_at();

ALTER TABLE public.tr_notification_template
  DROP CONSTRAINT IF EXISTS tr_notification_template_event_code_check,
  ADD CONSTRAINT tr_notification_template_event_code_check
    CHECK (event_code IN ('ETA_ALERT','TRIP_STARTED','BOARDED','NOT_BOARDED','DROPPED','REACHED_SCHOOL',
                          'DELAY','TRIP_CANCELLED','VEHICLE_CHANGED','SOS','DOC_EXPIRY')),
  DROP CONSTRAINT IF EXISTS ck_template_language,
  ADD CONSTRAINT ck_template_language CHECK (language_code ~ '^[a-z]{2}$');

COMMIT;
