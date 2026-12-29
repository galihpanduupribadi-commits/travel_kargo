-- ============================================================================
-- LAJU — FASE 7B: CRON HARIAN KEDALUWARSA IZIN MITRA, PENGHAPUSAN FUNGSI
-- TOP-UP LAMA, & HARDENING KEAMANAN FUNGSI POSTGRES
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'project_url') THEN
    PERFORM vault.create_secret('https://vjvvobgqzktuuvqubtvs.supabase.co', 'project_url');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.expire_overdue_partner_documents()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_expired_count integer := 0;
  v_alerts jsonb := '[]'::jsonb;
BEGIN
  IF current_user NOT IN ('postgres', 'supabase_admin')
     AND COALESCE(auth.role(), '') <> 'service_role'
     AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: hanya admin atau sistem cron.';
  END IF;

  WITH expired_docs AS (
    UPDATE public.partner_documents
    SET verification_status = 'expired', updated_at = now()
    WHERE expires_at < CURRENT_DATE
      AND verification_status <> 'expired'
    RETURNING mitra_id
  )
  SELECT COUNT(*) INTO v_expired_count FROM expired_docs;

  UPDATE public.users u
  SET partner_status = 'expired_docs'
  WHERE u.partner_status = 'verified'
    AND EXISTS (
      SELECT 1 FROM public.partner_documents d
      WHERE d.mitra_id = u.id
        AND d.doc_type IN ('kir', 'izin_trayek', 'stnk', 'sim', 'asuransi')
        AND (d.verification_status = 'expired' OR d.expires_at < CURRENT_DATE)
    );

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'doc_id', d.id,
        'mitra_id', d.mitra_id,
        'doc_type', d.doc_type,
        'doc_number', d.doc_number,
        'expires_at', d.expires_at,
        'days_remaining', (d.expires_at - CURRENT_DATE),
        'verification_status', d.verification_status
      )
    ),
    '[]'::jsonb
  )
  INTO v_alerts
  FROM public.partner_documents d
  WHERE d.expires_at <= (CURRENT_DATE + INTERVAL '30 days')::date
    AND d.verification_status IN ('verified', 'expired')
    AND (d.expiry_reminded_at IS NULL OR d.expiry_reminded_at < now() - INTERVAL '24 hours');

  RETURN jsonb_build_object(
    'newly_expired_count', v_expired_count,
    'alerts', v_alerts
  );
END;
$$;

REVOKE ALL ON FUNCTION public.expire_overdue_partner_documents() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.expire_overdue_partner_documents() TO service_role, authenticated;

DO $$
DECLARE
  v_job_id bigint;
BEGIN
  SELECT jobid INTO v_job_id FROM cron.job WHERE jobname = 'daily_expire_partner_documents';
  IF v_job_id IS NOT NULL THEN
    PERFORM cron.unschedule(v_job_id);
  END IF;
END $$;

SELECT cron.schedule(
  'daily_expire_partner_documents',
  '0 1 * * *',
  $$SELECT public.expire_overdue_partner_documents();$$
);

DO $$
DECLARE
  v_job_id bigint;
BEGIN
  SELECT jobid INTO v_job_id FROM cron.job WHERE jobname = 'daily_notify_doc_expiry_fcm';
  IF v_job_id IS NOT NULL THEN
    PERFORM cron.unschedule(v_job_id);
  END IF;
END $$;

SELECT cron.schedule(
  'daily_notify_doc_expiry_fcm',
  '5 1 * * *',
  $$
  DO $inner$
  DECLARE
    v_url text;
    v_key text;
  BEGIN
    SELECT decrypted_secret INTO v_url FROM vault.decrypted_secrets WHERE name = 'project_url' LIMIT 1;
    SELECT decrypted_secret INTO v_key FROM vault.decrypted_secrets WHERE name = 'service_role_key' LIMIT 1;
    IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
      PERFORM net.http_post(
        url := v_url || '/functions/v1/check-doc-expiry',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer ' || v_key
        ),
        body := jsonb_build_object('source', 'pg_cron', 'triggered_at', now())
      );
    END IF;
  END $inner$;
  $$
);

DROP TRIGGER IF EXISTS trg_topup_approved ON public.topup_requests;
DROP FUNCTION IF EXISTS public.handle_topup_approved();
DROP FUNCTION IF EXISTS public.approve_topup_request(uuid);

ALTER FUNCTION public.driver_remove_or_cancel_trip(uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.refresh_driver_rating_avg() SET search_path = public, pg_temp;
ALTER FUNCTION public.is_order_participant(text) SET search_path = public, pg_temp;
ALTER FUNCTION public.is_admin() SET search_path = public, pg_temp;
ALTER FUNCTION public.admin_verify_vehicle(uuid, text) SET search_path = public, pg_temp;
ALTER FUNCTION public.handle_new_user() SET search_path = public, pg_temp;

REVOKE ALL ON FUNCTION public.create_booking_and_hold_fee(uuid, uuid, text, integer, numeric, text, text, text, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_booking_and_hold_fee(uuid, uuid, text, integer, numeric, text, text, text, numeric) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_verify_vehicle(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_verify_vehicle(uuid, text) TO authenticated;

REVOKE ALL ON FUNCTION public.driver_remove_or_cancel_trip(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.driver_remove_or_cancel_trip(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

REVOKE ALL ON FUNCTION public.is_order_participant(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_order_participant(text) TO authenticated;

REVOKE ALL ON FUNCTION public.refresh_driver_rating_avg() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

DROP POLICY IF EXISTS "order_items_select_participants" ON public.order_items;
CREATE POLICY "order_items_select_participants"
  ON public.order_items FOR SELECT TO authenticated
  USING (public.is_order_participant(order_id::text) OR public.is_admin());

DROP POLICY IF EXISTS "order_items_insert_participants" ON public.order_items;
CREATE POLICY "order_items_insert_participants"
  ON public.order_items FOR INSERT TO authenticated
  WITH CHECK (public.is_order_participant(order_id::text) OR public.is_admin());