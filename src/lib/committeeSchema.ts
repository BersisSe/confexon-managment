// The Confexon committee file ("confexon.committees", v1). Mirrors the app's
// lib/features/admin/event/committee_schema.dart, so files move both ways.
export interface SchemaSide { name: string; capacity?: number; seats?: string[] }
export interface SchemaCommittee {
  name: string; topic?: string; capacity?: number; seats?: string[]; sides?: SchemaSide[]
}
export interface CommitteeSchema { category?: string; committees: SchemaCommittee[] }

const ID = 'confexon.committees'
const VERSION = 1

const text = (v: unknown) => (v == null ? '' : String(v).trim())
const record = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v)

function unique<T>(list: T[], key: (x: T) => string) {
  const seen = new Set<string>()
  return list.filter((x) => {
    const k = key(x).toLowerCase()
    return !!k && !seen.has(k) && !!seen.add(k)
  })
}

export const splitSeats = (raw: string) => unique(raw.split(/[\n,;]/).map(text), (s) => s)

// A list keeps commas inside a name; a plain string is split.
const seats = (v: unknown) =>
  typeof v === 'string' ? splitSeats(v) : Array.isArray(v) ? unique(v.map(text), (s) => s) : []

const capacity = (v: unknown) => {
  const n = Number(text(v))
  return Number.isInteger(n) && n > 0 ? n : undefined
}

function side(raw: unknown): SchemaSide {
  if (!record(raw)) return { name: typeof raw === 'string' ? raw.trim() : '' }
  return { name: text(raw.name), capacity: capacity(raw.capacity), seats: seats(raw.seats) }
}

function committee(raw: unknown): SchemaCommittee {
  if (!record(raw)) return { name: typeof raw === 'string' ? raw.trim() : '' }
  const sides = unique((Array.isArray(raw.sides) ? raw.sides : []).map(side), (s) => s.name)
  const base = { name: text(raw.name), topic: text(raw.topic) }
  // With cabinets, capacity and seats belong to each cabinet.
  return sides.length ? { ...base, sides } : { ...base, capacity: capacity(raw.capacity), seats: seats(raw.seats) }
}

// Throws 'json', 'schema' or 'empty'.
export function parseSchema(source: string): CommitteeSchema {
  let data: unknown
  try { data = JSON.parse(source.replace(/^﻿/, '')) } catch { throw new Error('json') }
  if (record(data) && data.schema != null && data.schema !== ID) throw new Error('schema')
  const list = Array.isArray(data) ? data : record(data) ? data.committees : null
  if (!Array.isArray(list)) throw new Error('schema')
  const committees = unique(list.map(committee), (c) => c.name)
  if (!committees.length) throw new Error('empty')
  return { category: record(data) ? text(data.category) || undefined : undefined, committees }
}

export function encodeSchema(s: CommitteeSchema) {
  // Empty values are left out, as the app does.
  const tidy = (k: string, v: unknown) => (v === '' || (k === 'seats' && Array.isArray(v) && !v.length) ? undefined : v)
  return JSON.stringify({ schema: ID, version: VERSION, category: s.category, committees: s.committees }, tidy, 2)
}
