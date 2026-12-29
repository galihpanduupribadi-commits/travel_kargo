-- ============================================================================
-- TRAVEL & KARGO — FASE 1: SKEMA LENGKAP, RLS POLICY, & PRIVATE STORAGE
-- Jalankan sekali di Supabase Dashboard -> SQL Editor (idempotent / aman diulang)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. TABEL BARU & PELENGKAP (e-POD, Multi-Stop, Rating, Transaksi Dompet)
-- ----------------------------------------------------------------------------

-- 1a. Tabel bukti e-POD (Foto Muat / Serah Terima + Tanda Tangan + Geotag)
CREATE TABLE IF NOT EXISTS public.order_proofs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id text NOT NULL,
  driver_id uuid NOT NULL DEFAULT auth.uid(),
  stage text NOT NULL DEFAULT 'delivery', -- 'loading' | 'delivery'
  stage_label text,
  drop_point text,
  qr_verified boolean NOT NULL DEFAULT false,
  qr_code text,
  photo_count integer NOT NULL DEFAULT 0,
  photo_path text, -- path privat di bucket order_proofs (bukan public URL)
  condition text,
  surat_jalan text,
  recipient_name text,
  signed boolean NOT NULL DEFAULT false,
  lat double precision,
  lng double precision,
  note text,
  captured_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_order_proofs_order_id ON public.order_proofs(order_id);
CREATE INDEX IF NOT EXISTS idx_order_proofs_driver_id ON public.order_proofs(driver_id);

-- 1b. Tabel Multi-Stop (Titik Jemput / Antar Tambahan)
CREATE TABLE IF NOT EXISTS public.order_stops (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id text NOT NULL,
  stop_type text NOT NULL CHECK (stop_type IN ('pickup', 'dropoff')),
  stop_order integer NOT NULL DEFAULT 1,
  address text NOT NULL,
  lat double precision,
  lng double precision,
  status text NOT NULL DEFAULT 'pending', -- 'pending' | 'arrived' | 'completed'
  arrived_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_order_stops_order_id ON public.order_stops(order_id);

-- 1c. Tabel Rating & Ulasan Pelanggan
CREATE TABLE IF NOT EXISTS public.order_ratings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id text NOT NULL,
  customer_id uuid NOT NULL DEFAULT auth.uid(),
  driver_id uuid NOT NULL,
  rating integer NOT NULL CHECK (rating BETWEEN 1 AND 5),
  review text,
  tags text[],
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (order_id, customer_id)
);
CREATE INDEX IF NOT EXISTS idx_order_ratings_driver_id ON public.order_ratings(driver_id);

-- Trigger otomatis memperbarui rata-rata rating di driver_wallets
CREATE OR REPLACE FUNCTION public.refresh_driver_rating_avg()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  UPDATE public.driver_wallets
  SET rating_avg = COALESCE(
    (SELECT ROUND(AVG(rating)::numeric, 2) FROM public.order_ratings WHERE driver_id = NEW.driver_id),
    5.0
  )
  WHERE driver_id = NEW.driver_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_refresh_driver_rating_avg ON public.order_ratings;
CREATE TRIGGER trg_refresh_driver_rating_avg
AFTER INSERT OR UPDATE ON public.order_ratings
FOR EACH ROW
EXECUTE FUNCTION public.refresh_driver_rating_avg();

-- 1d. Tabel Transaksi Dompet Mitra (pastikan kolom driver_id ada)
CREATE TABLE IF NOT EXISTS public.wallet_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  driver_id uuid NOT NULL DEFAULT auth.uid(),
  order_id text,
  amount numeric NOT NULL,
  type text NOT NULL, -- 'topup' | 'commission' | 'withdraw' | 'penalty' | 'refund'
  description text,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.wallet_transactions
  ADD COLUMN IF NOT EXISTS driver_id uuid DEFAULT auth.uid();
ALTER TABLE public.wallet_transactions
  ADD COLUMN IF NOT EXISTS order_id text;
CREATE INDEX IF NOT EXISTS idx_wallet_transactions_driver_id ON public.wallet_transactions(driver_id);

-- 1e. Pastikan kolom stnk_photo_url (menyimpan storage path privat) ada di vehicles
ALTER TABLE public.vehicles
  ADD COLUMN IF NOT EXISTS stnk_photo_url text;

-- ----------------------------------------------------------------------------
-- 2. ROW LEVEL SECURITY (RLS) UNTUK SELURUH TABEL INTI
-- ----------------------------------------------------------------------------

-- Helper: cek apakah user saat ini adalah peserta (customer / driver) dari sebuah order
CREATE OR REPLACE FUNCTION public.is_order_participant(p_order_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.orders o
    LEFT JOIN public.trips t ON t.id = o.trip_id
    WHERE o.id::text = p_order_id
      AND (o.customer_id = auth.uid() OR t.driver_id = auth.uid())
  );
$$;

-- 2a. users
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "users_select_authenticated" ON public.users;
CREATE POLICY "users_select_authenticated"
  ON public.users FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "users_insert_own" ON public.users;
CREATE POLICY "users_insert_own"
  ON public.users FOR INSERT TO authenticated WITH CHECK (id = auth.uid());
DROP POLICY IF EXISTS "users_update_own" ON public.users;
CREATE POLICY "users_update_own"
  ON public.users FOR UPDATE TO authenticated USING (id = auth.uid()) WITH CHECK (id = auth.uid());

-- 2b. vehicles
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "vehicles_select_authenticated" ON public.vehicles;
CREATE POLICY "vehicles_select_authenticated"
  ON public.vehicles FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "vehicles_insert_own" ON public.vehicles;
CREATE POLICY "vehicles_insert_own"
  ON public.vehicles FOR INSERT TO authenticated WITH CHECK (driver_id = auth.uid());
DROP POLICY IF EXISTS "vehicles_update_own" ON public.vehicles;
CREATE POLICY "vehicles_update_own"
  ON public.vehicles FOR UPDATE TO authenticated USING (driver_id = auth.uid()) WITH CHECK (driver_id = auth.uid());
DROP POLICY IF EXISTS "vehicles_delete_own" ON public.vehicles;
CREATE POLICY "vehicles_delete_own"
  ON public.vehicles FOR DELETE TO authenticated USING (driver_id = auth.uid());

-- 2c. trips
ALTER TABLE public.trips ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "trips_select_authenticated" ON public.trips;
CREATE POLICY "trips_select_authenticated"
  ON public.trips FOR SELECT TO authenticated USING (status = 'scheduled' OR driver_id = auth.uid());
DROP POLICY IF EXISTS "trips_insert_own" ON public.trips;
CREATE POLICY "trips_insert_own"
  ON public.trips FOR INSERT TO authenticated WITH CHECK (driver_id = auth.uid());
DROP POLICY IF EXISTS "trips_update_own" ON public.trips;
CREATE POLICY "trips_update_own"
  ON public.trips FOR UPDATE TO authenticated USING (driver_id = auth.uid()) WITH CHECK (driver_id = auth.uid());
DROP POLICY IF EXISTS "trips_delete_own" ON public.trips;
CREATE POLICY "trips_delete_own"
  ON public.trips FOR DELETE TO authenticated USING (driver_id = auth.uid());

-- 2d. orders (ketat: hanya customer pemilik order & driver pemilik trip)
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "orders_select_participants" ON public.orders;
CREATE POLICY "orders_select_participants"
  ON public.orders FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.trips t
      WHERE t.id = orders.trip_id AND t.driver_id = auth.uid()
    )
  );
DROP POLICY IF EXISTS "orders_insert_customer" ON public.orders;
CREATE POLICY "orders_insert_customer"
  ON public.orders FOR INSERT TO authenticated
  WITH CHECK (customer_id = auth.uid());
DROP POLICY IF EXISTS "orders_update_participants" ON public.orders;
CREATE POLICY "orders_update_participants"
  ON public.orders FOR UPDATE TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.trips t
      WHERE t.id = orders.trip_id AND t.driver_id = auth.uid()
    )
  );

-- 2e. order_messages
ALTER TABLE public.order_messages ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "order_messages_select_participants" ON public.order_messages;
CREATE POLICY "order_messages_select_participants"
  ON public.order_messages FOR SELECT TO authenticated
  USING (public.is_order_participant(booking_id::text));
DROP POLICY IF EXISTS "order_messages_insert_participants" ON public.order_messages;
CREATE POLICY "order_messages_insert_participants"
  ON public.order_messages FOR INSERT TO authenticated
  WITH CHECK (sender_id = auth.uid() AND public.is_order_participant(booking_id::text));

-- 2f. order_proofs (e-POD)
GRANT SELECT, INSERT, UPDATE ON public.order_proofs TO authenticated;
ALTER TABLE public.order_proofs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "order_proofs_select_participants" ON public.order_proofs;
CREATE POLICY "order_proofs_select_participants"
  ON public.order_proofs FOR SELECT TO authenticated
  USING (driver_id = auth.uid() OR public.is_order_participant(order_id));
DROP POLICY IF EXISTS "order_proofs_insert_driver" ON public.order_proofs;
CREATE POLICY "order_proofs_insert_driver"
  ON public.order_proofs FOR INSERT TO authenticated
  WITH CHECK (driver_id = auth.uid());

-- 2g. order_stops (multi-stop)
GRANT SELECT, INSERT, UPDATE ON public.order_stops TO authenticated;
ALTER TABLE public.order_stops ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "order_stops_select_participants" ON public.order_stops;
CREATE POLICY "order_stops_select_participants"
  ON public.order_stops FOR SELECT TO authenticated
  USING (public.is_order_participant(order_id));
DROP POLICY IF EXISTS "order_stops_insert_participants" ON public.order_stops;
CREATE POLICY "order_stops_insert_participants"
  ON public.order_stops FOR INSERT TO authenticated
  WITH CHECK (public.is_order_participant(order_id));
DROP POLICY IF EXISTS "order_stops_update_participants" ON public.order_stops;
CREATE POLICY "order_stops_update_participants"
  ON public.order_stops FOR UPDATE TO authenticated
  USING (public.is_order_participant(order_id));

-- 2h. order_ratings
GRANT SELECT, INSERT, UPDATE ON public.order_ratings TO authenticated;
ALTER TABLE public.order_ratings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "order_ratings_select_authenticated" ON public.order_ratings;
CREATE POLICY "order_ratings_select_authenticated"
  ON public.order_ratings FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "order_ratings_insert_customer" ON public.order_ratings;
CREATE POLICY "order_ratings_insert_customer"
  ON public.order_ratings FOR INSERT TO authenticated
  WITH CHECK (customer_id = auth.uid());
DROP POLICY IF EXISTS "order_ratings_update_customer" ON public.order_ratings;
CREATE POLICY "order_ratings_update_customer"
  ON public.order_ratings FOR UPDATE TO authenticated
  USING (customer_id = auth.uid()) WITH CHECK (customer_id = auth.uid());

-- 2i. driver_wallets, topup_requests, wallet_transactions (ketat per driver)
ALTER TABLE public.driver_wallets ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "driver_wallets_select_own" ON public.driver_wallets;
CREATE POLICY "driver_wallets_select_own"
  ON public.driver_wallets FOR SELECT TO authenticated USING (driver_id = auth.uid());
DROP POLICY IF EXISTS "driver_wallets_update_own" ON public.driver_wallets;
CREATE POLICY "driver_wallets_update_own"
  ON public.driver_wallets FOR UPDATE TO authenticated USING (driver_id = auth.uid()) WITH CHECK (driver_id = auth.uid());

ALTER TABLE public.topup_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "topup_requests_select_own" ON public.topup_requests;
CREATE POLICY "topup_requests_select_own"
  ON public.topup_requests FOR SELECT TO authenticated USING (driver_id = auth.uid());
DROP POLICY IF EXISTS "topup_requests_insert_own" ON public.topup_requests;
CREATE POLICY "topup_requests_insert_own"
  ON public.topup_requests FOR INSERT TO authenticated WITH CHECK (driver_id = auth.uid());

GRANT SELECT, INSERT ON public.wallet_transactions TO authenticated;
ALTER TABLE public.wallet_transactions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "wallet_transactions_select_own" ON public.wallet_transactions;
CREATE POLICY "wallet_transactions_select_own"
  ON public.wallet_transactions FOR SELECT TO authenticated USING (driver_id = auth.uid());
DROP POLICY IF EXISTS "wallet_transactions_insert_own" ON public.wallet_transactions;
CREATE POLICY "wallet_transactions_insert_own"
  ON public.wallet_transactions FOR INSERT TO authenticated WITH CHECK (driver_id = auth.uid());

-- ----------------------------------------------------------------------------
-- 3. STORAGE BUCKET PRIVATE + SIGNED URL (KTP / SIM / STNK / e-POD)
-- ----------------------------------------------------------------------------

-- 3a. Ubah bucket stnk_documents (KTP/SIM/STNK/KIR) menjadi PRIVATE!
INSERT INTO storage.buckets (id, name, public)
VALUES ('stnk_documents', 'stnk_documents', false)
ON CONFLICT (id) DO UPDATE SET public = false;

-- Hapus policy public lama agar dokumen pribadi TIDAK bisa diakses tanpa Signed URL
DROP POLICY IF EXISTS "stnk_documents_select_public" ON storage.objects;

DROP POLICY IF EXISTS "stnk_documents_select_own" ON storage.objects;
CREATE POLICY "stnk_documents_select_own"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'stnk_documents'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

DROP POLICY IF EXISTS "stnk_documents_insert_own" ON storage.objects;
CREATE POLICY "stnk_documents_insert_own"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'stnk_documents'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

DROP POLICY IF EXISTS "stnk_documents_delete_own" ON storage.objects;
CREATE POLICY "stnk_documents_delete_own"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'stnk_documents'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

-- 3b. Buat bucket PRIVATE khusus bukti e-POD & foto muatan/chat
INSERT INTO storage.buckets (id, name, public)
VALUES ('order_proofs', 'order_proofs', false)
ON CONFLICT (id) DO UPDATE SET public = false;

DROP POLICY IF EXISTS "order_proofs_storage_select_auth" ON storage.objects;
CREATE POLICY "order_proofs_storage_select_auth"
ON storage.objects FOR SELECT TO authenticated
USING (bucket_id = 'order_proofs');

DROP POLICY IF EXISTS "order_proofs_storage_insert_own" ON storage.objects;
CREATE POLICY "order_proofs_storage_insert_own"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'order_proofs'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

-- ----------------------------------------------------------------------------
-- 4. REALTIME PUBLICATION
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.order_messages;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.order_proofs;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
