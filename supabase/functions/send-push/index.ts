// Supabase Edge Function: send-push
// Envía notificaciones Push (Firebase Cloud Messaging HTTP v1) a Android y Web
// incluso cuando la app está cerrada.
//
// Secretos requeridos en Supabase (Project Settings -> Edge Functions -> Secrets):
//   FIREBASE_SERVICE_ACCOUNT  -> Contenido JSON completo de la cuenta de servicio de Firebase
//   (SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY los inyecta Supabase automáticamente)

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { SignJWT, importPKCS8 } from 'https://esm.sh/jose@5.6.3';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

async function getFirebaseAccessToken(serviceAccount: {
  client_email: string;
  private_key: string;
}) {
  const privateKey = await importPKCS8(serviceAccount.private_key, 'RS256');
  const jwt = await new SignJWT({
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
  })
    .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
    .setIssuer(serviceAccount.client_email)
    .setAudience('https://oauth2.googleapis.com/token')
    .setIssuedAt()
    .setExpirationTime('1h')
    .sign(privateKey);

  const tokenRes = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: jwt,
    }),
  });

  const tokenData = await tokenRes.json();
  if (!tokenData.access_token) {
    throw new Error(`OAuth error: ${JSON.stringify(tokenData)}`);
  }
  return tokenData.access_token as string;
}

async function sendFcmMessage(
  accessToken: string,
  projectId: string,
  token: string,
  title: string,
  body: string,
  route: string
) {
  const url = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;
  const res = await fetch(url, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      message: {
        token,
        notification: { title, body },
        data: { route },
      },
    }),
  });
  return res.ok;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const payload = await req.json();
    const table = payload.table as string;
    const record = payload.record as Record<string, unknown>;

    if (!table || !record) {
      return new Response(JSON.stringify({ ok: false, error: 'Missing table or record' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const firebaseRaw = Deno.env.get('FIREBASE_SERVICE_ACCOUNT');

    if (!firebaseRaw) {
      throw new Error('Falta el secreto FIREBASE_SERVICE_ACCOUNT en Supabase.');
    }

    const serviceAccount = JSON.parse(firebaseRaw);
    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    let title = 'Centro Infantil Recrea';
    let body = 'Tienes una nueva notificación.';
    let route = '/home';
    let targetTokens: string[] = [];

    // 1. COMUNICADO / ANOTACIÓN / RETRASO
    if (table === 'agenda_entries') {
      const type = String(record.type || '');
      const cleanContent = String(record.content || '').replace(/\[IMG:.*?\]/g, '').trim();

      if (type === 'comunicado') {
        title = 'Se ha publicado un nuevo comunicado';
        body = `${record.title || 'Comunicado'}: ${cleanContent}`.slice(0, 140);
        route = '/agenda';

        const { data } = await supabase
          .from('profiles')
          .select('fcm_token')
          .eq('role', 'padre')
          .not('fcm_token', 'is', null);
        targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
      } else if (type === 'anotacion' && record.student_id) {
        title = 'Nueva anotación en Agenda';
        body = `${record.title || 'Nota de aula'}: ${cleanContent}`.slice(0, 140);
        route = '/agenda';

        const { data: rels } = await supabase
          .from('student_parents')
          .select('parent_id')
          .eq('student_id', record.student_id);
        const parentIds = (rels || []).map((r) => r.parent_id);
        if (parentIds.length > 0) {
          const { data } = await supabase
            .from('profiles')
            .select('fcm_token')
            .in('id', parentIds)
            .not('fcm_token', 'is', null);
          targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
        }
      } else if (type === 'retraso') {
        title = `Aviso de retraso: ${record.title || 'Alumno'}`;
        body = `${cleanContent} (${record.author || 'Apoderado'})`;
        route = '/home';

        const { data } = await supabase
          .from('profiles')
          .select('fcm_token')
          .in('role', ['admin', 'maestra'])
          .not('fcm_token', 'is', null);
        targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
      }
    }

    // 2. RECORDATORIO ("Notificar a todos" / botón individual)
    else if (table === 'agenda_reminders' && record.parent_id) {
      title = 'Recordatorio: Comunicado pendiente por firmar';
      body = 'Dirección te recuerda revisar y firmar un comunicado importante en tu Agenda RECREA.';
      route = '/agenda';

      const { data } = await supabase
        .from('profiles')
        .select('fcm_token')
        .eq('id', record.parent_id)
        .not('fcm_token', 'is', null);
      targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
    }

    // 3. PAGOS Y VOUCHERS
    else if (table === 'payments') {
      const status = String(record.status || '');
      const concept = String(record.concept || 'Pensión');
      const amount = String(record.amount || '');

      if (status === 'EN_REVISION') {
        title = `Nuevo Voucher por Validar (S/ ${amount})`;
        body = `Se subió un comprobante de ${concept}. Toca para revisar en Tesorería.`;
        route = '/payments';

        const { data } = await supabase
          .from('profiles')
          .select('fcm_token')
          .eq('role', 'admin')
          .not('fcm_token', 'is', null);
        targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
      } else if (record.student_id && (status === 'PENDIENTE' || status === 'PAGADO' || status === 'RECHAZADO')) {
        if (status === 'PENDIENTE') {
          title = `Nuevo cobro pendiente: ${concept}`;
          body = `Monto S/ ${amount}. Recuerda subir tu comprobante en la sección Pagos.`;
        } else if (status === 'PAGADO') {
          title = `¡Pago validado!: ${concept}`;
          body = `Tu comprobante de S/ ${amount} fue aprobado. Ya puedes descargar tu recibo PDF.`;
        } else {
          title = `Voucher observado: ${concept}`;
          body = `Por favor revisa y vuelve a adjuntar tu comprobante de S/ ${amount}.`;
        }
        route = '/payments_parent';

        const { data: rels } = await supabase
          .from('student_parents')
          .select('parent_id')
          .eq('student_id', record.student_id);
        const parentIds = (rels || []).map((r) => r.parent_id);
        if (parentIds.length > 0) {
          const { data } = await supabase
            .from('profiles')
            .select('fcm_token')
            .in('id', parentIds)
            .not('fcm_token', 'is', null);
          targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
        }
      }
    }

    // 4. EVENTOS DE CALENDARIO
    else if (table === 'calendar_events') {
      const audience = String(record.target_audience || 'todos').toLowerCase();
      const category = String(record.category || '');
      const eventDate = String(record.event_date || '');

      title =
        category === 'pago'
          ? `Fecha de Pago (${eventDate}): ${record.title}`
          : `Nuevo Evento (${eventDate}): ${record.title}`;
      body = String(record.description || 'Revisa el calendario escolar en tu app RECREA.');
      route = '/calendar';

      let roles: string[] = ['admin', 'maestra', 'padre'];
      if (audience === 'padres') roles = ['padre', 'admin'];
      else if (audience === 'maestras') roles = ['maestra', 'admin'];
      else if (audience === 'privado') roles = [];

      if (roles.length > 0) {
        const { data } = await supabase
          .from('profiles')
          .select('fcm_token')
          .in('role', roles)
          .not('fcm_token', 'is', null);
        targetTokens = (data || []).map((r) => r.fcm_token).filter(Boolean);
      }
    }

    const uniqueTokens = [...new Set(targetTokens)];
    if (uniqueTokens.length === 0) {
      return new Response(JSON.stringify({ ok: true, sent: 0 }), {
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const accessToken = await getFirebaseAccessToken(serviceAccount);
    let sentCount = 0;
    for (const token of uniqueTokens) {
      const ok = await sendFcmMessage(
        accessToken,
        serviceAccount.project_id,
        token,
        title,
        body,
        route
      );
      if (ok) sentCount++;
    }

    return new Response(JSON.stringify({ ok: true, sent: sentCount }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  } catch (err) {
    return new Response(JSON.stringify({ ok: false, error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
});
