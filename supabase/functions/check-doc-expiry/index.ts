// Supabase Edge Function: check-doc-expiry
// Dijalankan secara terjadwal (Supabase Cron / pg_cron harian) untuk:
// 1. Menandai dokumen izin mitra (KIR, Izin Trayek, STNK, SIM, Asuransi) yang
//    lewat masa berlaku sebagai 'expired' (otomatis nonaktifkan tampilan di customer_app).
// 2. Mengirim pengingat push notification (FCM) kepada mitra untuk dokumen yang
//    akan kedaluwarsa dalam <= 30 hari atau sudah kedaluwarsa.
// Deploy:
//   npx supabase functions deploy check-doc-expiry

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const DOC_LABELS: Record<string, string> = {
  kir: 'Uji KIR / BLU-e',
  izin_trayek: 'Izin Trayek / Penyelenggaraan',
  stnk: 'STNK Kendaraan',
  sim: 'SIM Pengemudi',
  asuransi: 'Asuransi Kendaraan/Penumpang',
  ktp: 'KTP Mitra',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const cronSecret = Deno.env.get('CRON_SECRET');

    if (cronSecret) {
      const provided = req.headers.get('x-cron-secret') || '';
      if (provided !== cronSecret) {
        return new Response(JSON.stringify({ error: 'Unauthorized cron call' }), {
          status: 401,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        });
      }
    }

    const adminClient = createClient(supabaseUrl, supabaseServiceKey);
    const { data, error } = await adminClient.rpc('expire_overdue_partner_documents');
    if (error) throw error;

    const alerts: Array<{
      doc_id: string;
      mitra_id: string;
      doc_type: string;
      doc_number: string;
      expires_at: string;
      days_remaining: number;
      verification_status: string;
    }> = data?.alerts ?? [];

    let notified = 0;
    for (const item of alerts) {
      const label = DOC_LABELS[item.doc_type] ?? item.doc_type.toUpperCase();
      const isExpired = item.days_remaining < 0;
      const title = isExpired
        ? `Dokumen ${label} Kedaluwarsa!`
        : `Pengingat: ${label} Berakhir ${item.days_remaining} Hari Lagi`;
      const body = isExpired
        ? `${label} (${item.doc_number}) telah kedaluwarsa pada ${item.expires_at}. Keberangkatan Anda sementara disembunyikan dari pelanggan hingga dokumen diperbarui & diverifikasi.`
        : `${label} (${item.doc_number}) akan berakhir pada ${item.expires_at}. Segera unggah pembaruan di menu Onboarding & Verifikasi Izin agar tetap tampil di aplikasi pelanggan.`;

      try {
        await fetch(`${supabaseUrl}/functions/v1/send-push`, {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${supabaseServiceKey}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            recipient_user_id: item.mitra_id,
            title,
            body,
            data: {
              type: 'doc_expiry_reminder',
              doc_id: item.doc_id,
              doc_type: item.doc_type,
              expires_at: item.expires_at,
            },
          }),
        });
        await adminClient
          .from('partner_documents')
          .update({ expiry_reminded_at: new Date().toISOString() })
          .eq('id', item.doc_id);
        notified++;
      } catch (_) {
        // Lanjutkan ke dokumen berikutnya bila FCM gagal pada satu mitra
      }
    }

    return new Response(
      JSON.stringify({
        ok: true,
        newly_expired_count: data?.newly_expired_count ?? 0,
        alerts_found: alerts.length,
        notified,
      }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: err instanceof Error ? err.message : String(err) }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  }
});
