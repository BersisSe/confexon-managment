// Flags named by URL in the committee file ("flags": { seat: url }). A seat
// without one, or whose picture does not load, gets its country's flag if any.
import { inject, provide, ref, type InjectionKey, type Ref } from 'vue'
import { committeeFlags, type SeatFlags } from './committeeSchema'
import { supabase } from './supabase'

const KEY: InjectionKey<Ref<SeatFlags>> = Symbol('seat-flags')

// A page showing one committee calls this; every CountryFlag below uses it.
export function provideSeatFlags() {
  const flags = ref<SeatFlags>({})
  provide(KEY, flags)
  return {
    flags,
    set(next: SeatFlags = {}) {
      flags.value = next
      for (const url of new Set(Object.values(next))) new Image().src = url
    },
  }
}
export const useSeatFlags = () => inject(KEY, ref<SeatFlags>({}))

// A conference committee's flags, from the structure saved on its event.
export async function fetchSeatFlags(eventId: string, committeeName: string): Promise<SeatFlags> {
  const { data } = await supabase.from('events').select('committee_structure').eq('id', eventId).single()
  return committeeFlags(data?.committee_structure, committeeName)
}
