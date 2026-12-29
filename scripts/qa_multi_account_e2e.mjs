#!/usr/bin/env node
/**
 * LAJU — Multi-Account End-to-End QA Test Suite (15 Skenario Penuh)
 *
 * Menguji seluruh alur nyata dengan 4 akun sementara:
 *   1. Customer A (pemesan)
 *   2. Customer B (penguji isolasi RLS — tidak boleh bisa mengintip order/chat Customer A)
 *   3. Mitra / Driver (armada, top-up, jadwal, chat, e-POD, penarikan saldo)
 *   4. Admin (verifikasi STNK/armada & approve top-up)
 *
 * Semua akun & data uji OTOMATIS DIHAPUS di blok finally setelah tes selesai.
 *
 * Cara jalankan (Windows PowerShell):
 *   $env:SUPABASE_SERVICE_ROLE_KEY="eyJ..."
 *   node D:\Projects\travel_kargo\scripts\qa_multi_account_e2e.mjs
 *
 * (Ambil service_role key di Supabase Dashboard -> Project Settings -> API -> service_role secret)
 * JANGAN PERNAH commit service_role key ke Git!
 */

const SUPABASE_URL = process.env.SUPABASE_URL || 'https://vjvvobgqzktuuvqubtvs.supabase.co';
const ANON_KEY = process.env.SUPABASE_ANON_KEY || 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG';
const SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || '';
const ADMIN_WEB = 'https://muddy-river-c322.galihpanduupribadi.workers.dev';
const LEGAL_WEB = 'https://nameless-tree-954d.galihpanduupribadi.workers.dev';

if (!SERVICE_ROLE_KEY) {
  console.error('\n[ERROR] SUPABASE_SERVICE_ROLE_KEY belum diisi!');
  console.error('Jalankan di PowerShell:');
  console.error('  $env:SUPABASE_SERVICE_ROLE_KEY="paste_service_role_key_disini"');
  console.error('  node D:\\Projects\\travel_kargo\\scripts\\qa_multi_account_e2e.mjs\n');
  process.exit(1);
}

const results = [];
function logResult(step, name, pass, detail = '') {
  results.push({ step, name, pass, detail });
  const icon = pass ? 'PASS' : 'FAIL';
  console.log(`[${icon}] #${String(step).padStart(2, '0')} ${name}${detail ? ` -> ${detail}` : ''}`);
}

async function req(url, options = {}) {
  const res = await fetch(url, options);
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { ok: res.ok, status: res.status, headers: res.headers, text, json };
}

function authHeaders(token, extra = {}) {
  return {
    apikey: ANON_KEY,
    Authorization: `Bearer ${token}`,
    'Content-Type': 'application/json',
    ...extra,
  };
}

function adminHeaders(extra = {}) {
  const headers = {
    apikey: SERVICE_ROLE_KEY,
    'Content-Type': 'application/json',
    ...extra,
  };
  // Legacy service_role JWT (eyJ...) butuh Authorization: Bearer;
  // format baru sb_secret_... cukup lewat header apikey agar tidak ditolak parser JWT PostgREST.
  if (!SERVICE_ROLE_KEY.startsWith('sb_secret_')) {
    headers.Authorization = `Bearer ${SERVICE_ROLE_KEY}`;
  }
  return headers;
}

async function createConfirmedUser(email, password, fullName, role) {
  const created = await req(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: 'POST',
    headers: adminHeaders(),
    body: JSON.stringify({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: fullName, role },
    }),
  });
  if (!created.ok || !created.json?.id) {
    throw new Error(`Gagal buat user ${email}: HTTP ${created.status} ${created.text}`);
  }
  const userId = created.json.id;

  // Pastikan profil ada di public.users
  await req(`${SUPABASE_URL}/rest/v1/users`, {
    method: 'POST',
    headers: adminHeaders({ Prefer: 'resolution=merge-duplicates,return=minimal' }),
    body: JSON.stringify({
      id: userId,
      full_name: fullName,
      email,
      phone: '+6281200000001',
      role,
    }),
  });

  // Login beneran lewat endpoint publik (menguji alur login asli)
  const login = await req(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password }),
  });
  if (!login.ok || !login.json?.access_token) {
    throw new Error(`Gagal login ${email}: HTTP ${login.status} ${login.text}`);
  }
  return { id: userId, email, token: login.json.access_token };
}

async function run() {
  const runId = Date.now();
  const createdUserIds = [];
  const cleanup = {
    orderId: null,
    tripId: null,
    vehicleId: null,
    topupId: null,
  };

  console.log(`\n=======================================================`);
  console.log(`  LAJU — MULTI-ACCOUNT E2E QA SUITE (run ${runId})`);
  console.log(`=======================================================\n`);

  try {
    // -----------------------------------------------------------------------
    // 1. Cloudflare Web Hosting
    // -----------------------------------------------------------------------
    const webChecks = await Promise.all([
      fetch(`${ADMIN_WEB}/`),
      fetch(`${LEGAL_WEB}/privacy`),
      fetch(`${LEGAL_WEB}/terms`),
      fetch(`${LEGAL_WEB}/delete-account`),
    ]);
    const allWebOk = webChecks.every((r) => r.status === 200);
    logResult(1, 'Cloudflare Admin & Legal Web aktif', allWebOk, `statuses=${webChecks.map((r) => r.status).join(',')}`);

    // -----------------------------------------------------------------------
    // 2. OAuth Google & Facebook
    // -----------------------------------------------------------------------
    const gRes = await fetch(`${SUPABASE_URL}/auth/v1/authorize?provider=google&redirect_to=travelkargo-customer://auth-callback`, { redirect: 'manual' });
    const fRes = await fetch(`${SUPABASE_URL}/auth/v1/authorize?provider=facebook&redirect_to=travelkargo-customer://auth-callback`, { redirect: 'manual' });
    logResult(2, 'OAuth Google & Facebook redirect 302', gRes.status === 302 && fRes.status === 302, `google=${gRes.status}, facebook=${fRes.status}`);

    // -----------------------------------------------------------------------
    // 3. Buat 4 Akun Uji (Customer A, Customer B, Driver, Admin) & Login
    // -----------------------------------------------------------------------
    const pass = 'LajuQA#2026!';
    const custA = await createConfirmedUser(`qa.custa.${runId}@example.com`, pass, 'QA Customer A', 'customer');
    createdUserIds.push(custA.id);
    const custB = await createConfirmedUser(`qa.custb.${runId}@example.com`, pass, 'QA Customer B', 'customer');
    createdUserIds.push(custB.id);
    const driver = await createConfirmedUser(`qa.driver.${runId}@example.com`, pass, 'QA Mitra Sopir', 'driver');
    createdUserIds.push(driver.id);
    const admin = await createConfirmedUser(`qa.admin.${runId}@example.com`, pass, 'QA Admin', 'admin');
    createdUserIds.push(admin.id);

    // Daftarkan QA Admin ke public.admin_users
    const regAdmin = await req(`${SUPABASE_URL}/rest/v1/admin_users`, {
      method: 'POST',
      headers: adminHeaders({ Prefer: 'return=minimal' }),
      body: JSON.stringify({ user_id: admin.id, email: admin.email }),
    });
    logResult(3, 'Buat & login 4 akun (Cust A, Cust B, Driver, Admin)', regAdmin.ok, regAdmin.ok ? '4 sesi JWT aktif' : `admin_users HTTP ${regAdmin.status} ${regAdmin.text}`);

    // -----------------------------------------------------------------------
    // 4. Driver Onboarding: Tambah Armada + STNK (status pending)
    // -----------------------------------------------------------------------
    const vehRes = await req(`${SUPABASE_URL}/rest/v1/vehicles`, {
      method: 'POST',
      headers: authHeaders(driver.token, { Prefer: 'return=representation' }),
      body: JSON.stringify({
        driver_id: driver.id,
        vehicle_type: 'mpv',
        vehicle_name: 'Toyota Avanza QA',
        plate_number: `B ${String(runId).slice(-4)} QA`,
        max_passengers: 6,
        max_cargo_kg: 150,
        stnk_number: 'STNK-QA-2026',
        verification_status: 'pending',
      }),
    });
    cleanup.vehicleId = vehRes.json?.[0]?.id || null;
    logResult(4, 'Driver tambah armada & STNK (pending)', vehRes.ok && !!cleanup.vehicleId, `vehicle_id=${cleanup.vehicleId || vehRes.text}`);

    // -----------------------------------------------------------------------
    // 5. Security Check: Non-Admin ditolak saat panggil RPC Admin
    // -----------------------------------------------------------------------
    const badVerify = await req(`${SUPABASE_URL}/rest/v1/rpc/admin_verify_vehicle`, {
      method: 'POST',
      headers: authHeaders(custA.token),
      body: JSON.stringify({ p_vehicle_id: cleanup.vehicleId, p_status: 'verified' }),
    });
    logResult(5, 'Keamanan Admin: Customer A ditolak verifikasi armada', !badVerify.ok, `HTTP ${badVerify.status}`);

    // -----------------------------------------------------------------------
    // 6. Admin Verifikasi Armada -> verified
    // -----------------------------------------------------------------------
    const okVerify = await req(`${SUPABASE_URL}/rest/v1/rpc/admin_verify_vehicle`, {
      method: 'POST',
      headers: authHeaders(admin.token),
      body: JSON.stringify({ p_vehicle_id: cleanup.vehicleId, p_status: 'verified' }),
    });
    logResult(6, 'Admin verifikasi armada -> verified', okVerify.ok && okVerify.json?.verification_status === 'verified', JSON.stringify(okVerify.json));

    // -----------------------------------------------------------------------
    // 7. Driver Ajukan Top-Up Rp 200.000 -> Admin Approve Atomik
    // -----------------------------------------------------------------------
    const walletBeforeRes = await req(`${SUPABASE_URL}/rest/v1/driver_wallets?driver_id=eq.${driver.id}&select=available_balance`, {
      headers: authHeaders(driver.token),
    });
    const balanceBefore = Number(walletBeforeRes.json?.[0]?.available_balance ?? 0);

    const topupRes = await req(`${SUPABASE_URL}/rest/v1/topup_requests`, {
      method: 'POST',
      headers: authHeaders(driver.token, { Prefer: 'return=representation' }),
      body: JSON.stringify({
        driver_id: driver.id,
        amount: 200000,
        payment_method: 'transfer_manual',
        reference_note: `QA-TOPUP-${runId}`,
        status: 'pending',
      }),
    });
    cleanup.topupId = topupRes.json?.[0]?.id || null;

    const approveRes = await req(`${SUPABASE_URL}/rest/v1/rpc/admin_approve_topup`, {
      method: 'POST',
      headers: authHeaders(admin.token),
      body: JSON.stringify({ p_topup_id: cleanup.topupId, p_approve: true, p_admin_note: 'QA Auto Approve' }),
    });
    const balanceAfter = Number(approveRes.json?.available_balance ?? -1);
    logResult(
      7,
      'Top-Up Mitra & Admin Approve atomik (+Rp 200.000)',
      approveRes.ok && balanceAfter === balanceBefore + 200000,
      `before=${balanceBefore}, after=${balanceAfter}`
    );

    // -----------------------------------------------------------------------
    // 8. Driver Buat Jadwal Perjalanan (Jakarta -> Bandung)
    // -----------------------------------------------------------------------
    const departIso = new Date(Date.now() + 24 * 3600 * 1000).toISOString();
    const tripRes = await req(`${SUPABASE_URL}/rest/v1/trips`, {
      method: 'POST',
      headers: authHeaders(driver.token, { Prefer: 'return=representation' }),
      body: JSON.stringify({
        driver_id: driver.id,
        vehicle_id: cleanup.vehicleId,
        origin_city: 'Jakarta',
        dest_city: 'Bandung',
        departure_time: departIso,
        available_seats: 6,
        available_cargo_kg: 150,
        price_per_seat: 150000,
        price_per_kg: 10000,
        charter_price: 750000,
        status: 'scheduled',
      }),
    });
    cleanup.tripId = tripRes.json?.[0]?.id || null;
    logResult(8, 'Driver buat jadwal perjalanan Jakarta -> Bandung', tripRes.ok && !!cleanup.tripId, `trip_id=${cleanup.tripId || tripRes.text}`);

    // -----------------------------------------------------------------------
    // 9. Edge Function calculate-price (Hitung Harga & Komisi 10% di Server)
    // -----------------------------------------------------------------------
    const priceRes = await req(`${SUPABASE_URL}/functions/v1/calculate-price`, {
      method: 'POST',
      headers: authHeaders(custA.token),
      body: JSON.stringify({
        trip_id: cleanup.tripId,
        service_type: 'seat',
        seats_booked: 2,
        cargo_weight_kg: 0,
      }),
    });
    const priceOk =
      priceRes.ok &&
      Number(priceRes.json?.total_price) === 300000 &&
      Number(priceRes.json?.commission_fee) === 30000;
    logResult(9, 'Edge Function calculate-price (2 kursi = 300rb, komisi 30rb)', priceOk, JSON.stringify(priceRes.json || priceRes.text));

    // -----------------------------------------------------------------------
    // 10. Customer A Booking Order + Pin Google Maps (RPC create_booking_and_hold_fee)
    // -----------------------------------------------------------------------
    const bookRes = await req(`${SUPABASE_URL}/rest/v1/rpc/create_booking_and_hold_fee`, {
      method: 'POST',
      headers: authHeaders(custA.token),
      body: JSON.stringify({
        p_trip_id: cleanup.tripId,
        p_customer_id: custA.id,
        p_service_type: 'seat',
        p_seats_booked: 2,
        p_cargo_weight_kg: 0,
        p_pickup_address: 'Jl. Sudirman Jakarta [Maps: https://maps.google.com/?q=-6.2088,106.8456]',
        p_dropoff_address: 'Jl. Braga Bandung',
        p_item_description: 'Kursi: A1, A2 | QA Booking',
        p_total_price: 300000,
      }),
    });
    // Ambil order_id yang baru dibuat
    const ordersA = await req(`${SUPABASE_URL}/rest/v1/orders?customer_id=eq.${custA.id}&select=id,status,total_price&order=created_at.desc&limit=1`, {
      headers: authHeaders(custA.token),
    });
    cleanup.orderId = ordersA.json?.[0]?.id || null;
    logResult(10, 'Customer A booking order + tahan komisi mitra', bookRes.ok && !!cleanup.orderId, `order_id=${cleanup.orderId || bookRes.text}`);

    // -----------------------------------------------------------------------
    // 11. Isolasi RLS Antar Akun: Customer B TIDAK BOLEH lihat order Customer A
    // -----------------------------------------------------------------------
    const spyOrders = await req(`${SUPABASE_URL}/rest/v1/orders?id=eq.${cleanup.orderId}&select=*`, {
      headers: authHeaders(custB.token),
    });
    const rlsOrderOk = spyOrders.ok && Array.isArray(spyOrders.json) && spyOrders.json.length === 0;
    logResult(11, 'Isolasi RLS: Customer B tidak bisa intip order Customer A', rlsOrderOk, `rows_visible_to_custB=${spyOrders.json?.length ?? spyOrders.status}`);

    // -----------------------------------------------------------------------
    // 12. Chat 2 Arah (Customer A <-> Driver) + Cek Customer B tidak bisa intip
    // -----------------------------------------------------------------------
    const msg1 = await req(`${SUPABASE_URL}/rest/v1/order_messages`, {
      method: 'POST',
      headers: authHeaders(custA.token, { Prefer: 'return=minimal' }),
      body: JSON.stringify({ booking_id: String(cleanup.orderId), sender_id: custA.id, message: 'Halo Pak Sopir, posisi dimana?' }),
    });
    const msg2 = await req(`${SUPABASE_URL}/rest/v1/order_messages`, {
      method: 'POST',
      headers: authHeaders(driver.token, { Prefer: 'return=minimal' }),
      body: JSON.stringify({ booking_id: String(cleanup.orderId), sender_id: driver.id, message: 'Siap Bu, 10 menit lagi sampai titik Maps.' }),
    });
    const readChat = await req(`${SUPABASE_URL}/rest/v1/order_messages?booking_id=eq.${cleanup.orderId}&select=sender_id,message`, {
      headers: authHeaders(custA.token),
    });
    const spyChat = await req(`${SUPABASE_URL}/rest/v1/order_messages?booking_id=eq.${cleanup.orderId}&select=*`, {
      headers: authHeaders(custB.token),
    });
    const chatOk = msg1.ok && msg2.ok && (readChat.json?.length === 2) && (spyChat.json?.length === 0);
    logResult(12, 'Chat 2 arah Customer <-> Driver + isolasi RLS Customer B', chatOk, `messages=${readChat.json?.length}, spy=${spyChat.json?.length}`);

    // -----------------------------------------------------------------------
    // 13. Driver Simpan Bukti e-POD & Selesaikan Order
    // -----------------------------------------------------------------------
    const epodRes = await req(`${SUPABASE_URL}/rest/v1/order_proofs`, {
      method: 'POST',
      headers: authHeaders(driver.token, { Prefer: 'return=minimal' }),
      body: JSON.stringify({
        order_id: String(cleanup.orderId),
        driver_id: driver.id,
        stage: 'delivery',
        stage_label: 'Serah Terima',
        recipient_name: 'QA Customer A',
        signed: true,
        lat: -6.9175,
        lng: 107.6191,
        note: 'Barang & penumpang tiba aman (QA)',
      }),
    });
    const completeRes = await req(`${SUPABASE_URL}/rest/v1/orders?id=eq.${cleanup.orderId}`, {
      method: 'PATCH',
      headers: authHeaders(driver.token, { Prefer: 'return=minimal' }),
      body: JSON.stringify({ status: 'completed' }),
    });
    logResult(13, 'Driver simpan e-POD & ubah status order -> completed', epodRes.ok && completeRes.ok, `epod=${epodRes.status}, order=${completeRes.status}`);

    // -----------------------------------------------------------------------
    // 14. Customer A Beri Rating 5 -> Cek Trigger Update rating_avg Mitra
    // -----------------------------------------------------------------------
    const rateRes = await req(`${SUPABASE_URL}/rest/v1/order_ratings`, {
      method: 'POST',
      headers: authHeaders(custA.token, { Prefer: 'return=minimal' }),
      body: JSON.stringify({
        order_id: String(cleanup.orderId),
        customer_id: custA.id,
        driver_id: driver.id,
        rating: 5,
        review: 'Sopir ramah, tepat waktu! (QA)',
      }),
    });
    const walletCheck = await req(`${SUPABASE_URL}/rest/v1/driver_wallets?driver_id=eq.${driver.id}&select=available_balance,rating_avg`, {
      headers: authHeaders(driver.token),
    });
    logResult(14, 'Customer A beri rating 5 & trigger update rating mitra', rateRes.ok && Number(walletCheck.json?.[0]?.rating_avg) === 5, `rating_avg=${walletCheck.json?.[0]?.rating_avg}`);

    // -----------------------------------------------------------------------
    // 15. Edge Function process-withdrawal (Tarik Rp 50.000 + Tolak Over-Balance)
    // -----------------------------------------------------------------------
    const wdOkRes = await req(`${SUPABASE_URL}/functions/v1/process-withdrawal`, {
      method: 'POST',
      headers: authHeaders(driver.token),
      body: JSON.stringify({
        amount: 50000,
        channel: 'BCA',
        account_number: '1234567890',
        account_name: 'QA Mitra Sopir',
        fee: 2500,
      }),
    });
    const wdOverRes = await req(`${SUPABASE_URL}/functions/v1/process-withdrawal`, {
      method: 'POST',
      headers: authHeaders(driver.token),
      body: JSON.stringify({
        amount: 99999999,
        channel: 'BCA',
        account_number: '1234567890',
        account_name: 'QA Mitra Sopir',
        fee: 2500,
      }),
    });
    logResult(
      15,
      'Edge Function process-withdrawal (sukses 50rb & tolak saldo kurang)',
      wdOkRes.ok && !wdOverRes.ok,
      wdOkRes.ok
        ? `ok_balance=${wdOkRes.json?.available_balance}, over_status=${wdOverRes.status}`
        : `ERR ${wdOkRes.status}: ${wdOkRes.text} | over_status=${wdOverRes.status}`
    );
  } finally {
    console.log('\n--- Membersihkan semua akun & data uji QA ---');
    try {
      if (cleanup.orderId) {
        await req(`${SUPABASE_URL}/rest/v1/order_ratings?order_id=eq.${cleanup.orderId}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/order_proofs?order_id=eq.${cleanup.orderId}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/order_messages?booking_id=eq.${cleanup.orderId}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/orders?id=eq.${cleanup.orderId}`, { method: 'DELETE', headers: adminHeaders() });
      }
      if (cleanup.tripId) {
        await req(`${SUPABASE_URL}/rest/v1/trips?id=eq.${cleanup.tripId}`, { method: 'DELETE', headers: adminHeaders() });
      }
      if (cleanup.vehicleId) {
        await req(`${SUPABASE_URL}/rest/v1/vehicles?id=eq.${cleanup.vehicleId}`, { method: 'DELETE', headers: adminHeaders() });
      }
      if (cleanup.topupId) {
        await req(`${SUPABASE_URL}/rest/v1/topup_requests?id=eq.${cleanup.topupId}`, { method: 'DELETE', headers: adminHeaders() });
      }
      for (const uid of createdUserIds) {
        await req(`${SUPABASE_URL}/rest/v1/wallet_transactions?driver_id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/driver_wallets?driver_id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/admin_users?user_id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/users?id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/auth/v1/admin/users/${uid}`, { method: 'DELETE', headers: adminHeaders() });
      }
      console.log(`Bersih! ${createdUserIds.length} akun uji dan seluruh transaksi QA sudah dihapus.`);
    } catch (cleanErr) {
      console.error('Peringatan saat cleanup:', cleanErr.message);
    }
  }

  const passed = results.filter((r) => r.pass).length;
  console.log(`\n=======================================================`);
  console.log(`  HASIL AKHIR: ${passed}/${results.length} SKENARIO LULUS`);
  console.log(`=======================================================\n`);
  process.exit(passed === results.length ? 0 : 1);
}

run().catch((err) => {
  console.error('\n[FATAL ERROR]:', err);
  process.exit(1);
});
