import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const SUPABASE_URL = 'https://vjvvobgqzktuuvqubtvs.supabase.co';
const SUPABASE_KEY = 'sb_publishable_lCkFhMtiJvfzZldP-gSr7g_DDqOWswG';

const supabase = createClient(SUPABASE_URL, SUPABASE_KEY);

const DOC_LABELS = {
  kir: 'Uji KIR / BLU-e',
  izin_trayek: 'Izin Trayek / Penyelenggaraan',
  stnk: 'STNK Kendaraan',
  sim: 'SIM Pengemudi',
  asuransi: 'Asuransi Kendaraan/Penumpang',
  ktp: 'KTP Mitra',
};

const REPORT_CAT_LABELS = {
  keselamatan: 'Keselamatan Berkendara',
  dokumen_tidak_sesuai: 'Dokumen / Plat Tidak Sesuai',
  kerusakan_barang: 'Kerusakan / Kehilangan Barang',
  perilaku: 'Perilaku / Etika Mitra',
  tarif_tidak_sesuai: 'Tarif Tidak Sesuai Kesepakatan',
  lainnya: 'Lainnya',
};

// State
let state = {
  users: [],
  usersMap: {},
  invoices: [],
  documents: [],
  vehicles: [],
  orders: [],
  reports: [],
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
const exportRegCsvBtn = document.getElementById('export-regulator-csv-btn');
const exportRegJsonBtn = document.getElementById('export-regulator-json-btn');

const invStartInput = document.getElementById('inv-start');
const invEndInput = document.getElementById('inv-end');
const generateInvBtn = document.getElementById('generate-inv-btn');
const exportInvCsvBtn = document.getElementById('export-inv-csv-btn');
const invoiceFilter = document.getElementById('invoice-filter');

const runExpiryCheckBtn = document.getElementById('run-expiry-check-btn');
const docFilter = document.getElementById('doc-filter');
const vehicleFilter = document.getElementById('vehicle-filter');
const orderSearch = document.getElementById('order-search');
const reportFilter = document.getElementById('report-filter');

const previewModal = document.getElementById('preview-modal');
const previewModalTitle = document.getElementById('preview-modal-title');
const previewModalBody = document.getElementById('preview-modal-body');
const previewModalClose = document.getElementById('preview-modal-close');
const toastEl = document.getElementById('toast');

// Default periode invoice: bulan berjalan
(function initDefaultDates() {
  const now = new Date();
  const first = new Date(now.getFullYear(), now.getMonth(), 1);
  invStartInput.value = first.toISOString().slice(0, 10);
  invEndInput.value = now.toISOString().slice(0, 10);
})();

let toastTimer;
function showToast(message, isError = false) {
  toastEl.textContent = message;
  toastEl.className = isError ? 'toast error' : 'toast';
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toastEl.classList.add('hidden'), 4500);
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

function daysUntil(dateStr) {
  if (!dateStr) return null;
  const target = new Date(`${dateStr}T00:00:00`);
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  return Math.ceil((target - today) / (1000 * 60 * 60 * 24));
}

function statusBadge(status) {
  const s = String(status || 'pending').toLowerCase();
  const cls =
    ['approved', 'verified', 'completed', 'paid', 'resolved'].includes(s)
      ? 'badge-approved'
      : ['confirmed', 'investigating', 'scheduled'].includes(s)
      ? 'badge-confirmed'
      : ['rejected', 'cancelled', 'canceled', 'expired', 'suspended', 'overdue', 'expired_docs'].includes(s)
      ? 'badge-rejected'
      : 'badge-pending';
  return `<span class="badge ${cls}">${escapeHtml(s.replaceAll('_', ' '))}</span>`;
}

function downloadFile(filename, content, mimeType) {
  const blob = new Blob([content], { type: mimeType });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

function csvCell(v) {
  const s = String(v ?? '').replaceAll('"', '""');
  return `"${s}"`;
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
      'Fungsi is_admin() belum tersedia. Jalankan supabase/fase6_admin_dashboard.sql & fase7_regulatory_compliance.sql terlebih dahulu.',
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
    ['invoices', 'documents', 'orders', 'reports'].forEach((id) => {
      document.getElementById(`tab-${id}`).classList.toggle('hidden', id !== target);
    });
  });
});

invoiceFilter.addEventListener('change', renderInvoices);
docFilter.addEventListener('change', renderDocuments);
vehicleFilter.addEventListener('change', renderVehicles);
orderSearch.addEventListener('input', renderOrders);
reportFilter.addEventListener('change', renderReports);

previewModalClose.addEventListener('click', () => previewModal.classList.add('hidden'));
previewModal.addEventListener('click', (e) => {
  if (e.target === previewModal) previewModal.classList.add('hidden');
});

generateInvBtn.addEventListener('click', async () => {
  const start = invStartInput.value;
  const end = invEndInput.value;
  if (!start || !end) {
    showToast('Pilih tanggal mulai dan akhir periode terlebih dahulu.', true);
    return;
  }
  if (!confirm(`Terbitkan Invoice Komisi 15% untuk seluruh order selesai periode ${start} s/d ${end}?`)) {
    return;
  }
  try {
    const { data, error } = await supabase.rpc('admin_generate_commission_invoices', {
      p_period_start: start,
      p_period_end: end,
      p_commission_rate: 0.15,
    });
    if (error) throw error;
    const count = data?.invoices_created ?? 0;
    showToast(
      count > 0
        ? `${count} invoice komisi 15% berhasil diterbitkan (Total ${formatRupiah(data?.total_commission || 0)}).`
        : 'Tidak ada order selesai baru yang belum ditagih pada periode ini.',
    );
    await loadAllData();
  } catch (err) {
    showToast(`Gagal menerbitkan invoice: ${err.message || err}`, true);
  }
});

exportInvCsvBtn.addEventListener('click', () => {
  if (!state.invoices.length) {
    showToast('Belum ada data invoice untuk diekspor.', true);
    return;
  }
  const headers = [
    'Nomor Invoice',
    'Mitra',
    'Periode Mulai',
    'Periode Selesai',
    'Jumlah Order',
    'Omzet Bruto (IDR)',
    'Tarif Komisi',
    'Tagihan Komisi (IDR)',
    'Status',
    'Jatuh Tempo',
    'Referensi Bayar',
  ];
  const lines = [headers.map(csvCell).join(',')];
  for (const inv of state.invoices) {
    lines.push(
      [
        inv.invoice_number,
        userName(inv.mitra_id),
        inv.period_start,
        inv.period_end,
        inv.order_count,
        inv.gross_order_total,
        `${Math.round(Number(inv.commission_rate || 0.15) * 100)}%`,
        inv.commission_amount,
        inv.status,
        inv.due_date,
        inv.payment_reference || '',
      ]
        .map(csvCell)
        .join(','),
    );
  }
  downloadFile(
    `invoice_komisi_laju_${new Date().toISOString().slice(0, 10)}.csv`,
    lines.join('\n'),
    'text/csv;charset=utf-8;',
  );
  showToast('File CSV Invoice Komisi berhasil diunduh.');
});

runExpiryCheckBtn.addEventListener('click', async () => {
  try {
    const { data, error } = await supabase.rpc('expire_overdue_partner_documents');
    if (error) throw error;
    const expiredCount = data?.newly_expired_count ?? 0;
    const alertCount = (data?.alerts || []).length;
    showToast(
      `Pemeriksaan selesai: ${expiredCount} dokumen ditandai kedaluwarsa, ${alertCount} dokumen dalam radar pengingat ≤30 hari.`,
    );
    await loadAllData();
  } catch (err) {
    showToast(`Gagal mengecek kedaluwarsa: ${err.message || err}`, true);
  }
});

exportRegCsvBtn.addEventListener('click', async () => {
  try {
    const { data, error } = await supabase.rpc('admin_export_regulator_partners');
    if (error) throw error;
    const partners = data?.partners || [];
    const headers = [
      'Penyelenggara Aplikasi',
      'ID Mitra',
      'Nama Mitra',
      'Telepon',
      'Status Kepatuhan',
      'Armada & Plat',
      'Dokumen Izin (Jenis:Nomor:Berlaku:Status)',
      'Rating Rata-Rata',
      'Perjanjian Kemitraan Disetujui',
      'Alasan Suspend',
    ];
    const lines = [headers.map(csvCell).join(',')];
    for (const p of partners) {
      const fleets = (p.armada || [])
        .map((f) => `${f.vehicle_type}/${f.plate_number} (${f.verification_status})`)
        .join(' ; ');
      const docs = (p.dokumen_izin || [])
        .map((d) => `${d.doc_type.toUpperCase()}:${d.doc_number}:exp ${d.expires_at}:${d.verification_status}`)
        .join(' ; ');
      lines.push(
        [
          data.penyelenggara_aplikasi,
          p.mitra_id,
          p.nama_mitra || '-',
          p.telepon || '-',
          p.status_mitra || '-',
          fleets || '-',
          docs || '-',
          p.rating_rata_rata ?? 5.0,
          p.perjanjian_kemitraan_disetujui || '-',
          p.alasan_suspend || '-',
        ]
          .map(csvCell)
          .join(','),
      );
    }
    downloadFile(
      `regulator_data_mitra_laju_${new Date().toISOString().slice(0, 10)}.csv`,
      lines.join('\n'),
      'text/csv;charset=utf-8;',
    );
    showToast(`Ekspor regulator CSV berhasil (${partners.length} mitra).`);
  } catch (err) {
    showToast(`Gagal ekspor data regulator: ${err.message || err}`, true);
  }
});

exportRegJsonBtn.addEventListener('click', async () => {
  try {
    const { data, error } = await supabase.rpc('admin_export_regulator_partners');
    if (error) throw error;
    downloadFile(
      `regulator_data_mitra_laju_${new Date().toISOString().slice(0, 10)}.json`,
      JSON.stringify(data, null, 2),
      'application/json;charset=utf-8;',
    );
    showToast(`Ekspor regulator JSON berhasil (${data?.total_mitra ?? 0} mitra).`);
  } catch (err) {
    showToast(`Gagal ekspor JSON regulator: ${err.message || err}`, true);
  }
});

async function loadAllData() {
  refreshBtn.disabled = true;
  refreshBtn.textContent = 'Memuat...';
  try {
    const [usersRes, invRes, docsRes, vehiclesRes, ordersRes, reportsRes] = await Promise.all([
      supabase.from('users').select('id, full_name, phone, partner_status, suspended_reason, suspended_at, partnership_agreed_at, partnership_agreement_version'),
      supabase.from('commission_invoices').select('*').order('created_at', { ascending: false }).limit(100),
      supabase.from('partner_documents').select('*').order('expires_at', { ascending: true }).limit(200),
      supabase.from('vehicles').select('*').order('created_at', { ascending: false }).limit(100),
      supabase.from('orders').select('*').order('id', { ascending: false }).limit(100),
      supabase.from('partner_reports').select('*').order('created_at', { ascending: false }).limit(100),
    ]);

    const users = usersRes.data || [];
    const usersMap = {};
    for (const u of users) {
      usersMap[u.id] = u;
    }

    state = {
      users,
      usersMap,
      invoices: invRes.data || [],
      documents: docsRes.data || [],
      vehicles: vehiclesRes.data || [],
      orders: ordersRes.data || [],
      reports: reportsRes.data || [],
    };

    renderKPIs();
    renderInvoices();
    renderDocuments();
    renderVehicles();
    renderOrders();
    renderReports();
    renderPartners();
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
  const unpaidInvs = state.invoices.filter((i) => ['unpaid', 'overdue'].includes((i.status || '').toLowerCase()));
  const unpaidTotal = unpaidInvs.reduce((s, i) => s + (Number(i.commission_amount) || 0), 0);
  const pendingDocs = state.documents.filter((d) => (d.verification_status || 'pending').toLowerCase() === 'pending').length;
  const expiringDocs = state.documents.filter((d) => {
    const days = daysUntil(d.expires_at);
    return days !== null && days <= 30;
  }).length;
  const activeOrders = state.orders.filter((o) => {
    const s = (o.status || 'pending').toLowerCase();
    return !['completed', 'finished', 'cancelled', 'canceled'].includes(s);
  }).length;
  const openReports = state.reports.filter((r) => ['open', 'investigating'].includes((r.status || 'open').toLowerCase())).length;
  const suspendedPartners = state.users.filter((u) => (u.partner_status || '') === 'suspended').length;

  document.getElementById('kpi-unpaid-invoices').textContent = unpaidInvs.length;
  document.getElementById('kpi-unpaid-total').textContent = `Tagihan: ${formatRupiah(unpaidTotal)}`;
  document.getElementById('kpi-pending-docs').textContent = pendingDocs;
  document.getElementById('kpi-expiring-docs').textContent = `${expiringDocs} dokumen kedaluwarsa / ≤30 hari`;
  document.getElementById('kpi-active-orders').textContent = activeOrders;
  document.getElementById('kpi-open-reports').textContent = openReports;
  document.getElementById('kpi-suspended-partners').textContent = `Mitra disuspend: ${suspendedPartners}`;
}

function renderInvoices() {
  const tbody = document.getElementById('invoices-tbody');
  const filter = invoiceFilter.value;
  const rows = state.invoices.filter((inv) =>
    filter === 'all' ? true : (inv.status || 'unpaid').toLowerCase() === filter,
  );

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="6" class="empty-cell">Belum ada invoice komisi di filter ini.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((inv) => {
      const isUnpaid = ['unpaid', 'overdue'].includes((inv.status || 'unpaid').toLowerCase());
      return `
        <tr>
          <td>
            <div class="cell-title">${escapeHtml(inv.invoice_number)}</div>
            <div class="cell-sub">${escapeHtml(userName(inv.mitra_id))}</div>
          </td>
          <td>${escapeHtml(inv.period_start)} s/d ${escapeHtml(inv.period_end)}</td>
          <td>
            <div class="cell-title">${inv.order_count || 0} Order</div>
            <div class="cell-sub">Omzet: ${formatRupiah(inv.gross_order_total)}</div>
          </td>
          <td class="cell-title">${formatRupiah(inv.commission_amount)}</td>
          <td>
            <div>${statusBadge(inv.status)}</div>
            <div class="cell-sub">Jatuh tempo: ${escapeHtml(inv.due_date || '-')}</div>
          </td>
          <td>
            <div class="actions-row">
              <button class="btn btn-outline btn-sm" data-print-inv="${inv.id}">Cetak / Lihat</button>
              ${
                isUnpaid
                  ? `<button class="btn btn-success btn-sm" data-mark-paid="${inv.id}">Tandai Lunas</button>`
                  : `<span class="muted">${escapeHtml(inv.payment_reference || 'Lunas')}</span>`
              }
            </div>
          </td>
        </tr>`;
    })
    .join('');

  tbody.querySelectorAll('[data-print-inv]').forEach((btn) => {
    btn.addEventListener('click', () => openInvoiceModal(btn.dataset.printInv));
  });
  tbody.querySelectorAll('[data-mark-paid]').forEach((btn) => {
    btn.addEventListener('click', () => handleMarkInvoicePaid(btn.dataset.markPaid));
  });
}

function openInvoiceModal(invoiceId) {
  const inv = state.invoices.find((i) => i.id === invoiceId);
  if (!inv) return;
  previewModalTitle.textContent = `Invoice Komisi • ${inv.invoice_number}`;
  previewModalBody.innerHTML = `
    <div style="text-align:left; border:1px solid #E2E8F5; border-radius:16px; padding:18px; background:#F8FAFE;">
      <div style="display:flex; justify-content:space-between; align-items:flex-start; margin-bottom:12px;">
        <div>
          <h3 style="margin:0;">PT LAJU TEKNOLOGI TRANSPORTASI</h3>
          <div class="cell-sub">Penyelenggara Sistem Elektronik (Fasilitator Aplikasi) • NIB/NPWP Terdaftar</div>
        </div>
        <div>${statusBadge(inv.status)}</div>
      </div>
      <hr style="border:none; border-top:1px solid #E2E8F5; margin:12px 0;" />
      <p><strong>No. Invoice:</strong> ${escapeHtml(inv.invoice_number)}</p>
      <p><strong>Tagihan Kepada Mitra:</strong> ${escapeHtml(userName(inv.mitra_id))}</p>
      <p><strong>Periode Layanan:</strong> ${escapeHtml(inv.period_start)} s/d ${escapeHtml(inv.period_end)}</p>
      <p><strong>Jumlah Order Selesai:</strong> ${inv.order_count || 0} transaksi (dibayar langsung oleh pelanggan ke mitra)</p>
      <p><strong>Total Omzet Bruto Mitra:</strong> ${formatRupiah(inv.gross_order_total)}</p>
      <p style="font-size:16px; margin-top:8px;"><strong>Total Jasa Aplikasi Platform (${Math.round(Number(inv.commission_rate || 0.15) * 100)}%): ${formatRupiah(inv.commission_amount)}</strong></p>
      <p class="cell-sub" style="margin-top:8px;">Jatuh Tempo: ${escapeHtml(inv.due_date || '-')} • Pembayaran ditujukan ke Rekening Resmi PT Laju Teknologi Transportasi sebagai penghasilan jasa platform (bukan dana titipan/uang elektronik).</p>
    </div>
    <div style="margin-top:14px; display:flex; justify-content:flex-end; gap:8px;">
      <button class="btn btn-primary btn-sm" onclick="window.print()">Cetak / Simpan PDF</button>
    </div>
  `;
  previewModal.classList.remove('hidden');
}

async function handleMarkInvoicePaid(invoiceId) {
  const ref = prompt('Masukkan nomor referensi transfer pembayaran komisi ke rekening PT:', 'TRF-BCA-');
  if (ref === null) return;
  try {
    const { error } = await supabase.rpc('admin_mark_invoice_paid', {
      p_invoice_id: invoiceId,
      p_payment_reference: ref.trim(),
    });
    if (error) throw error;
    showToast('Invoice komisi berhasil ditandai LUNAS.');
    await loadAllData();
  } catch (err) {
    showToast(`Gagal memperbarui invoice: ${err.message || err}`, true);
  }
}

function renderDocuments() {
  const tbody = document.getElementById('documents-tbody');
  const filter = docFilter.value;
  const rows = state.documents.filter((d) => {
    const st = (d.verification_status || 'pending').toLowerCase();
    const days = daysUntil(d.expires_at);
    if (filter === 'all') return true;
    if (filter === 'expiring') return days !== null && days >= 0 && days <= 30;
    if (filter === 'expired') return st === 'expired' || (days !== null && days < 0);
    return st === filter;
  });

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Tidak ada dokumen izin di filter ini.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((d) => {
      const label = DOC_LABELS[d.doc_type] || d.doc_type;
      const days = daysUntil(d.expires_at);
      let expiryHint = d.expires_at || '-';
      if (days !== null) {
        if (days < 0) expiryHint = `${d.expires_at} (Kedaluwarsa ${Math.abs(days)} hari lalu)`;
        else if (days <= 30) expiryHint = `${d.expires_at} (Sisa ${days} hari!)`;
      }
      const isPending = (d.verification_status || 'pending').toLowerCase() === 'pending';
      return `
        <tr>
          <td>
            <div class="cell-title">${escapeHtml(userName(d.mitra_id))}</div>
            <div class="cell-sub">Status Mitra: ${escapeHtml(state.usersMap[d.mitra_id]?.partner_status || '-')}</div>
          </td>
          <td>
            <div class="cell-title">${escapeHtml(label)}</div>
            <div class="cell-sub">No: ${escapeHtml(d.doc_number || '-')}</div>
          </td>
          <td>
            <div class="${days !== null && days <= 30 ? 'text-danger-bold' : ''}">${escapeHtml(expiryHint)}</div>
          </td>
          <td>
            ${statusBadge(d.verification_status)}
            ${d.rejection_reason ? `<div class="cell-sub">${escapeHtml(d.rejection_reason)}</div>` : ''}
          </td>
          <td>
            <div class="actions-row">
              ${
                d.file_path
                  ? `<button class="btn btn-outline btn-sm" data-view-doc="${escapeHtml(d.file_path)}" data-doc-label="${escapeHtml(label)}">Lihat</button>`
                  : '<span class="muted">No file</span>'
              }
              ${
                isPending
                  ? `<button class="btn btn-success btn-sm" data-verify-doc="${d.id}" data-status="verified">Setujui</button>
                     <button class="btn btn-danger btn-sm" data-verify-doc="${d.id}" data-status="rejected">Tolak</button>`
                  : ''
              }
            </div>
          </td>
        </tr>`;
    })
    .join('');

  tbody.querySelectorAll('[data-view-doc]').forEach((btn) => {
    btn.addEventListener('click', () => openDocModal(btn.dataset.docLabel, btn.dataset.viewDoc));
  });
  tbody.querySelectorAll('[data-verify-doc]').forEach((btn) => {
    btn.addEventListener('click', () => handleVerifyDocument(btn.dataset.verifyDoc, btn.dataset.status));
  });
}

async function openDocModal(title, rawPath) {
  previewModalTitle.textContent = `Dokumen Izin • ${title}`;
  previewModalBody.innerHTML = '<p class="muted">Membuat tautan aman (Signed URL)...</p>';
  previewModal.classList.remove('hidden');

  try {
    const signedUrl = await resolvePrivateStorageUrl(rawPath, 'stnk_documents');
    if (!signedUrl) throw new Error('File dokumen tidak tersedia.');
    previewModalBody.innerHTML = `
      <img src="${escapeHtml(signedUrl)}" alt="${escapeHtml(title)}" />
      <p class="muted" style="margin-top:10px;">Tautan Signed URL privat (berlaku 1 jam).</p>
    `;
  } catch (err) {
    previewModalBody.innerHTML = `<p class="error-box">Gagal memuat dokumen: ${escapeHtml(err.message || err)}</p>`;
  }
}

async function handleVerifyDocument(docId, status) {
  let reason = '';
  if (status === 'rejected') {
    const r = prompt('Masukkan alasan penolakan dokumen:', 'Foto dokumen buram / masa berlaku tidak sesuai.');
    if (r === null) return;
    reason = r.trim();
  } else if (!confirm('Setujui dokumen izin ini?')) {
    return;
  }

  try {
    const { data, error } = await supabase.rpc('admin_verify_partner_document', {
      p_doc_id: docId,
      p_status: status,
      p_rejection_reason: reason,
    });
    if (error) throw error;
    showToast(
      data?.mitra_eligible
        ? 'Dokumen disetujui! Seluruh dokumen wajib valid — mitra kini AKTIF tampil di aplikasi pelanggan.'
        : `Status dokumen diubah menjadi ${status}.`,
    );
    await loadAllData();
  } catch (err) {
    showToast(`Gagal memverifikasi dokumen: ${err.message || err}`, true);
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
            <div class="cell-sub">STNK/KIR: ${escapeHtml(v.stnk_number || '-')}</div>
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
    btn.addEventListener('click', () => openDocModal(`STNK ${btn.dataset.plate}`, btn.dataset.viewStnk));
  });
  tbody.querySelectorAll('[data-verify-veh]').forEach((btn) => {
    btn.addEventListener('click', () => handleVehicleVerify(btn.dataset.verifyVeh, btn.dataset.status));
  });
}

async function handleVehicleVerify(vehicleId, status) {
  if (!confirm(`${status === 'verified' ? 'Verifikasi' : 'Tolak'} armada ini?`)) return;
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
    return [o.id, o.pickup_address, o.dropoff_address, o.status, o.service_type, o.payment_method, o.payment_status]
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
      const payStatus = (o.payment_status || 'unpaid').toLowerCase() === 'paid' ? 'Dibayar ke Mitra' : 'Belum Dibayar';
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
          <td>
            <div class="cell-title">${formatRupiah(o.total_price)}</div>
            <div class="cell-sub">${escapeHtml(o.payment_method || 'Tunai')} • ${escapeHtml(payStatus)}</div>
          </td>
          <td>${statusBadge(o.status)}</td>
        </tr>`;
    })
    .join('');
}

function renderReports() {
  const tbody = document.getElementById('reports-tbody');
  const filter = reportFilter.value;
  const rows = state.reports.filter((r) =>
    filter === 'all' ? true : (r.status || 'open').toLowerCase() === filter,
  );

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Belum ada laporan pelanggaran pada filter ini.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((r) => {
      const isOpen = ['open', 'investigating'].includes((r.status || 'open').toLowerCase());
      return `
        <tr>
          <td>
            <div class="cell-title">#${escapeHtml(String(r.id || '').slice(0, 8))}</div>
            <div class="cell-sub">Pelapor: ${escapeHtml(userName(r.reporter_id))}</div>
          </td>
          <td>
            <div class="cell-title">${escapeHtml(userName(r.mitra_id))}</div>
            <div class="cell-sub">Status: ${escapeHtml(state.usersMap[r.mitra_id]?.partner_status || '-')}</div>
          </td>
          <td>
            <div class="cell-title">${escapeHtml(REPORT_CAT_LABELS[r.category] || r.category)}</div>
            <div class="cell-sub">${escapeHtml(r.description || '-')}</div>
          </td>
          <td>${statusBadge(r.status)}</td>
          <td>
            ${
              isOpen
                ? `<div class="actions-row">
                     <button class="btn btn-danger btn-sm" data-resolve-rep="${r.id}" data-suspend="true">Suspend Mitra</button>
                     <button class="btn btn-success btn-sm" data-resolve-rep="${r.id}" data-suspend="false">Selesaikan</button>
                   </div>`
                : `<span class="muted">${escapeHtml(r.admin_action || 'Ditindaklanjuti')}</span>`
            }
          </td>
        </tr>`;
    })
    .join('');

  tbody.querySelectorAll('[data-resolve-rep]').forEach((btn) => {
    btn.addEventListener('click', () => handleResolveReport(btn.dataset.resolveRep, btn.dataset.suspend === 'true'));
  });
}

async function handleResolveReport(reportId, suspendMitra) {
  const note = prompt(
    suspendMitra ? 'Masukkan alasan suspend mitra:' : 'Masukkan catatan penyelesaian laporan:',
    suspendMitra ? 'Pelanggaran standar keselamatan / perjanjian kemitraan' : 'Laporan telah diverifikasi & ditindaklanjuti',
  );
  if (note === null) return;
  try {
    const { error } = await supabase.rpc('admin_resolve_partner_report', {
      p_report_id: reportId,
      p_status: 'resolved',
      p_admin_action: note.trim(),
      p_suspend_mitra: suspendMitra,
    });
    if (error) throw error;
    showToast(suspendMitra ? 'Laporan diselesaikan dan mitra telah DISUSPEND.' : 'Laporan berhasil diselesaikan.');
    await loadAllData();
  } catch (err) {
    showToast(`Gagal memproses laporan: ${err.message || err}`, true);
  }
}

function renderPartners() {
  const tbody = document.getElementById('partners-tbody');
  const partnerIds = new Set([
    ...state.vehicles.map((v) => v.driver_id),
    ...state.documents.map((d) => d.mitra_id),
  ]);
  const rows = state.users.filter((u) => partnerIds.has(u.id));

  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="5" class="empty-cell">Belum ada mitra terdaftar.</td></tr>';
    return;
  }

  tbody.innerHTML = rows
    .map((u) => {
      const isSuspended = (u.partner_status || '') === 'suspended';
      return `
        <tr>
          <td class="cell-title">${escapeHtml(userName(u.id))}</td>
          <td>${statusBadge(u.partner_status || 'pending_verification')}</td>
          <td>${u.partnership_agreed_at ? `Disetujui (${escapeHtml(u.partnership_agreement_version || 'v1')})` : '<span class="muted">Belum</span>'}</td>
          <td>${escapeHtml(u.suspended_reason || '-')}</td>
          <td>
            ${
              isSuspended
                ? `<button class="btn btn-success btn-sm" data-toggle-suspend="${u.id}" data-suspend="false">Aktifkan Kembali</button>`
                : `<button class="btn btn-danger btn-sm" data-toggle-suspend="${u.id}" data-suspend="true">Suspend Mitra</button>`
            }
          </td>
        </tr>`;
    })
    .join('');

  tbody.querySelectorAll('[data-toggle-suspend]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const suspend = btn.dataset.suspend === 'true';
      let reason = '';
      if (suspend) {
        const r = prompt('Masukkan alasan suspend mitra:', 'Pelanggaran ketentuan kemitraan / keselamatan');
        if (r === null) return;
        reason = r.trim();
      } else if (!confirm('Aktifkan kembali mitra ini?')) {
        return;
      }
      try {
        const { error } = await supabase.rpc('admin_set_partner_suspension', {
          p_mitra_id: btn.dataset.toggleSuspend,
          p_suspend: suspend,
          p_reason: reason,
        });
        if (error) throw error;
        showToast(suspend ? 'Mitra berhasil DISUSPEND dan disembunyikan dari aplikasi pelanggan.' : 'Status suspend mitra dicabut.');
        await loadAllData();
      } catch (err) {
        showToast(`Gagal mengubah status mitra: ${err.message || err}`, true);
      }
    });
  });
}

initSession();
