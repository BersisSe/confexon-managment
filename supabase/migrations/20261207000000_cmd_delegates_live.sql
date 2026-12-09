-- Delegates are read live from the Confexon tables instead of being copied.
-- No Confexon table is changed. Apply while no session is open, since delegate
-- ids change (devices must reload).
begin;

do $$ begin
  if exists (select 1 from public.cmd_sessions where status = 'open') then
    raise exception 'close all open sessions first';
  end if;
end $$;

-- History now points at an id derived from the Confexon row, so there is no
-- table left to reference.
alter table public.cmd_attendance drop constraint cmd_attendance_delegate_id_fkey;
alter table public.cmd_speakers drop constraint cmd_speakers_delegate_id_fkey;
alter table public.cmd_speakers drop constraint cmd_speakers_yielded_from_fkey;
alter table public.cmd_motions drop constraint cmd_motions_delegate_id_fkey;
alter table public.cmd_ballots drop constraint cmd_ballots_delegate_id_fkey;

create temp table id_map on commit drop as
  select id as old_id, md5(source || ':' || source_id)::uuid as new_id from public.cmd_delegates;

update public.cmd_attendance t set delegate_id = m.new_id from id_map m where t.delegate_id = m.old_id;
update public.cmd_speakers t set delegate_id = m.new_id from id_map m where t.delegate_id = m.old_id;
update public.cmd_speakers t set yielded_from = m.new_id from id_map m where t.yielded_from = m.old_id;
update public.cmd_motions t set delegate_id = m.new_id from id_map m where t.delegate_id = m.old_id;
update public.cmd_ballots t set delegate_id = m.new_id from id_map m where t.delegate_id = m.old_id;

drop table public.cmd_delegates;

-- Runs with the owner's rights on purpose: chairs get these columns only, and
-- only for committees they manage.
create view public.cmd_delegates with (security_barrier = true) as
select md5(d.source || ':' || d.source_id)::uuid as id, c.id as committee_id,
       d.source, d.source_id, d.user_id, d.display_name, d.country
from (
  select 'application' as source, a.id::text as source_id, a."user" as user_id,
         coalesce(p.full_name, '—') as display_name, a.alloc_country as country,
         a.event as event_id, a.alloc_committee as committee
  from public.event_delegate_applications a
  left join public.profiles p on p.id = a."user"
  union all
  select 'imported_applicant', i.id::text, i.user_id, i.full_name, i.alloc_country,
         i.event_id, i.alloc_committee
  from public.event_imported_applicants i
  union all
  select 'imported_member', m.id::text, m.user_id, m.full_name, m.alloc_country,
         pt.event_id, m.alloc_committee
  from public.event_imported_party_members m
  join public.event_imported_parties pt on pt.id = m.imported_party_id
) d
join public.cmd_committees c on c.event_id = d.event_id and trim(c.name) = trim(d.committee)
where nullif(trim(d.country), '') is not null
  and public.cmd_can_manage(c.id);

revoke all on public.cmd_delegates from anon, authenticated;
grant select on public.cmd_delegates to authenticated;

-- Committees keep their own rows (chairs, sessions and files hang off them).
-- Crisis cabinets become "Committee - Side", the name Confexon allocates to.
-- Same function name, so the Confexon app keeps working.
create or replace function public.cmd_sync_roster(p_event uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_event_admin(p_event::text) then raise exception 'not allowed'; end if;

  insert into cmd_committees (event_id, name, sort_order)
  select p_event,
         case when s.side is null then trim(t.c->>'name') else trim(t.c->>'name') || ' - ' || trim(s.side) end,
         (t.ord - 1)::int
  from events e
  cross join lateral jsonb_array_elements(e.committee_structure) with ordinality as t(c, ord)
  left join lateral jsonb_array_elements_text(
    case when jsonb_typeof(t.c->'sides') = 'array' then t.c->'sides' else '[]'::jsonb end
  ) as s(side) on trim(s.side) <> ''
  where e.id = p_event and nullif(trim(t.c->>'name'), '') is not null
  on conflict (event_id, name) do nothing;
end $$;

commit;
