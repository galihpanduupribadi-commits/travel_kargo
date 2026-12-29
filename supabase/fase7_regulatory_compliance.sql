-- ============================================================================
-- LAJU — FASE 7: KEPATUHAN REGULASI, INVOICE KOMISI 15%, KEBERANGKATAN MITRA,
-- VERIFIKASI DOKUMEN IZIN + KEDALUWARSA, EKSPOR REGULATOR & SUSPEND MITRA
-- Jalankan sekali di Supabase Dashboard -> SQL Editor (idempotent / aman diulang)
-- ============================================================================
-- Kepatuhan Utama:
-- 1. PBI 20/6/2018 Pasal 4: Platform TIDAK memegang dana/saldo/escrow.
--    Pembayaran langsung pelanggan -> mitra (Tunai / QRIS Mitra / Rekening Mitra).
--    Komisi 15% ditagihkan melalui Invoice Komisi per periode ke mitra.
-- 2. Pengendalian Kapasitas: Mitra/operator yang membuka keberangkatan
--    (mitra_id, kapasitas, berangkat_at, harga). Sistem tidak menerapkan
--    threshold/cut-off; penuh = tutup otomatis + notifikasi ke mitra.
-- 3. Verifikasi Izin Mitra: Dokumen KIR, Izin Trayek/Penyelenggaraan, STNK,
--    SIM, Asuransi + tanggal kedaluwarsa. Hanya mitra terverifikasi, aktif,
--    dan dokumen belum kedaluwarsa yang tampil di customer_app.
-- 4. Penengah Teknologi: Kontrak kemitraan, laporan pelanggaran, & suspend.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. PERLUASAN PROFIL PENGGUNA / MITRA (STATUS VERIFIKASI, SUSPEND, KONTRAK)
-- ----------------------------------------------------------------------------
ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS partner_status text NOT NULL DEFAULT 'pending_verification',
  ADD COLUMN IF NOT EXISTS suspended_reason text,
  ADD COLUMN IF NOT EXISTS suspended_at timestamptz,
  ADD COLUMN IF NOT EXISTS partnership_agreed_at timestamptz,
  ADD COLUMN IF NOT EXISTS partnership_agreement_version text,
  ADD COLUMN IF NOT EXISTS terms_agreed_at timestamptz,
  ADD COLUMN IF NOT EXISTS privacy_agreed_at timestamptz;

ALTER TABLE public.users
  DROP CONSTRAINT IF EXISTS users_partner_status_check;
ALTER TABLE public.users
  ADD CONSTRAINT users_partner_status_check
  CHECK (partner_status IN ('pending_verification', 'verified', 'suspended', 'expired_docs'));

-- ----------------------------------------------------------------------------
-- 2. TABEL DOKUMEN IZIN MITRA (KIR, IZIN TRAYEK, STNK, SIM, ASURANSI, KTP)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.partner_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  mitra_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE SET NULL,
  doc_type text NOT NULL CHECK (doc_type IN ('kir', 'izin_trayek', 'stnk', 'sim', 'asuransi', 'ktp')),
  doc_number text NOT NULL,
  file_path text, -- path privat di bucket stnk_documents (akses via Signed URL)
  expires_at date NOT NULL,
  verification_status text NOT NULL DEFAULT 'pending'
    CHECK (verification_status IN ('pending', 'verified', 'rejected', 'expired')),
  rejection_reason text,
  verified_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  verified_at timestamptz,
  expiry_reminded_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_partner_documents_mitra ON public.partner_documents(mitra_id);
CREATE INDEX IF NOT EXISTS idx_partner_documents_expiry ON public.partner_documents(expires_at, verification_status);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.partner_documents TO authenticated;
ALTER TABLE public.partner_documents ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "partner_documents_select_own_or_admin" ON public.partner_documents;
CREATE POLICY "partner_documents_select_own_or_admin"
  ON public.partner_documents FOR SELECT TO authenticated
  USING (mitra_id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS "partner_documents_insert_own" ON public.partner_documents;
CREATE POLICY "partner_documents_insert_own"
  ON public.partner_documents FOR INSERT TO authenticated
  WITH CHECK (mitra_id = auth.uid());

DROP POLICY IF EXISTS "partner_documents_update_own_pending" ON public.partner_documents;
CREATE POLICY "partner_documents_update_own_pending"
  ON public.partner_documents FOR UPDATE TO authenticated
  USING (mitra_id = auth.uid() OR public.is_admin())
  WITH CHECK (mitra_id = auth.uid() OR public.is_admin());

-- Helper: apakah mitra layak tampil di customer_app?
-- Wajib: partner_status = 'verified', tidak disuspend, dan memiliki dokumen
-- wajib (stnk, sim, asuransi) berstatus 'verified' dengan expires_at >= hari ini.
-- Jika punya dokumen kir / izin_trayek yang kedaluwarsa, otomatis tidak layak.
CREATE OR REPLACE FUNCTION public.is_mitra_eligible_for_listing(p_mitra_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.users u
    WHERE u.id = p_mitra_id
      AND u.partner_status = 'verified'
      AND u.suspended_at IS NULL
  )
  AND EXISTS (
    SELECT 1 FROM public.partner_documents d
    WHERE d.mitra_id = p_mitra_id AND d.doc_type = 'stnk'
      AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
  )
  AND EXISTS (
    SELECT 1 FROM public.partner_documents d
    WHERE d.mitra_id = p_mitra_id AND d.doc_type = 'sim'
      AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
  )
  AND EXISTS (
    SELECT 1 FROM public.partner_documents d
    WHERE d.mitra_id = p_mitra_id AND d.doc_type = 'asuransi'
      AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.partner_documents d
    WHERE d.mitra_id = p_mitra_id
      AND d.doc_type IN ('kir', 'izin_trayek', 'stnk', 'sim', 'asuransi')
      AND (d.verification_status = 'expired' OR d.expires_at < CURRENT_DATE)
  );
$$;

GRANT EXECUTE ON FUNCTION public.is_mitra_eligible_for_listing(uuid) TO authenticated;

-- ----------------------------------------------------------------------------
-- 3. KEBERANGKATAN MITRA (mitra_id, kapasitas, berangkat_at) & AUTO-TUTUP PENUH
-- ----------------------------------------------------------------------------
ALTER TABLE public.trips
  ADD COLUMN IF NOT EXISTS mitra_id uuid,
  ADD COLUMN IF NOT EXISTS kapasitas integer NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS terisi integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS berangkat_at timestamptz,
  ADD COLUMN IF NOT EXISTS harga_mitra numeric NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS quota_full_notified boolean NOT NULL DEFAULT false;

-- Sinkronkan baris lama
UPDATE public.trips
SET
  mitra_id = COALESCE(mitra_id, driver_id),
  berangkat_at = COALESCE(berangkat_at, departure_time),
  kapasitas = CASE
    WHEN kapasitas <= 1 AND COALESCE(available_seats, 0) > 1 THEN available_seats
    ELSE GREATEST(kapasitas, 1)
  END,
  harga_mitra = CASE
    WHEN harga_mitra = 0 THEN COALESCE(NULLIF(price_per_seat, 0), NULLIF(charter_price, 0), price_per_kg, 0)
    ELSE harga_mitra
  END
WHERE mitra_id IS NULL OR berangkat_at IS NULL;

-- Trigger sinkronisasi driver_id <-> mitra_id & departure_time <-> berangkat_at
CREATE OR REPLACE FUNCTION public.sync_trip_mitra_fields()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.mitra_id := COALESCE(NEW.mitra_id, NEW.driver_id);
  NEW.driver_id := COALESCE(NEW.driver_id, NEW.mitra_id);
  NEW.berangkat_at := COALESCE(NEW.berangkat_at, NEW.departure_time);
  NEW.departure_time := COALESCE(NEW.departure_time, NEW.berangkat_at);
  IF NEW.kapasitas IS NULL OR NEW.kapasitas < 1 THEN
    NEW.kapasitas := GREATEST(COALESCE(NEW.available_seats, 1), 1);
  END IF;
  IF NEW.terisi IS NULL OR NEW.terisi < 0 THEN
    NEW.terisi := 0;
  END IF;
  -- Penuh = tutup otomatis (bukan keputusan threshold/cut-off sistem)
  IF NEW.status = 'scheduled' AND NEW.terisi >= NEW.kapasitas THEN
    NEW.status := 'full';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_trip_mitra_fields ON public.trips;
CREATE TRIGGER trg_sync_trip_mitra_fields
BEFORE INSERT OR UPDATE ON public.trips
FOR EACH ROW
EXECUTE FUNCTION public.sync_trip_mitra_fields();

-- Perbarui RLS trips: customer HANYA melihat keberangkatan mitra yang
-- terverifikasi, aktif (tidak disuspend), dan dokumen masih berlaku.
DROP POLICY IF EXISTS "trips_select_authenticated" ON public.trips;
CREATE POLICY "trips_select_authenticated"
  ON public.trips FOR SELECT TO authenticated
  USING (
    driver_id = auth.uid()
    OR mitra_id = auth.uid()
    OR public.is_admin()
    OR (
      status = 'scheduled'
      AND public.is_mitra_eligible_for_listing(COALESCE(mitra_id, driver_id))
    )
  );

-- Mitra yang disuspend tidak boleh menerbitkan keberangkatan baru
DROP POLICY IF EXISTS "trips_insert_own" ON public.trips;
CREATE POLICY "trips_insert_own"
  ON public.trips FOR INSERT TO authenticated
  WITH CHECK (
    (driver_id = auth.uid() OR mitra_id = auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND u.partner_status <> 'suspended'
        AND u.suspended_at IS NULL
    )
  );

-- ----------------------------------------------------------------------------
-- 4. PEMBAYARAN LANGSUNG KE MITRA + INVOICE KOMISI 15% (TANPA ESCROW/TOP-UP)
-- ----------------------------------------------------------------------------
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_flow text NOT NULL DEFAULT 'direct_to_partner',
  ADD COLUMN IF NOT EXISTS payment_method text NOT NULL DEFAULT 'Tunai',
  ADD COLUMN IF NOT EXISTS payment_status text NOT NULL DEFAULT 'unpaid',
  ADD COLUMN IF NOT EXISTS paid_at timestamptz,
  ADD COLUMN IF NOT EXISTS commission_rate numeric NOT NULL DEFAULT 0.15,
  ADD COLUMN IF NOT EXISTS commission_amount numeric NOT NULL DEFAULT 0;

ALTER TABLE public.orders
  DROP CONSTRAINT IF EXISTS orders_payment_status_check;
ALTER TABLE public.orders
  ADD CONSTRAINT orders_payment_status_check
  CHECK (payment_status IN ('unpaid', 'paid'));

-- Tabel Invoice Komisi 15% per periode ke mitra (penghasilan jasa platform PT)
CREATE TABLE IF NOT EXISTS public.commission_invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_number text NOT NULL UNIQUE,
  mitra_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  period_start date NOT NULL,
  period_end date NOT NULL,
  order_count integer NOT NULL DEFAULT 0,
  gross_order_total numeric NOT NULL DEFAULT 0,
  commission_rate numeric NOT NULL DEFAULT 0.15,
  commission_amount numeric NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'unpaid'
    CHECK (status IN ('unpaid', 'paid', 'overdue', 'cancelled')),
  due_date date NOT NULL,
  paid_at timestamptz,
  payment_reference text,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_commission_invoices_mitra ON public.commission_invoices(mitra_id);
CREATE INDEX IF NOT EXISTS idx_commission_invoices_status ON public.commission_invoices(status, due_date);

CREATE TABLE IF NOT EXISTS public.commission_invoice_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id uuid NOT NULL REFERENCES public.commission_invoices(id) ON DELETE CASCADE,
  order_id text NOT NULL UNIQUE,
  order_total numeric NOT NULL DEFAULT 0,
  commission_amount numeric NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_commission_invoice_items_inv ON public.commission_invoice_items(invoice_id);

GRANT SELECT ON public.commission_invoices TO authenticated;
GRANT SELECT ON public.commission_invoice_items TO authenticated;
ALTER TABLE public.commission_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.commission_invoice_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "commission_invoices_select_own_or_admin" ON public.commission_invoices;
CREATE POLICY "commission_invoices_select_own_or_admin"
  ON public.commission_invoices FOR SELECT TO authenticated
  USING (mitra_id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS "commission_invoice_items_select_own_or_admin" ON public.commission_invoice_items;
CREATE POLICY "commission_invoice_items_select_own_or_admin"
  ON public.commission_invoice_items FOR SELECT TO authenticated
  USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.commission_invoices ci
      WHERE ci.id = commission_invoice_items.invoice_id
        AND ci.mitra_id = auth.uid()
    )
  );

-- RPC: Buat pesanan pada keberangkatan mitra (TANPA saldo/deposit/escrow!)
-- Kuota penuh -> otomatis tutup status = 'full' & beritahu mitra.
CREATE OR REPLACE FUNCTION public.create_partner_booking(
  p_trip_id uuid,
  p_customer_id uuid,
  p_service_type text,
  p_seats_booked integer DEFAULT 0,
  p_cargo_weight_kg numeric DEFAULT 0,
  p_pickup_address text DEFAULT '',
  p_dropoff_address text DEFAULT '',
  p_item_description text DEFAULT '',
  p_total_price numeric DEFAULT 0,
  p_payment_method text DEFAULT 'Tunai'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_trip record;
  v_mitra_id uuid;
  v_units integer := 1;
  v_new_terisi integer;
  v_new_seats integer;
  v_new_cargo numeric;
  v_now_full boolean := false;
  v_order_id uuid;
  v_commission numeric := 0;
  v_effective_price numeric := COALESCE(p_total_price, 0);
BEGIN
  IF auth.uid() IS NULL OR auth.uid() <> p_customer_id THEN
    RAISE EXCEPTION 'Autentikasi pelanggan tidak valid.';
  END IF;

  SELECT *
  INTO v_trip
  FROM public.trips
  WHERE id = p_trip_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Keberangkatan mitra tidak ditemukan.';
  END IF;

  v_mitra_id := COALESCE(v_trip.mitra_id, v_trip.driver_id);

  IF NOT public.is_mitra_eligible_for_listing(v_mitra_id) THEN
    RAISE EXCEPTION 'Mitra ini belum terverifikasi dokumen izinnya, dokumen kedaluwarsa, atau sedang disuspend.';
  END IF;

  IF v_trip.status <> 'scheduled' THEN
    RAISE EXCEPTION 'Keberangkatan mitra sudah ditutup atau kuota penuh (status: %).', v_trip.status;
  END IF;

  v_new_seats := COALESCE(v_trip.available_seats, 0);
  v_new_cargo := COALESCE(v_trip.available_cargo_kg, 0);

  IF p_service_type = 'seat' THEN
    v_units := GREATEST(COALESCE(p_seats_booked, 1), 1);
    IF v_units > v_new_seats THEN
      RAISE EXCEPTION 'Kuota kursi mitra tidak mencukupi (tersisa % kursi).', v_new_seats;
    END IF;
    v_new_seats := v_new_seats - v_units;
    IF v_effective_price <= 0 THEN
      v_effective_price := COALESCE(v_trip.price_per_seat, 0) * v_units;
    END IF;
  ELSIF p_service_type = 'charter' THEN
    v_units := GREATEST(COALESCE(v_trip.kapasitas, v_new_seats, 1), 1);
    v_new_seats := 0;
    IF v_effective_price <= 0 THEN
      v_effective_price := COALESCE(v_trip.charter_price, 0);
    END IF;
  ELSIF p_service_type = 'parcel' THEN
    v_units := 1;
    IF COALESCE(p_cargo_weight_kg, 0) > v_new_cargo THEN
      RAISE EXCEPTION 'Kapasitas kargo mitra tidak mencukupi.';
    END IF;
    v_new_cargo := GREATEST(v_new_cargo - COALESCE(p_cargo_weight_kg, 0), 0);
    IF v_effective_price <= 0 THEN
      v_effective_price := CEIL(COALESCE(v_trip.price_per_kg, 0) * COALESCE(p_cargo_weight_kg, 0));
    END IF;
  ELSIF p_service_type = 'full_cargo' THEN
    v_units := GREATEST(COALESCE(v_trip.kapasitas, 1), 1);
    v_new_cargo := 0;
    IF v_effective_price <= 0 THEN
      v_effective_price := COALESCE(v_trip.charter_price, 0);
    END IF;
  ELSE
    RAISE EXCEPTION 'Jenis layanan tidak dikenal: %', p_service_type;
  END IF;

  v_new_terisi := LEAST(COALESCE(v_trip.terisi, 0) + v_units, GREATEST(COALESCE(v_trip.kapasitas, 1), 1));
  v_now_full := (v_new_terisi >= GREATEST(COALESCE(v_trip.kapasitas, 1), 1))
    OR (p_service_type IN ('seat', 'charter') AND v_new_seats <= 0)
    OR (p_service_type = 'full_cargo' AND v_new_cargo <= 0);

  -- Komisi 15% dicatat untuk invoice komisi berkala (BUKAN escrow/potong saldo)
  v_commission := CEIL(v_effective_price * 0.15);

  INSERT INTO public.orders (
    trip_id,
    customer_id,
    service_type,
    seats_booked,
    cargo_weight_kg,
    pickup_address,
    dropoff_address,
    item_description,
    total_price,
    status,
    payment_flow,
    payment_method,
    payment_status,
    commission_rate,
    commission_amount
  )
  VALUES (
    p_trip_id,
    p_customer_id,
    p_service_type,
    COALESCE(p_seats_booked, 0),
    COALESCE(p_cargo_weight_kg, 0),
    p_pickup_address,
    p_dropoff_address,
    p_item_description,
    v_effective_price,
    'pending',
    'direct_to_partner',
    COALESCE(NULLIF(trim(p_payment_method), ''), 'Tunai'),
    'unpaid',
    0.15,
    v_commission
  )
  RETURNING id INTO v_order_id;

  UPDATE public.trips
  SET
    available_seats = v_new_seats,
    available_cargo_kg = v_new_cargo,
    terisi = v_new_terisi,
    status = CASE WHEN v_now_full THEN 'full' ELSE status END,
    quota_full_notified = CASE WHEN v_now_full THEN true ELSE quota_full_notified END
  WHERE id = p_trip_id;

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'trip_id', p_trip_id,
    'mitra_id', v_mitra_id,
    'total_price', v_effective_price,
    'commission_rate', 0.15,
    'commission_amount', v_commission,
    'payment_flow', 'direct_to_partner',
    'payment_status', 'unpaid',
    'trip_now_full', v_now_full,
    'terisi', v_new_terisi,
    'kapasitas', COALESCE(v_trip.kapasitas, 1)
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_partner_booking(uuid, uuid, text, integer, numeric, text, text, text, numeric, text) TO authenticated;

-- Wrapper kompatibilitas jika client lama memanggil create_booking_and_hold_fee:
-- TIDAK lagi menahan saldo/escrow; langsung meneruskan ke create_partner_booking.
CREATE OR REPLACE FUNCTION public.create_booking_and_hold_fee(
  p_trip_id uuid,
  p_customer_id uuid,
  p_service_type text,
  p_seats_booked integer DEFAULT 0,
  p_cargo_weight_kg numeric DEFAULT 0,
  p_pickup_address text DEFAULT '',
  p_dropoff_address text DEFAULT '',
  p_item_description text DEFAULT '',
  p_total_price numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  RETURN public.create_partner_booking(
    p_trip_id,
    p_customer_id,
    p_service_type,
    p_seats_booked,
    p_cargo_weight_kg,
    p_pickup_address,
    p_dropoff_address,
    p_item_description,
    p_total_price,
    'Tunai'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_booking_and_hold_fee(uuid, uuid, text, integer, numeric, text, text, text, numeric) TO authenticated;

-- RPC: Catat status pembayaran langsung ke mitra = 'paid' ("dibayar")
CREATE OR REPLACE FUNCTION public.mark_order_direct_paid(
  p_order_id uuid,
  p_payment_method text DEFAULT 'Tunai'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_order record;
BEGIN
  IF NOT public.is_order_participant(p_order_id::text) AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Anda tidak memiliki izin memperbarui status pembayaran pesanan ini.';
  END IF;

  UPDATE public.orders
  SET
    payment_status = 'paid',
    payment_method = COALESCE(NULLIF(trim(p_payment_method), ''), payment_method, 'Tunai'),
    paid_at = now()
  WHERE id = p_order_id
  RETURNING id, payment_status, payment_method, paid_at INTO v_order;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan.';
  END IF;

  RETURN jsonb_build_object(
    'order_id', v_order.id,
    'payment_status', v_order.payment_status,
    'payment_method', v_order.payment_method,
    'paid_at', v_order.paid_at
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.mark_order_direct_paid(uuid, text) TO authenticated;

-- Perbarui server_calculate_trip_price: membaca harga yg diinput mitra & komisi invoice 15%
CREATE OR REPLACE FUNCTION public.server_calculate_trip_price(
  p_trip_id uuid,
  p_service_type text,
  p_seats_booked integer DEFAULT 0,
  p_cargo_weight_kg numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_trip record;
  v_total numeric := 0;
  v_commission numeric := 0;
BEGIN
  SELECT id, status, available_seats, available_cargo_kg,
         price_per_seat, price_per_kg, charter_price,
         COALESCE(mitra_id, driver_id) AS mitra_id, kapasitas, terisi, COALESCE(berangkat_at, departure_time) AS berangkat_at
  INTO v_trip
  FROM public.trips
  WHERE id = p_trip_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Keberangkatan mitra tidak ditemukan.';
  END IF;

  IF v_trip.status <> 'scheduled' THEN
    RAISE EXCEPTION 'Keberangkatan ini sudah penuh atau ditutup (status: %).', v_trip.status;
  END IF;

  IF p_service_type = 'seat' THEN
    IF p_seats_booked IS NULL OR p_seats_booked < 1 THEN
      RAISE EXCEPTION 'Jumlah kursi minimal 1.';
    END IF;
    IF p_seats_booked > COALESCE(v_trip.available_seats, 0) THEN
      RAISE EXCEPTION 'Kuota kursi mitra tidak mencukupi.';
    END IF;
    v_total := COALESCE(v_trip.price_per_seat, 0) * p_seats_booked;
  ELSIF p_service_type = 'parcel' THEN
    IF p_cargo_weight_kg IS NULL OR p_cargo_weight_kg <= 0 THEN
      RAISE EXCEPTION 'Berat paket harus lebih dari 0 Kg.';
    END IF;
    IF p_cargo_weight_kg > COALESCE(v_trip.available_cargo_kg, 0) THEN
      RAISE EXCEPTION 'Kapasitas kargo mitra tidak mencukupi.';
    END IF;
    v_total := CEIL(COALESCE(v_trip.price_per_kg, 0) * p_cargo_weight_kg);
  ELSIF p_service_type IN ('charter', 'full_cargo') THEN
    v_total := COALESCE(v_trip.charter_price, 0);
  ELSE
    RAISE EXCEPTION 'Jenis layanan tidak dikenal: %', p_service_type;
  END IF;

  -- Komisi 15% ditagihkan via invoice berkala ke mitra (bukan escrow)
  v_commission := CEIL(v_total * 0.15);

  RETURN jsonb_build_object(
    'trip_id', v_trip.id,
    'mitra_id', v_trip.mitra_id,
    'service_type', p_service_type,
    'total_price', v_total,
    'commission_rate', 0.15,
    'commission_invoice_fee', v_commission,
    'payment_flow', 'direct_to_partner',
    'currency', 'IDR'
  );
END;
$$;

-- Nonaktifkan alur top-up & withdraw lama (Kepatuhan PBI 20/6/2018)
CREATE OR REPLACE FUNCTION public.server_request_withdrawal(
  p_amount numeric,
  p_channel text,
  p_account_number text,
  p_account_name text,
  p_fee numeric DEFAULT 0,
  p_ref_code text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  RAISE EXCEPTION 'Fitur saldo & penarikan dana telah dihapus sesuai PBI 20/6/2018. Pembayaran pelanggan langsung ke mitra dan komisi 15%% ditagihkan melalui Invoice Komisi.';
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_approve_topup(
  p_topup_id uuid,
  p_approve boolean,
  p_admin_note text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  RAISE EXCEPTION 'Fitur top-up saldo & verifikasi bukti transfer deposit telah dihapus sesuai PBI 20/6/2018. Gunakan alur Invoice Komisi 15%%.';
END;
$$;

-- RPC Admin: Generate Invoice Komisi 15% per periode
CREATE OR REPLACE FUNCTION public.admin_generate_commission_invoices(
  p_period_start date,
  p_period_end date,
  p_commission_rate numeric DEFAULT 0.15
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_row record;
  v_inv_id uuid;
  v_inv_no text;
  v_created integer := 0;
  v_total_comm numeric := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  IF p_period_end < p_period_start THEN
    RAISE EXCEPTION 'Tanggal akhir periode tidak boleh sebelum tanggal mulai.';
  END IF;

  FOR v_row IN
    SELECT
      COALESCE(t.mitra_id, t.driver_id) AS mitra_id,
      COUNT(o.id)::integer AS order_count,
      COALESCE(SUM(o.total_price), 0) AS gross_total
    FROM public.orders o
    JOIN public.trips t ON t.id = o.trip_id
    WHERE lower(COALESCE(o.status, '')) IN ('completed', 'finished', 'done', 'selesai')
      AND COALESCE(o.paid_at, now())::date BETWEEN p_period_start AND p_period_end
      AND NOT EXISTS (
        SELECT 1 FROM public.commission_invoice_items cii
        WHERE cii.order_id = o.id::text
      )
    GROUP BY COALESCE(t.mitra_id, t.driver_id)
    HAVING COUNT(o.id) > 0 AND COALESCE(SUM(o.total_price), 0) > 0
  LOOP
    v_inv_no := 'INV-LAJU-' || to_char(now(), 'YYYYMMDD') || '-' || upper(substring(replace(gen_random_uuid()::text, '-', ''), 1, 6));

    INSERT INTO public.commission_invoices (
      invoice_number,
      mitra_id,
      period_start,
      period_end,
      order_count,
      gross_order_total,
      commission_rate,
      commission_amount,
      status,
      due_date,
      notes
    )
    VALUES (
      v_inv_no,
      v_row.mitra_id,
      p_period_start,
      p_period_end,
      v_row.order_count,
      v_row.gross_total,
      p_commission_rate,
      CEIL(v_row.gross_total * p_commission_rate),
      'unpaid',
      (p_period_end + INTERVAL '7 days')::date,
      'Tagihan jasa aplikasi platform (komisi ' || ROUND(p_commission_rate * 100)::text || '%) — bukan dana titipan/escrow.'
    )
    RETURNING id INTO v_inv_id;

    INSERT INTO public.commission_invoice_items (invoice_id, order_id, order_total, commission_amount)
    SELECT
      v_inv_id,
      o.id::text,
      COALESCE(o.total_price, 0),
      CEIL(COALESCE(o.total_price, 0) * p_commission_rate)
    FROM public.orders o
    JOIN public.trips t ON t.id = o.trip_id
    WHERE COALESCE(t.mitra_id, t.driver_id) = v_row.mitra_id
      AND lower(COALESCE(o.status, '')) IN ('completed', 'finished', 'done', 'selesai')
      AND COALESCE(o.paid_at, now())::date BETWEEN p_period_start AND p_period_end
      AND NOT EXISTS (
        SELECT 1 FROM public.commission_invoice_items cii
        WHERE cii.order_id = o.id::text
      );

    v_created := v_created + 1;
    v_total_comm := v_total_comm + CEIL(v_row.gross_total * p_commission_rate);
  END LOOP;

  RETURN jsonb_build_object(
    'invoices_created', v_created,
    'total_commission', v_total_comm,
    'period_start', p_period_start,
    'period_end', p_period_end
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_generate_commission_invoices(date, date, numeric) TO authenticated;

-- RPC Admin: Tandai Invoice Komisi Lunas
CREATE OR REPLACE FUNCTION public.admin_mark_invoice_paid(
  p_invoice_id uuid,
  p_payment_reference text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_inv record;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  UPDATE public.commission_invoices
  SET
    status = 'paid',
    paid_at = now(),
    payment_reference = COALESCE(NULLIF(trim(p_payment_reference), ''), 'Transfer ke Rekening PT')
  WHERE id = p_invoice_id
  RETURNING id, invoice_number, status, paid_at INTO v_inv;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice komisi tidak ditemukan.';
  END IF;

  RETURN jsonb_build_object(
    'invoice_id', v_inv.id,
    'invoice_number', v_inv.invoice_number,
    'status', v_inv.status,
    'paid_at', v_inv.paid_at
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_mark_invoice_paid(uuid, text) TO authenticated;

-- ----------------------------------------------------------------------------
-- 5. VERIFIKASI DOKUMEN IZIN, PENGINGAT KEDALUWARSA & EKSPOR DATA REGULATOR
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_verify_partner_document(
  p_doc_id uuid,
  p_status text,
  p_rejection_reason text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_doc record;
  v_all_mandatory_valid boolean;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  IF p_status NOT IN ('verified', 'rejected', 'pending', 'expired') THEN
    RAISE EXCEPTION 'Status dokumen tidak valid: %', p_status;
  END IF;

  UPDATE public.partner_documents
  SET
    verification_status = p_status,
    rejection_reason = CASE WHEN p_status = 'rejected' THEN NULLIF(trim(p_rejection_reason), '') ELSE NULL END,
    verified_by = auth.uid(),
    verified_at = now(),
    updated_at = now()
  WHERE id = p_doc_id
  RETURNING * INTO v_doc;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Dokumen izin mitra tidak ditemukan.';
  END IF;

  -- Evaluasi ulang kelayakan mitra (STNK + SIM + Asuransi terverifikasi & belum kedaluwarsa,
  -- serta tidak ada dokumen KIR / Izin Trayek yang kedaluwarsa atau ditolak)
  SELECT
    EXISTS (
      SELECT 1 FROM public.partner_documents d
      WHERE d.mitra_id = v_doc.mitra_id AND d.doc_type = 'stnk'
        AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
    )
    AND EXISTS (
      SELECT 1 FROM public.partner_documents d
      WHERE d.mitra_id = v_doc.mitra_id AND d.doc_type = 'sim'
        AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
    )
    AND EXISTS (
      SELECT 1 FROM public.partner_documents d
      WHERE d.mitra_id = v_doc.mitra_id AND d.doc_type = 'asuransi'
        AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.partner_documents d
      WHERE d.mitra_id = v_doc.mitra_id
        AND d.doc_type IN ('kir', 'izin_trayek', 'stnk', 'sim', 'asuransi')
        AND (d.verification_status IN ('expired', 'rejected') OR d.expires_at < CURRENT_DATE)
    )
  INTO v_all_mandatory_valid;

  UPDATE public.users
  SET partner_status = CASE
    WHEN partner_status = 'suspended' THEN 'suspended'
    WHEN v_all_mandatory_valid THEN 'verified'
    WHEN p_status = 'expired' THEN 'expired_docs'
    ELSE 'pending_verification'
  END
  WHERE id = v_doc.mitra_id;

  RETURN jsonb_build_object(
    'doc_id', v_doc.id,
    'mitra_id', v_doc.mitra_id,
    'verification_status', v_doc.verification_status,
    'mitra_eligible', v_all_mandatory_valid
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_verify_partner_document(uuid, text, text) TO authenticated;

-- Cron/FCM Helper: tandai dokumen lewat jatuh tempo sebagai 'expired' & kembalikan daftar yang perlu diingatkan (<= 30 hari)
CREATE OR REPLACE FUNCTION public.expire_overdue_partner_documents()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_expired_count integer := 0;
  v_alerts jsonb := '[]'::jsonb;
BEGIN
  -- 1. Tandai dokumen kedaluwarsa
  WITH expired_docs AS (
    UPDATE public.partner_documents
    SET verification_status = 'expired', updated_at = now()
    WHERE expires_at < CURRENT_DATE
      AND verification_status <> 'expired'
    RETURNING mitra_id
  )
  SELECT COUNT(*) INTO v_expired_count FROM expired_docs;

  -- 2. Nonaktifkan status tampil mitra yang punya dokumen wajib kedaluwarsa
  UPDATE public.users u
  SET partner_status = 'expired_docs'
  WHERE u.partner_status = 'verified'
    AND EXISTS (
      SELECT 1 FROM public.partner_documents d
      WHERE d.mitra_id = u.id
        AND d.doc_type IN ('kir', 'izin_trayek', 'stnk', 'sim', 'asuransi')
        AND (d.verification_status = 'expired' OR d.expires_at < CURRENT_DATE)
    );

  -- 3. Kumpulkan dokumen yang kedaluwarsa atau akan kedaluwarsa dalam <= 30 hari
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

GRANT EXECUTE ON FUNCTION public.expire_overdue_partner_documents() TO service_role;
GRANT EXECUTE ON FUNCTION public.expire_overdue_partner_documents() TO authenticated;

-- RPC Admin: Ekspor Data Mitra & Izin untuk Akses Regulator (Kemenhub / Dishub / Komdigi)
CREATE OR REPLACE FUNCTION public.admin_export_regulator_partners()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_result jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: hanya admin / akses regulator resmi.';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'mitra_id', u.id,
        'nama_mitra', u.full_name,
        'telepon', u.phone,
        'status_mitra', u.partner_status,
        'disuspend_sejak', u.suspended_at,
        'alasan_suspend', u.suspended_reason,
        'perjanjian_kemitraan_disetujui', u.partnership_agreed_at,
        'versi_perjanjian', u.partnership_agreement_version,
        'armada', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'plate_number', v.plate_number,
            'vehicle_name', v.vehicle_name,
            'vehicle_type', v.vehicle_type,
            'verification_status', v.verification_status
          ))
          FROM public.vehicles v WHERE v.driver_id = u.id
        ), '[]'::jsonb),
        'dokumen_izin', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'doc_type', d.doc_type,
            'doc_number', d.doc_number,
            'expires_at', d.expires_at,
            'verification_status', d.verification_status
          ))
          FROM public.partner_documents d WHERE d.mitra_id = u.id
        ), '[]'::jsonb),
        'rating_rata_rata', COALESCE((
          SELECT ROUND(AVG(r.rating)::numeric, 2) FROM public.order_ratings r WHERE r.driver_id = u.id
        ), 5.0)
      )
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.users u
  WHERE EXISTS (SELECT 1 FROM public.vehicles v WHERE v.driver_id = u.id)
     OR EXISTS (SELECT 1 FROM public.partner_documents d WHERE d.mitra_id = u.id);

  RETURN jsonb_build_object(
    'exported_at', now(),
    'penyelenggara_aplikasi', 'PT Laju Teknologi Transportasi (Penyelenggara Sistem Elektronik / Fasilitator)',
    'total_mitra', jsonb_array_length(v_result),
    'partners', v_result
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_export_regulator_partners() TO authenticated;

-- ----------------------------------------------------------------------------
-- 6. LAPORAN PELANGGARAN & MEKANISME SUSPEND MITRA
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.partner_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id text,
  reporter_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  mitra_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category text NOT NULL CHECK (
    category IN ('keselamatan', 'dokumen_tidak_sesuai', 'kerusakan_barang', 'perilaku', 'tarif_tidak_sesuai', 'lainnya')
  ),
  description text NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'investigating', 'resolved', 'dismissed')),
  admin_action text,
  created_at timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz
);

CREATE INDEX IF NOT EXISTS idx_partner_reports_mitra ON public.partner_reports(mitra_id);
CREATE INDEX IF NOT EXISTS idx_partner_reports_status ON public.partner_reports(status);

GRANT SELECT, INSERT, UPDATE ON public.partner_reports TO authenticated;
ALTER TABLE public.partner_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "partner_reports_select_own_or_admin" ON public.partner_reports;
CREATE POLICY "partner_reports_select_own_or_admin"
  ON public.partner_reports FOR SELECT TO authenticated
  USING (reporter_id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS "partner_reports_insert_reporter" ON public.partner_reports;
CREATE POLICY "partner_reports_insert_reporter"
  ON public.partner_reports FOR INSERT TO authenticated
  WITH CHECK (reporter_id = auth.uid());

DROP POLICY IF EXISTS "partner_reports_update_admin" ON public.partner_reports;
CREATE POLICY "partner_reports_update_admin"
  ON public.partner_reports FOR UPDATE TO authenticated
  USING (public.is_admin()) WITH CHECK (public.is_admin());

-- RPC Admin: Suspend / Aktifkan Kembali Mitra
CREATE OR REPLACE FUNCTION public.admin_set_partner_suspension(
  p_mitra_id uuid,
  p_suspend boolean,
  p_reason text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  IF p_suspend THEN
    UPDATE public.users
    SET
      partner_status = 'suspended',
      suspended_reason = COALESCE(NULLIF(trim(p_reason), ''), 'Pelanggaran ketentuan kemitraan / keselamatan.'),
      suspended_at = now()
    WHERE id = p_mitra_id;

    -- Tutup otomatis seluruh keberangkatan aktif mitra yang disuspend
    UPDATE public.trips
    SET status = 'cancelled'
    WHERE COALESCE(mitra_id, driver_id) = p_mitra_id
      AND status = 'scheduled';
  ELSE
    UPDATE public.users
    SET
      partner_status = CASE
        WHEN EXISTS (
          SELECT 1 FROM public.partner_documents d
          WHERE d.mitra_id = p_mitra_id AND d.doc_type = 'stnk'
            AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
        )
        AND EXISTS (
          SELECT 1 FROM public.partner_documents d
          WHERE d.mitra_id = p_mitra_id AND d.doc_type = 'sim'
            AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
        )
        AND EXISTS (
          SELECT 1 FROM public.partner_documents d
          WHERE d.mitra_id = p_mitra_id AND d.doc_type = 'asuransi'
            AND d.verification_status = 'verified' AND d.expires_at >= CURRENT_DATE
        )
        THEN 'verified'
        ELSE 'pending_verification'
      END,
      suspended_reason = NULL,
      suspended_at = NULL
    WHERE id = p_mitra_id;
  END IF;

  RETURN jsonb_build_object(
    'mitra_id', p_mitra_id,
    'suspended', p_suspend,
    'reason', CASE WHEN p_suspend THEN p_reason ELSE NULL END
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_set_partner_suspension(uuid, boolean, text) TO authenticated;

-- RPC Admin: Selesaikan laporan pelanggaran + opsional suspend mitra
CREATE OR REPLACE FUNCTION public.admin_resolve_partner_report(
  p_report_id uuid,
  p_status text,
  p_admin_action text DEFAULT '',
  p_suspend_mitra boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_rep record;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: akun Anda bukan admin terdaftar.';
  END IF;

  UPDATE public.partner_reports
  SET
    status = p_status,
    admin_action = NULLIF(trim(p_admin_action), ''),
    resolved_at = CASE WHEN p_status IN ('resolved', 'dismissed') THEN now() ELSE NULL END
  WHERE id = p_report_id
  RETURNING * INTO v_rep;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Laporan pelanggaran tidak ditemukan.';
  END IF;

  IF p_suspend_mitra THEN
    PERFORM public.admin_set_partner_suspension(
      v_rep.mitra_id,
      true,
      COALESCE(NULLIF(trim(p_admin_action), ''), 'Disuspend berdasarkan laporan pelanggaran #' || left(v_rep.id::text, 8))
    );
  END IF;

  RETURN jsonb_build_object(
    'report_id', v_rep.id,
    'status', v_rep.status,
    'mitra_suspended', p_suspend_mitra
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_resolve_partner_report(uuid, text, text, boolean) TO authenticated;

-- ----------------------------------------------------------------------------
-- 7. REALTIME PUBLICATION
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.commission_invoices;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.partner_documents;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.partner_reports;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
