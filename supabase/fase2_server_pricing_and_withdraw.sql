-- ============================================================================
-- TRAVEL & KARGO — FASE 2: LOGIKA SENSITIF DI SERVER (HARGA & PENARIKAN SALDO)
-- Jalankan sekali di Supabase Dashboard -> SQL Editor (idempotent)
-- ============================================================================

-- 1. Hitung harga & komisi resmi di sisi server (anti-manipulasi harga dari client)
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
         price_per_seat, price_per_kg, charter_price
  INTO v_trip
  FROM public.trips
  WHERE id = p_trip_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Jadwal tidak ditemukan.';
  END IF;

  IF v_trip.status <> 'scheduled' THEN
    RAISE EXCEPTION 'Jadwal ini sudah tidak aktif (status: %).', v_trip.status;
  END IF;

  IF p_service_type = 'seat' THEN
    IF p_seats_booked IS NULL OR p_seats_booked < 1 THEN
      RAISE EXCEPTION 'Jumlah kursi minimal 1.';
    END IF;
    IF p_seats_booked > COALESCE(v_trip.available_seats, 0) THEN
      RAISE EXCEPTION 'Sisa kursi tidak mencukupi.';
    END IF;
    v_total := COALESCE(v_trip.price_per_seat, 0) * p_seats_booked;
  ELSIF p_service_type = 'parcel' THEN
    IF p_cargo_weight_kg IS NULL OR p_cargo_weight_kg <= 0 THEN
      RAISE EXCEPTION 'Berat paket harus lebih dari 0 Kg.';
    END IF;
    IF p_cargo_weight_kg > COALESCE(v_trip.available_cargo_kg, 0) THEN
      RAISE EXCEPTION 'Kapasitas kargo tidak mencukupi.';
    END IF;
    v_total := CEIL(COALESCE(v_trip.price_per_kg, 0) * p_cargo_weight_kg);
  ELSIF p_service_type IN ('charter', 'full_cargo') THEN
    v_total := COALESCE(v_trip.charter_price, 0);
  ELSE
    RAISE EXCEPTION 'Jenis layanan tidak dikenal: %', p_service_type;
  END IF;

  v_commission := CEIL(v_total * 0.10);

  RETURN jsonb_build_object(
    'trip_id', v_trip.id,
    'service_type', p_service_type,
    'total_price', v_total,
    'commission_fee', v_commission,
    'currency', 'IDR'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.server_calculate_trip_price(uuid, text, integer, numeric) TO authenticated;

-- Pastikan CHECK constraint wallet_transactions.type mengizinkan 'withdraw'
ALTER TABLE public.wallet_transactions
  DROP CONSTRAINT IF EXISTS wallet_transactions_type_check;
ALTER TABLE public.wallet_transactions
  ADD CONSTRAINT wallet_transactions_type_check
  CHECK (type IN ('topup', 'commission', 'withdraw', 'withdrawal', 'penalty', 'refund', 'hold', 'release', 'deduct', 'payout', 'adjustment'));

-- 2. Penarikan saldo atomik di sisi server (pakai FOR UPDATE lock untuk cegah double-withdraw)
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
DECLARE
  v_uid uuid := auth.uid();
  v_balance numeric;
  v_new_balance numeric;
  v_net numeric;
  v_ref text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Harus login untuk melakukan penarikan.';
  END IF;

  IF p_amount IS NULL OR p_amount < 20000 THEN
    RAISE EXCEPTION 'Minimal penarikan adalah Rp 20.000.';
  END IF;

  IF p_fee IS NULL OR p_fee < 0 OR p_fee >= p_amount THEN
    RAISE EXCEPTION 'Biaya penarikan tidak valid.';
  END IF;

  -- Kunci baris dompet agar tidak bisa double-withdraw secara bersamaan
  SELECT available_balance
  INTO v_balance
  FROM public.driver_wallets
  WHERE driver_id = v_uid
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Dompet mitra tidak ditemukan.';
  END IF;

  IF v_balance < p_amount THEN
    RAISE EXCEPTION 'Saldo tidak mencukupi (tersedia: Rp %, diminta: Rp %).', v_balance, p_amount;
  END IF;

  v_new_balance := v_balance - p_amount;
  v_net := p_amount - p_fee;
  v_ref := COALESCE(NULLIF(trim(p_ref_code), ''), 'WD-' || extract(epoch from now())::bigint::text);

  UPDATE public.driver_wallets
  SET available_balance = v_new_balance
  WHERE driver_id = v_uid;

  INSERT INTO public.wallet_transactions (driver_id, amount, type, description)
  VALUES (
    v_uid,
    -p_amount,
    'withdraw',
    format('Penarikan %s (%s a.n. %s) • Biaya Rp %s [%s]', p_channel, p_account_number, p_account_name, p_fee, v_ref)
  );

  RETURN jsonb_build_object(
    'status', 'disetujui',
    'ref_code', v_ref,
    'amount', p_amount,
    'fee', p_fee,
    'net_received', v_net,
    'available_balance', v_new_balance
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.server_request_withdrawal(numeric, text, text, text, numeric, text) TO authenticated;
