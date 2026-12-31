// Call only from authenticated workers with their existing service client.
// Never include notification text, billing identifiers or raw SDK payloads.
export interface ProductEvent {
  user_id: string;
  event_key: string;
  event_name: string;
  fields: Record<string, unknown>;
  happened_at?: string;
}

export async function enqueueAnalytics(db: any, rows: ProductEvent[]) {
  if (!rows.length) return;
  try {
    const { error } = await db.from('product_analytics_outbox')
      .upsert(rows, { onConflict: 'event_key', ignoreDuplicates: true });
    if (error) console.warn('[analytics] enqueue failed', error.code);
  } catch {
    console.warn('[analytics] queue unavailable');
  }
}

function payloadId(value?: string) {
  return value && /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value) ? value : undefined;
}

export async function enqueuePushOutcomes(db: any, recipients: {
  user_id?: string; platform: string | null; message_id: string; ok: boolean; transport: string;
}[], data: Record<string, string>) {
  try {
    const kind = ['auto_pick_ready', 'admin_broadcast', 'agent_wins'].includes(data.type) ? data.type : 'other';
    const destination = ['agents', 'feed', 'outliers', 'story'].includes(data.route) ? data.route : 'other';
    let owner: string | undefined;
    if (payloadId(data.batch_id) && recipients.some(row => !row.user_id)) {
      const { data: batch } = await db.from('agent_win_alert_batches')
        .select('user_id').eq('id', data.batch_id).maybeSingle();
      owner = batch?.user_id;
    }
    await enqueueAnalytics(db, recipients.flatMap(row => {
      const user = row.user_id ?? owner;
      if (!user) return [];
      return [{
        user_id: user,
        event_key: 'push:' + row.message_id,
        event_name: row.ok ? 'Notification Accepted' : 'Notification Rejected',
        fields: {
          message_id: row.message_id, platform: row.platform, transport: row.transport,
          notification_type: kind, destination, agent_id: payloadId(data.agent_id),
          run_id: payloadId(data.run_id), campaign_id: payloadId(data.broadcast_id ?? data.batch_id ?? data.run_id),
        },
      }];
    }));
  } catch {
    console.warn('[analytics] push outcome unavailable');
  }
}
