// Supabase Edge Function: process-withdrawal (DEPRECATED / DIHAPUS)
// Sesuai kepatuhan PBI 20/6/2018 Pasal 4, platform Laju TIDAK memegang dana,
// saldo deposit, atau escrow pengguna/mitra. Pembayaran dilakukan langsung
// dari pelanggan ke mitra (Tunai / QRIS Mitra / Rekening Mitra), dan komisi
// platform 15% ditagihkan melalui Invoice Komisi per periode.

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  return new Response(
    JSON.stringify({
      error:
        'Fitur dompet saldo & penarikan dana (payout/withdraw) telah dihapus demi kepatuhan PBI 20/6/2018. Pembayaran dilakukan langsung ke mitra dan komisi 15% ditagihkan via Invoice Komisi.',
      code: 'WALLET_FLOW_REMOVED',
    }),
    {
      status: 410,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    },
  );
});
