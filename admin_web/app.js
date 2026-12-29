import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const SUPABASE_URL = 'https://vjvvobgqzktuuvqubtvs.supabase.co';
const SUPABASE_KEY = 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG';

const supabase = createClient(SUPABASE_URL, SUPABASE_KEY);

// State
let state = {
  usersMap: {},
  topups: [],
  vehicles: [],
  orders: [],
  wallets: [],
};

// Elements
const loginView = document.getElementById('login-view');
const dashboardView = document.getElementById('dashboard-view');
const loginForm = document.getElementById('login-form');
const loginBtn = document.getElementById('login-btn');
const loginError = document.getElementById('login-error');
const adminEmailLabel = document.getElementById('admin-email-label');
const refreshBtn = document.getElementById('refresh-btn');
const logoutBtn = document.getElementById('logout-btn');
const topupFilter = document.getElementById('topup-filter');
const vehicleFilter = document.getElementById('vehicle-filter');
const orderSearch = document.getElementById('order-search');
const stnkModal = document.getElementById('stnk-modal');
const stnkModalTitle = document.getElementById('stnk-modal-title');
const stnkModalBody = document.getElementById('stnk-modal-body');
const stnkModalClose = document.getElementById('stnk-modal-close');
const toastEl = document.getElementById('toast');

let toastTimer;
function showToast(message, isError = false) {
  toastEl.textContent = message;
  toastEl.className = isError ? 'toast error' : 'toast';
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toastEl.classList.add('hidden'), 4000);
}

function formatRupiah(val) {
  const num = Number(val);
  if (Number.isNaN(num)) return 'Rp -';
  const sign = num < 0 ? '-' : '';
  return `${sign}Rp ${Math.abs(Math.round(num)).toLocaleString('id-ID')}`;
}

function escapeHtml(str) {
  return String(str ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

function statusBadge(status) {
  const s = String(status || 'pending').toLowerCase();
  const cls =
    s === 'approved' || s === 'verified' || s === 'completed'
      ? 'badge-approved'
      : s === 'confirmed'
      ? 'badge-confirmed'
      : s === 'rejected' || s === 'cancelled' || s === 'canceled'
      ? 'badge-rejected'
      : 'badge-pending';
  return `<span class="badge ${cls}">${escapeHtml(s)}</span>`;
}

async function resolvePrivateStorageUrl(rawValue, defaultBucket = 'stnk_documents') {
  const value = String(rawValue || '').trim();
  if (!value) return null;

  let bucket = defaultBucket;
  let path = value;

  if (value.includes('::')) {
    const idx = value.indexOf('::');
    bucket = value.slice(0, idx).trim();
    path = value.slice(idx + 2).trim();
  } else if (value.startsWith('http://') || value.startsWith('https://')) {
    const marker = '/storage/v1/object/public/';
    const mIdx = value.indexOf(marker);
    if (mIdx === -1) return value;
    const rest = value.slice(mIdx + marker.length);
    const slashIdx = rest.indexOf('/');
    if (slashIdx <= 0) return value;
    bucket = rest.slice(0, slashIdx);
    path = rest.slice(slashIdx + 1);
  }

  const { data, error } = await supabase.storage.from(bucket).createSignedUrl(path, 3600);
  if (error) throw error;
  return data.signedUrl;
}

async function verifyIsAdmin() {
  const { data, error } = await supabase.rpc('is_admin');
  if (error) {
    throw new Error(
      'Fungsi is_admin() belum tersedia. Jalankan supabase/fase6_admin_dashboard.sql di SQL Editor terlebih dahulu.',
    );
  }
  return Boolean(data);
}

async function initSession() {
  const { data } = await supabase.auth.getSession();
  const user = data.session?.user;
  if (!user) {
    showLogin();
    return;
  }
  try {
    const isAdmin = await verifyIsAdmin();
    if (!isAdmin) {
      await supabase.auth.signOut();
      showLogin('Akun ini bukan admin terdaftar di tabel public.admin_users.');
      return;
    }
    showDashboard(user);
  } catch (err) {
    showLogin(err.message);
  }
}

function showLogin(errMsg = '') {
  loginView.classList.remove('hidden');
  dashboardView.classList.add('hidden');
  if (errMsg) {
    loginError.textContent = errMsg;
    loginError.classList.remove('hidden');
  } else {
    loginError.classList.add('hidden');
  }
}

function showDashboard(user) {
  loginView.classList.add('hidden');
  dashboardView.classList.remove('hidden');
  adminEmailLabel.textContent = user.email || 'Admin';
  loadAllData();
}

loginForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  loginError.classList.add('hidden');
  loginBtn.disabled = true;
  loginBtn.textContent = 'Memeriksa akses admin...';

  const email = document.getElementById('login-email').value.trim().toLowerCase();
  const password = document.getElementById('login-password').value;

  try {
    const { data, error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) throw error;

    const isAdmin = await verifyIsAdmin();
    if (!isAdmin) {
      await supabase.auth.signOut();
      throw new Error(
        'Akses ditolak. Tambahkan email ini ke tabel public.admin_users di Supabase SQL Editor.',
      );
    }
    showDashboard(data.user);
  } catch (err) {
    loginError.textContent = err.message || String(err);
    loginError.classList.remove('hidden');
  } finally {
    loginBtn.disabled = false;
    loginBtn.textContent = 'Masuk ke Dashboard Admin';
  }
});

logoutBtn.addEventListener('click', async () => {
  if (!confirm('Apakah Anda yakin ingin keluar dari Laju Admin?')) return;
  await supabase.auth.signOut();
  showLogin();
});

refreshBtn.addEventListener('click', () => loadAllData());

// Tabs
document.querySelectorAll('.tab-btn').forEach((btn) => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('.tab-btn').forEach((b) => b.classList.remove('active'));
    btn.classList.add('active');
    const target = btn.dataset.tab;
    ['topups', 'vehicles', 'orders', 'wallets'].forEach((id) => {
      document.getElementById(`tab-${id}`).classList.toggle('hidden', id !== target);
    });
  });
});

topupFilter.addEventListener('change', renderTopups);
vehicleFilter.addEventListener('change', renderVehicles);
orderSearch.addEventListener('input', renderOrders);

stnkModalClose.addEventListener('click', () => stnkModal.classList.add('hidden'));
stnkModal.addEventListener('click', (e) => {
  if (e.target === stnkModal) stnkModal.classList.add('hidden');
});

async function loadAllData() {
  refreshBtn.disabled = true;
  refreshBtn.textContent = 'Memuat...';
  try {
    const [usersRes, topupsRes, vehiclesRes, ordersRes, walletsRes] = await Promise.all([
      supabase.from('users').select('id, full_name, phone'),
      supabase.from('topup_requests').select('*').order('created_at', { ascending: false }).limit(100),
      supabase.from('vehicles').select('*').order('created_at', { ascending: false }).limit(100),
      supabase.from('orders').select('*').order('id', { ascending: false }).limit(100),
      supabase.from('driver_wallets').select('*').order('available_balance', { ascending: false }).limit(100),
    ]);

    const usersMap = {};
    for (const u of usersRes.data || []) {
      usersMap[u.id] = u;
    }

    state = {
      usersMap,
      topups: topupsRes.data || [],
      vehicles: vehiclesRes.data || [],
      orders: ordersRes.data || [],
      wallets: walletsRes.data || [],
    };

    renderKPIs();
    renderTopups();
    renderVehicles();
    renderOrders();
    renderWallets();
  } catch (err) {
    showToast(`Gagal memuat data: ${err.message || err}`, true);
  } finally {
    refreshBtn.disabled = false;
    refreshBtn.textContent = 'Muat Ulang';
  }
}

function userName(uid) {
  const u = state.usersMap[uid];
  if (!u) return uid ? `${String(uid).slice(0, 8)}...` : '-';
  return `${u.full_name || 'Tanpa Nama'}${u.phone ? ` (${u.phone})` : ''}`;
}

function renderKPIs() {
  const pendingTopups = state.topups.filter((t) => (t.status || 'pending').toLowerCase() === 'pending').length;
  const pendingVehicles = state.vehicles.filter((v) => (v.verification_status || 'pending').toLowerCase() === 'pending').length;
  const activeOrders = state.orders.filter((o) => {
    const s = (o.status || 'pending').toLowerCase();
    return !['completed', 'finished', 'cancelled', 'canceled'].includes(s);
  }).length;
  const totalBalance = state.wallets.reduce((sum, w) => sum + (Number(w.available_balance) || 0), 0);

  document.getElementById('kpi-pending-topup').textContent = pendingTopups;
  document.getElementById('kpi-pending-vehicles').textContent = pendingVehicles;
  document.getElementById('kpi-active-orders').textContent = activeOrders;
  document.getElementById('kpi-total-wallets').textContent = state.wallets.length;
  document.getElementById('kpi-total-balance').textContent = `Total Saldo: ${formatRupiah(totalBalance)}`;
}

function renderTopups() {
  const tbody = document.getElementById('topups-tbody');
  const filter = topupFilter.value;
  const rows = state.topups.filter((t) =>
    filter === 'all' ? true : (t.status || 'pending').toLowerCase() === filter,
  );

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Tidak ada pengajuan top-up di filter ini.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((t) => {
      const isPending = (t.status || 'pending').toLowerCase() === 'pending';
      const created = t.created_at ? new Date(t.created_at).toLocaleString('id-ID') : '-';
      return `
        <tr>
          <td>
            <div class="cell-title">${escapeHtml(userName(t.driver_id))}</div>
            <div class="cell-sub">${escapeHtml(created)}</div>
          </td>
          <td class="cell-title">${formatRupiah(t.amount)}</td>
          <td>${escapeHtml(t.reference_note || '-')}</td>
          <td>${statusBadge(t.status)}</td>
          <td>
            ${
              isPending
                ? `<div class="actions-row">
                     <button class="btn btn-success btn-sm" data-approve-topup="${t.id}" data-amount="${t.amount}">Setujui (+Saldo)</button>
                     <button class="btn btn-danger btn-sm" data-reject-topup="${t.id}">Tolak</button>
                   </div>`
                : '<span class="muted">Selesai diproses</span>'
            }
          </td>
        </tr>`;
    })
    .join('');

  tbody.querySelectorAll('[data-approve-topup]').forEach((btn) => {
    btn.addEventListener('click', () => handleTopupAction(btn.dataset.approveTopup, true, btn.dataset.amount));
  });
  tbody.querySelectorAll('[data-reject-topup]').forEach((btn) => {
    btn.addEventListener('click', () => handleTopupAction(btn.dataset.rejectTopup, false, 0));
  });
}

async function handleTopupAction(topupId, approve, amount) {
  const msg = approve
    ? `Setujui top-up sebesar ${formatRupiah(amount)}? Saldo dompet mitra akan langsung bertambah otomatis.`
    : 'Tolak pengajuan top-up ini?';
  if (!confirm(msg)) return;

  try {
    const { error } = await supabase.rpc('admin_approve_topup', {
      p_topup_id: topupId,
      p_approve: approve,
      p_admin_note: approve ? 'Verified via Laju Admin' : 'Ditolak admin',
    });
    if (error) throw error;
    showToast(approve ? 'Top-up disetujui & saldo mitra berhasil ditambah!' : 'Pengajuan top-up ditolak.');
    await loadAllData();
  } catch (err) {
    showToast(`Gagal memproses top-up: ${err.message || err}`, true);
  }
}

function renderVehicles() {
  const tbody = document.getElementById('vehicles-tbody');
  const filter = vehicleFilter.value;
  const rows = state.vehicles.filter((v) =>
    filter === 'all' ? true : (v.verification_status || 'pending').toLowerCase() === filter,
  );

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Tidak ada armada di filter ini.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((v) => {
      const hasStnk = Boolean(v.stnk_photo_url);
      const isPending = (v.verification_status || 'pending').toLowerCase() === 'pending';
      return `
        <tr>
          <td>
            <div class="cell-title">${escapeHtml(v.vehicle_name || '-')} • ${escapeHtml(v.plate_number || '-')}</div>
            <div class="cell-sub">${escapeHtml(userName(v.driver_id))}</div>
          </td>
          <td>
            <div>${escapeHtml(v.vehicle_type || '-')}</div>
            <div class="cell-sub">${v.max_passengers || 0} kursi • ${v.max_cargo_kg || 0} Kg</div>
          </td>
          <td>
            <div class="cell-sub">STNK: ${escapeHtml(v.stnk_number || '-')}</div>
            <div class="cell-sub">SIM: ${escapeHtml(v.sim_number || '-')}</div>
          </td>
          <td>${statusBadge(v.verification_status)}</td>
          <td>
            <div class="actions-row">
              ${
                hasStnk
                  ? `<button class="btn btn-outline btn-sm" data-view-stnk="${escapeHtml(v.stnk_photo_url)}" data-plate="${escapeHtml(v.plate_number || '-')}">Lihat STNK</button>`
                  : '<span class="muted">Tanpa foto</span>'
              }
              ${
                isPending
                  ? `<button class="btn btn-success btn-sm" data-verify-veh="${v.id}" data-status="verified">Verifikasi</button>
                     <button class="btn btn-danger btn-sm" data-verify-veh="${v.id}" data-status="rejected">Tolak</button>`
                  : ''
              }
            </div>
          </td>
        </tr>`;
    })
    .join('');

  tbody.querySelectorAll('[data-view-stnk]').forEach((btn) => {
    btn.addEventListener('click', () => openStnkModal(btn.dataset.plate, btn.dataset.viewStnk));
  });
  tbody.querySelectorAll('[data-verify-veh]').forEach((btn) => {
    btn.addEventListener('click', () => handleVehicleVerify(btn.dataset.verifyVeh, btn.dataset.status));
  });
}

async function openStnkModal(plate, rawPath) {
  stnkModalTitle.textContent = `Foto STNK • ${plate}`;
  stnkModalBody.innerHTML = '<p class="muted">Membuat tautan aman (Signed URL)...</p>';
  stnkModal.classList.remove('hidden');

  try {
    const signedUrl = await resolvePrivateStorageUrl(rawPath, 'stnk_documents');
    if (!signedUrl) throw new Error('Foto STNK tidak tersedia.');
    stnkModalBody.innerHTML = `
      <img src="${escapeHtml(signedUrl)}" alt="Foto STNK ${escapeHtml(plate)}" />
      <p class="muted" style="margin-top:10px;">Tautan Signed URL privat (berlaku 1 jam).</p>
    `;
  } catch (err) {
    stnkModalBody.innerHTML = `<p class="error-box">Gagal memuat foto STNK: ${escapeHtml(err.message || err)}</p>`;
  }
}

async function handleVehicleVerify(vehicleId, status) {
  const label = status === 'verified' ? 'Verifikasi (setujui)' : 'Tolak';
  if (!confirm(`${label} armada ini?`)) return;

  try {
    const { error } = await supabase.rpc('admin_verify_vehicle', {
      p_vehicle_id: vehicleId,
      p_status: status,
    });
    if (error) throw error;
    showToast(`Status armada berhasil diubah menjadi ${status}.`);
    await loadAllData();
  } catch (err) {
    showToast(`Gagal mengubah status armada: ${err.message || err}`, true);
  }
}

function renderOrders() {
  const tbody = document.getElementById('orders-tbody');
  const q = orderSearch.value.trim().toLowerCase();
  const rows = state.orders.filter((o) => {
    if (!q) return true;
    return [o.id, o.pickup_address, o.dropoff_address, o.status, o.service_type]
      .join(' ')
      .toLowerCase()
      .includes(q);
  });

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Belum ada pesanan yang cocok.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((o) => {
      const shortId = String(o.id || '').slice(0, 8);
      const cleanPickup = String(o.pickup_address || '-').replace(/\s*\[Maps:[^\]]+\]\s*/g, '');
      return `
        <tr>
          <td>
            <div class="cell-title">#${escapeHtml(shortId)}</div>
            <div class="cell-sub">${escapeHtml(userName(o.customer_id))}</div>
          </td>
          <td>${escapeHtml(o.service_type || 'seat')}</td>
          <td>
            <div class="cell-title">${escapeHtml(cleanPickup)}</div>
            <div class="cell-sub">→ ${escapeHtml(o.dropoff_address || '-')}</div>
          </td>
          <td class="cell-title">${formatRupiah(o.total_price)}</td>
          <td>${statusBadge(o.status)}</td>
        </tr>`;
    })
    .join('');
}

function renderWallets() {
  const tbody = document.getElementById('wallets-tbody');
  if (!state.wallets.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Belum ada dompet mitra.</td></tr>';
    return;
  }

  tbody.innerHTML = state.wallets
    .map(
      (w) => `
      <tr>
        <td class="cell-title">${escapeHtml(userName(w.driver_id))}</td>
        <td class="cell-title">${formatRupiah(w.available_balance)}</td>
        <td>${formatRupiah(w.held_balance)}</td>
        <td>★ ${Number(w.rating_avg || 5).toFixed(2)}</td>
        <td>${w.cancel_count || 0}x</td>
      </tr>`,
    )
    .join('');
}

initSession();
