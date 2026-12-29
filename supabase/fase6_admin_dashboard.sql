-- ============================================================================
-- LAJU — FASE 6: DASHBOARD ADMIN WEB (KEAMANAN ADMIN, RLS, & ATOMIC RPC)
-- Jalankan sekali di Supabase Dashboard -> SQL Editor (idempotent)
-- ============================================================================

-- 1. Tabel daftar Admin resmi (HANYA bisa ditambah lewat SQL Editor / Service Role)
CREATE TABLE IF NOT EXISTS public.admin_users (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.admin_users ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public.admin_users TO service_role;
DROP POLICY IF EXISTS "admin_users_select_self" ON public.admin_users;
CREATE POLICY "admin_users_select_self"
  ON public.admin_users FOR SELECT TO authenticated
  USING (user_id = auth.uid());

-- Helper cek apakah user saat ini adalah admin terdaftar
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.admin_users WHERE user_id = auth.uid()
  );
$$;

GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

-- 2. RLS tambahan agar Admin bisa membaca seluruh data operasional & foto STNK privat
DROP POLICY IF EXISTS "admin_select_topup_requests" ON public.topup_requests;
CREATE POLICY "admin_select_topup_requests"
  ON public.topup_requests FOR SELECT TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "admin_select_orders" ON public.orders;
CREATE POLICY "admin_select_orders"
  ON public.orders FOR SELECT TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "admin_select_trips" ON public.trips;
CREATE POLICY "admin_select_trips"
  ON public.trips FOR SELECT TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "admin_select_driver_wallets" ON public.driver_wallets;
CREATE POLICY "admin_select_driver_wallets"
  ON public.driver_wallets FOR SELECT TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "admin_select_wallet_transactions" ON public.wallet_transactions;
CREATE POLICY "admin_select_wallet_transactions"
  ON public.wallet_transactions FOR SELECT TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "admin_select_stnk_storage" ON storage.objects;
CREATE POLICY "admin_select_stnk_storage"
  ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id IN ('stnk_documents', 'order_proofs') AND public.is_admin());

-- 3. RPC Atomik: Setujui / Tolak Top-Up Mitra (otomatis tambah saldo & catat mutasi)
CREATE OR REPLACE FUNCTION public.admin_approve_topup(
  p_topup_id uuid,
  p_approve boolean,
  p_admin_note text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_req record;
  v_before_balance numeric := 0;
  v_after_trigger_balance numeric := 0;
  v_new_balance numeric := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  SELECT id, driver_id, amount, status, reference_note
  INTO v_req
  FROM public.topup_requests
  WHERE id = p_topup_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pengajuan top-up tidak ditemukan.';
  END IF;

  IF lower(COALESCE(v_req.status, 'pending')) <> 'pending' THEN
    RAISE EXCEPTION 'Pengajuan top-up ini sudah diproses (status: %).', v_req.status;
  END IF;

  IF p_approve THEN
    -- Pastikan baris dompet ada dan catat saldo sebelum update status
    INSERT INTO public.driver_wallets (driver_id, available_balance, held_balance, rating_avg, cancel_count)
    VALUES (v_req.driver_id, 0, 0, 5.0, 0)
    ON CONFLICT (driver_id) DO NOTHING;

    SELECT COALESCE(available_balance, 0)
    INTO v_before_balance
    FROM public.driver_wallets
    WHERE driver_id = v_req.driver_id
    FOR UPDATE;

    UPDATE public.topup_requests
    SET status = 'approved'
    WHERE id = p_topup_id;

    -- Cek apakah trigger lama di topup_requests sudah otomatis mengkredit saldo (cegah double-credit 2x!)
    SELECT COALESCE(available_balance, 0)
    INTO v_after_trigger_balance
    FROM public.driver_wallets
    WHERE driver_id = v_req.driver_id;

    IF v_after_trigger_balance < (v_before_balance + v_req.amount) THEN
      UPDATE public.driver_wallets
      SET available_balance = v_before_balance + v_req.amount
      WHERE driver_id = v_req.driver_id
      RETURNING available_balance INTO v_new_balance;

      INSERT INTO public.wallet_transactions (driver_id, amount, type, description)
      VALUES (
        v_req.driver_id,
        v_req.amount,
        'topup',
        'Top-Up disetujui admin' ||
        CASE WHEN COALESCE(trim(v_req.reference_note), '') <> '' THEN ' • ' || trim(v_req.reference_note) ELSE '' END ||
        CASE WHEN COALESCE(trim(p_admin_note), '') <> '' THEN ' (' || trim(p_admin_note) || ')' ELSE '' END
      );
    ELSE
      v_new_balance := v_after_trigger_balance;
    END IF;

    RETURN jsonb_build_object(
      'status', 'approved',
      'driver_id', v_req.driver_id,
      'amount', v_req.amount,
      'available_balance', v_new_balance
    );
  ELSE
    UPDATE public.topup_requests
    SET status = 'rejected'
    WHERE id = p_topup_id;

    RETURN jsonb_build_object(
      'status', 'rejected',
      'driver_id', v_req.driver_id,
      'amount', v_req.amount
    );
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_approve_topup(uuid, boolean, text) TO authenticated;

-- 4. RPC Admin: Verifikasi / Tolak Armada & STNK
CREATE OR REPLACE FUNCTION public.admin_verify_vehicle(
  p_vehicle_id uuid,
  p_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  IF p_status NOT IN ('verified', 'rejected', 'pending') THEN
    RAISE EXCEPTION 'Status verifikasi tidak valid: %', p_status;
  END IF;

  UPDATE public.vehicles
  SET verification_status = p_status
  WHERE id = p_vehicle_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Armada tidak ditemukan.';
  END IF;

  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'verification_status', p_status);
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_verify_vehicle(uuid, text) TO authenticated;

-- ============================================================================
-- LANGKAH AKTIVASI ADMIN PERTAMA:
-- Ganti 'email_admin_anda@gmail.com' dengan email akun Anda yang sudah terdaftar
-- di Authentication -> Users, lalu jalankan baris di bawah ini:
--
-- INSERT INTO public.admin_users (user_id, email)
-- SELECT id, email FROM auth.users WHERE email = 'email_admin_anda@gmail.com'
-- ON CONFLICT (user_id) DO NOTHING;
-- ============================================================================
