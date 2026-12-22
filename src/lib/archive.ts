// Conferences archived in Confexon are kept, but listed apart. If this cannot be
// read they stay in the main list.
import { supabase } from '@/lib/supabase'

export async function archivedEventIds() {
  const { data } = await supabase.from('events').select('id').not('archived_at', 'is', null)
  return new Set((data ?? []).map((e) => e.id as string))
}
