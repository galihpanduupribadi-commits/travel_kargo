-- ============================================================
-- FASE 6: Push Notification Device Tokens (Firebase FCM)
-- Jalankan di Supabase SQL Editor (aman dijalankan berulang)
-- ============================================================

create table if not exists public.user_device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  fcm_token text not null,
  app_role text not null default 'customer' check (app_role in ('customer', 'driver', 'admin')),
  platform text not null default 'android',
  updated_at timestamptz not null default now(),
  unique (user_id, fcm_token)
);

create index if not exists idx_user_device_tokens_user_id
  on public.user_device_tokens (user_id);

alter table public.user_device_tokens enable row level security;

drop policy if exists "Users manage own device tokens" on public.user_device_tokens;
create policy "Users manage own device tokens"
  on public.user_device_tokens
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);
