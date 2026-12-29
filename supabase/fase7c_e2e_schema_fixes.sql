-- ============================================================================
-- LAJU — FASE 7C: HOTFIX SKEMA HASIL UJI E2E LIVE
-- 1. Tambah kolom orders.item_description (dipakai create_partner_booking & Flutter)
-- 2. Perbarui CHECK constraint trips.status agar mengizinkan 'full' (tutup otomatis)
-- ============================================================================

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS item_description text;

ALTER TABLE public.trips
  DROP CONSTRAINT IF EXISTS trips_status_check;

ALTER TABLE public.trips
  ADD CONSTRAINT trips_status_check
  CHECK (status IN ('scheduled', 'full', 'departed', 'active', 'ongoing', 'completed', 'cancelled', 'canceled'));