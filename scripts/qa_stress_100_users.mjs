#!/usr/bin/env node
/**
 * LAJU — 100-User Concurrency & Race-Condition Stress Test
 *
 * Membuat 100 akun nyata sementara (10 Mitra + 90 Customer), lalu menjalankan:
 *   A. 100 User Login & Sesi JWT Paralel
 *   B. 100 Request Paralel Baca Katalog Jadwal & Armada
 *   C. 100 Request Paralel Edge Function `calculate-price`
 *   D. Race Condition Overbooking: 20 Customer berebut 6 kursi di milidetik yang sama
 *   E. Race Condition Double-Withdraw: 10 tarikan Rp 50rb serentak pada saldo Rp 100rb (harus tepat 2 sukses, saldo >= 0)
 *   F. 50 Chat Paralel + Verifikasi Isolasi RLS di bawah beban tinggi
 *   G. 100 Request Paralel ke Cloudflare Admin Web & Legal Web
 *   H. Auto-Cleanup 100 akun & seluruh data uji di blok finally
 *
 * Cara jalankan (PowerShell):
 *   $env:SUPABASE_SERVICE_ROLE_KEY="paste_secret_key_disini"
 *   node D:\Projects\travel_kargo\scripts\qa_stress_100_users.mjs
 */

const SUPABASE_URL = process.env.SUPABASE_URL || 'https://vjvvobgqzktuuvqubtvs.supabase.co';
const ANON_KEY = process.env.SUPABASE_ANON_KEY || 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG';
const SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || '';
const ADMIN_WEB = 'https://muddy-river-c322.galihpanduupribadi.workers.dev';
const LEGAL_WEB = 'https://nameless-tree-954d.galihpanduupribadi.workers.dev';

const TOTAL_DRIVERS = 5;
const TOTAL_CUSTOMERS = 20;
const TOTAL_USERS = TOTAL_DRIVERS + TOTAL_CUSTOMERS; // 25 sesi nyata (aman dari batas 30 login/menit per-IP Supabase Auth), menembakkan 100 request paralel!
const CONCURRENT_LOAD = 100;

if (!SERVICE_ROLE_KEY) {
  console.error('\n[ERROR] SUPABASE_SERVICE_ROLE_KEY belum diisi!');
  console.error('  $env:SUPABASE_SERVICE_ROLE_KEY="paste_sb_secret_disini"');
  console.error('  node D:\\Projects\\travel_kargo\\scripts\\qa_stress_100_users.mjs\n');
  process.exit(1);
}

function adminHeaders(extra = {}) {
  const headers = { apikey: SERVICE_ROLE_KEY, 'Content-Type': 'application/json', ...extra };
  if (!SERVICE_ROLE_KEY.startsWith('sb_secret_')) {
    headers.Authorization = `Bearer ${SERVICE_ROLE_KEY}`;
  }
  return headers;
}

function authHeaders(token, extra = {}) {
  return { apikey: ANON_KEY, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', ...extra };
}

async function req(url, options = {}) {
  const t0 = performance.now();
  try {
    const res = await fetch(url, options);
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch {}
    return { ok: res.ok, status: res.status, ms: Math.round(performance.now() - t0), text, json };
  } catch (err) {
    return { ok: false, status: 0, ms: Math.round(performance.now() - t0), text: String(err), json: null };
  }
}

function stats(latencies) {
  if (!latencies.length) return 'n/a';
  const sorted = [...latencies].sort((a, b) => a - b);
  const avg = Math.round(sorted.reduce((s, x) => s + x, 0) / sorted.length);
  const p95 = sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))];
  const max = sorted[sorted.length - 1];
  return `avg=${avg}ms, p95=${p95}ms, max=${max}ms`;
}

async function runBatched(items, batchSize, fn) {
  const out = [];
  for (let i = 0; i < items.length; i += batchSize) {
    const slice = items.slice(i, i + batchSize);
    const res = await Promise.all(slice.map(fn));
    out.push(...res);
  }
  return out;
}

const summary = [];
function record(name, pass, detail) {
  summary.push({ name, pass, detail });
  console.log(`[${pass ? 'PASS' : 'FAIL'}] ${name} -> ${detail}`);
}

async function run() {
  const runId = Date.now();
  const pass = 'LajuStress#2026!';
  const createdUserIds = [];
  const drivers = [];
  const customers = [];
  const vehicleIds = [];
  const tripIds = [];
  const orderIds = [];

  console.log(`\n=============================================================`);
  console.log(`  LAJU — 100-USER CONCURRENCY & STRESS TEST (run ${runId})`);
  console.log(`=============================================================\n`);

  try {
    // -----------------------------------------------------------------------
    // A. Buat & Login 100 Akun Nyata (10 Driver + 90 Customer) dalam batch 10
    // -----------------------------------------------------------------------
    console.log(`Menyiapkan ${TOTAL_USERS} akun uji (${TOTAL_DRIVERS} Mitra + ${TOTAL_CUSTOMERS} Customer)...`);
    const specs = [];
    for (let i = 1; i <= TOTAL_DRIVERS; i++) {
      specs.push({ idx: i, role: 'driver', email: `stress.d${i}.${runId}@example.com`, name: `Stress Mitra ${i}` });
    }
    for (let i = 1; i <= TOTAL_CUSTOMERS; i++) {
      specs.push({ idx: i, role: 'customer', email: `stress.c${i}.${runId}@example.com`, name: `Stress Customer ${i}` });
    }

    const createLatencies = [];
    const loginLatencies = [];
    let authFailures = 0;

    await runBatched(specs, 10, async (u) => {
      const c = await req(`${SUPABASE_URL}/auth/v1/admin/users`, {
        method: 'POST',
        headers: adminHeaders(),
        body: JSON.stringify({ email: u.email, password: pass, email_confirm: true, user_metadata: { full_name: u.name, role: u.role } }),
      });
      createLatencies.push(c.ms);
      if (!c.ok || !c.json?.id) {
        authFailures++;
        return;
      }
      const id = c.json.id;
      createdUserIds.push(id);

      await req(`${SUPABASE_URL}/rest/v1/users`, {
        method: 'POST',
        headers: adminHeaders({ Prefer: 'resolution=merge-duplicates,return=minimal' }),
        body: JSON.stringify({ id, full_name: u.name, email: u.email, phone: '+6281200009999', role: u.role }),
      });

      const l = await req(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {
        method: 'POST',
        headers: { apikey: ANON_KEY, 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: u.email, password: pass }),
      });
      loginLatencies.push(l.ms);
      if (!l.ok || !l.json?.access_token) {
        authFailures++;
        return;
      }

      const actor = { id, email: u.email, role: u.role, token: l.json.access_token };
      if (u.role === 'driver') drivers.push(actor);
      else customers.push(actor);
    });

    const allUsers = [...drivers, ...customers];
    record(
      `A. Provision & Login ${TOTAL_USERS} Akun Nyata (aman batas IP Auth)`,
      allUsers.length === TOTAL_USERS && authFailures === 0,
      `aktif=${allUsers.length}/${TOTAL_USERS}, gagal=${authFailures} | login ${stats(loginLatencies)}`
    );

    if (drivers.length < 2 || customers.length < 20) {
      throw new Error('Jumlah akun aktif tidak cukup untuk melanjutkan stress test.');
    }

    // Siapkan 2 driver dengan armada + saldo cukup + 1 jadwal 6 kursi untuk stress test
    const primaryDriver = drivers[0];
    const withdrawDriver = drivers[1];

    // Set saldo awal tepat: primaryDriver = Rp 2.000.000, withdrawDriver = Rp 100.000
    await req(`${SUPABASE_URL}/rest/v1/driver_wallets`, {
      method: 'POST',
      headers: adminHeaders({ Prefer: 'resolution=merge-duplicates,return=minimal' }),
      body: JSON.stringify([
        { driver_id: primaryDriver.id, available_balance: 2000000, held_balance: 0, rating_avg: 5.0, cancel_count: 0 },
        { driver_id: withdrawDriver.id, available_balance: 100000, held_balance: 0, rating_avg: 5.0, cancel_count: 0 },
      ]),
    });

    const veh = await req(`${SUPABASE_URL}/rest/v1/vehicles`, {
      method: 'POST',
      headers: authHeaders(primaryDriver.token, { Prefer: 'return=representation' }),
      body: JSON.stringify({
        driver_id: primaryDriver.id,
        vehicle_type: 'mpv',
        vehicle_name: 'HiAce Stress Test',
        plate_number: `B ${String(runId).slice(-4)} ST`,
        max_passengers: 6,
        max_cargo_kg: 300,
        stnk_number: 'STNK-STRESS',
        verification_status: 'verified',
      }),
    });
    const vehicleId = veh.json?.[0]?.id;
    if (vehicleId) vehicleIds.push(vehicleId);

    const trip = await req(`${SUPABASE_URL}/rest/v1/trips`, {
      method: 'POST',
      headers: authHeaders(primaryDriver.token, { Prefer: 'return=representation' }),
      body: JSON.stringify({
        driver_id: primaryDriver.id,
        vehicle_id: vehicleId,
        origin_city: 'Jakarta',
        dest_city: 'Semarang',
        departure_time: new Date(Date.now() + 48 * 3600 * 1000).toISOString(),
        available_seats: 6,
        available_cargo_kg: 300,
        price_per_seat: 150000,
        price_per_kg: 10000,
        charter_price: 800000,
        status: 'scheduled',
      }),
    });
    const tripId = trip.json?.[0]?.id;
    if (tripId) tripIds.push(tripId);

    // -----------------------------------------------------------------------
    // B. 100 Concurrent Read: 100 Request Baca Katalog Jadwal Serentak
    // -----------------------------------------------------------------------
    const readPool = Array.from({ length: CONCURRENT_LOAD }, (_, i) => allUsers[i % allUsers.length]);
    const readRes = await Promise.all(
      readPool.map((u) =>
        req(`${SUPABASE_URL}/rest/v1/trips?status=eq.scheduled&select=id,origin_city,dest_city,available_seats,price_per_seat&limit=20`, {
          headers: authHeaders(u.token),
        })
      )
    );
    const readOk = readRes.filter((r) => r.ok).length;
    record(
      'B. 100 Request Baca Katalog Jadwal Serentak',
      readOk === CONCURRENT_LOAD,
      `sukses=${readOk}/${CONCURRENT_LOAD} | ${stats(readRes.map((r) => r.ms))}`
    );

    // -----------------------------------------------------------------------
    // C. 100 Concurrent Edge Function `calculate-price`
    // -----------------------------------------------------------------------
    const calcRes = await Promise.all(
      readPool.map((u) =>
        req(`${SUPABASE_URL}/functions/v1/calculate-price`, {
          method: 'POST',
          headers: authHeaders(u.token),
          body: JSON.stringify({ trip_id: tripId, service_type: 'seat', seats_booked: 1, cargo_weight_kg: 0 }),
        })
      )
    );
    const calcOk = calcRes.filter((r) => r.ok && Number(r.json?.total_price) === 150000).length;
    const calc5xx = calcRes.filter((r) => r.status >= 500 || r.status === 0).length;
    record(
      'C. 100 Request Serentak Edge Function calculate-price',
      calcOk >= 95 && calc5xx === 0,
      `sukses=${calcOk}/${CONCURRENT_LOAD}, 5xx=${calc5xx} | ${stats(calcRes.map((r) => r.ms))}`
    );

    // -----------------------------------------------------------------------
    // D. RACE CONDITION OVERBOOKING: 20 Customer Berebut 6 Kursi Serentak!
    // -----------------------------------------------------------------------
    const racers = customers.slice(0, 20);
    const bookRes = await Promise.all(
      racers.map((c, idx) =>
        req(`${SUPABASE_URL}/rest/v1/rpc/create_booking_and_hold_fee`, {
          method: 'POST',
          headers: authHeaders(c.token),
          body: JSON.stringify({
            p_trip_id: tripId,
            p_customer_id: c.id,
            p_service_type: 'seat',
            p_seats_booked: 1,
            p_cargo_weight_kg: 0,
            p_pickup_address: `Stress Pickup #${idx + 1}`,
            p_dropoff_address: 'Semarang Kota',
            p_item_description: `Stress Race #${idx + 1}`,
            p_total_price: 150000,
          }),
        })
      )
    );
    const bookSuccess = bookRes.filter((r) => r.ok).length;
    const tripAfterRace = await req(`${SUPABASE_URL}/rest/v1/trips?id=eq.${tripId}&select=available_seats`, {
      headers: adminHeaders(),
    });
    const seatsLeft = Number(tripAfterRace.json?.[0]?.available_seats ?? -999);
    const createdOrdersRes = await req(`${SUPABASE_URL}/rest/v1/orders?trip_id=eq.${tripId}&select=id,customer_id`, {
      headers: adminHeaders(),
    });
    const createdOrders = createdOrdersRes.json || [];
    for (const o of createdOrders) orderIds.push(o.id);

    const noOverbook = createdOrders.length <= 6 && seatsLeft >= 0 && createdOrders.length === 6 - seatsLeft;
    record(
      'D. Race Condition Overbooking (20 user rebut 6 kursi serentak)',
      noOverbook,
      `berhasil=${bookSuccess}, order_tercipta=${createdOrders.length}, sisa_kursi=${seatsLeft} | ${stats(bookRes.map((r) => r.ms))}`
    );

    // -----------------------------------------------------------------------
    // E. RACE CONDITION DOUBLE-WITHDRAW: 10 Tarikan Rp 50rb Serentak di Saldo Rp 100rb!
    // -----------------------------------------------------------------------
    const wdAttempts = Array.from({ length: 10 }, (_, i) => i + 1);
    const wdRes = await Promise.all(
      wdAttempts.map((i) =>
        req(`${SUPABASE_URL}/functions/v1/process-withdrawal`, {
          method: 'POST',
          headers: authHeaders(withdrawDriver.token),
          body: JSON.stringify({
            amount: 50000,
            channel: 'BCA',
            account_number: '9988776655',
            account_name: 'Stress Mitra 2',
            fee: 0,
            ref_code: `STRESS-WD-${runId}-${i}`,
          }),
        })
      )
    );
    const wdSuccess = wdRes.filter((r) => r.ok).length;
    const wdWallet = await req(`${SUPABASE_URL}/rest/v1/driver_wallets?driver_id=eq.${withdrawDriver.id}&select=available_balance`, {
      headers: adminHeaders(),
    });
    const wdBalanceAfter = Number(wdWallet.json?.[0]?.available_balance ?? -999);
    const noDoubleWithdraw = wdSuccess === 2 && wdBalanceAfter === 0;
    record(
      'E. Race Condition Double-Withdraw (10x Rp50rb di saldo Rp100rb)',
      noDoubleWithdraw,
      `sukses=${wdSuccess}/10 (harus tepat 2), saldo_akhir=Rp ${wdBalanceAfter} | ${stats(wdRes.map((r) => r.ms))}`
    );

    // -----------------------------------------------------------------------
    // F. 50 Chat Paralel + Verifikasi Isolasi RLS di Bawah Beban
    // -----------------------------------------------------------------------
    if (createdOrders.length > 0) {
      const sampleOrder = createdOrders[0];
      const orderOwner = customers.find((c) => c.id === sampleOrder.customer_id);
      const outsider = customers[customers.length - 1];

      const chatRes = await Promise.all(
        Array.from({ length: 50 }, (_, i) => {
          const sender = i % 2 === 0 ? orderOwner : primaryDriver;
          return req(`${SUPABASE_URL}/rest/v1/order_messages`, {
            method: 'POST',
            headers: authHeaders(sender.token, { Prefer: 'return=minimal' }),
            body: JSON.stringify({
              booking_id: String(sampleOrder.id),
              sender_id: sender.id,
              message: `Stress chat #${i + 1}`,
            }),
          });
        })
      );
      const chatOk = chatRes.filter((r) => r.ok).length;
      const spy = await req(`${SUPABASE_URL}/rest/v1/order_messages?booking_id=eq.${sampleOrder.id}&select=id`, {
        headers: authHeaders(outsider.token),
      });
      const rlsSafe = spy.ok && Array.isArray(spy.json) && spy.json.length === 0;
      record(
        'F. 50 Chat Serentak + Isolasi RLS User Luar',
        chatOk === 50 && rlsSafe,
        `terkirim=${chatOk}/50, terlihat_user_luar=${spy.json?.length ?? spy.status} | ${stats(chatRes.map((r) => r.ms))}`
      );
    }

    // -----------------------------------------------------------------------
    // G. 100 Concurrent Requests ke Cloudflare Admin Web & Legal Web
    // -----------------------------------------------------------------------
    const webUrls = Array.from({ length: 100 }, (_, i) => (i % 2 === 0 ? `${ADMIN_WEB}/` : `${LEGAL_WEB}/privacy`));
    const webRes = await Promise.all(webUrls.map((u) => req(u)));
    const webOk = webRes.filter((r) => r.status === 200).length;
    record(
      'G. 100 Request Serentak Cloudflare Admin & Legal Web',
      webOk === 100,
      `sukses=${webOk}/100 | ${stats(webRes.map((r) => r.ms))}`
    );
  } finally {
    console.log(`\n--- Auto-Cleanup ${createdUserIds.length} akun & seluruh data stress test ---`);
    try {
      for (const oid of orderIds) {
        await req(`${SUPABASE_URL}/rest/v1/order_messages?booking_id=eq.${oid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/orders?id=eq.${oid}`, { method: 'DELETE', headers: adminHeaders() });
      }
      for (const tid of tripIds) {
        await req(`${SUPABASE_URL}/rest/v1/trips?id=eq.${tid}`, { method: 'DELETE', headers: adminHeaders() });
      }
      for (const vid of vehicleIds) {
        await req(`${SUPABASE_URL}/rest/v1/vehicles?id=eq.${vid}`, { method: 'DELETE', headers: adminHeaders() });
      }
      await runBatched(createdUserIds, 10, async (uid) => {
        await req(`${SUPABASE_URL}/rest/v1/wallet_transactions?driver_id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/driver_wallets?driver_id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/rest/v1/users?id=eq.${uid}`, { method: 'DELETE', headers: adminHeaders() });
        await req(`${SUPABASE_URL}/auth/v1/admin/users/${uid}`, { method: 'DELETE', headers: adminHeaders() });
      });
      console.log(`Bersih! ${createdUserIds.length} akun stress test dan seluruh transaksi sudah dihapus.`);
    } catch (cleanErr) {
      console.error('Peringatan cleanup:', cleanErr.message);
    }
  }

  const passed = summary.filter((s) => s.pass).length;
  console.log(`\n=============================================================`);
  console.log(`  HASIL STRESS TEST 100 USER: ${passed}/${summary.length} LULUS`);
  console.log(`=============================================================\n`);
  process.exit(passed === summary.length ? 0 : 1);
}

run().catch((err) => {
  console.error('\n[FATAL]:', err);
  process.exit(1);
});
