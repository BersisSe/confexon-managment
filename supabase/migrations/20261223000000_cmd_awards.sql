-- Verified awards. Chairs pick, an event admin signs and sends, and only a
-- superadmin may change a chair's pick. No table writes are granted: every
-- change goes through a function below. Confexon reads released rows directly.
begin;

create table public.cmd_awards (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  committee_id uuid not null references public.cmd_committees(id) on delete cascade,
  committee_name text not null,
  -- The Confexon row the delegate came from, so a later account claim still finds it.
  source text not null,
  source_id text not null,
  delegate_name text not null,
  country text not null,
  title text not null check (length(trim(title)) between 1 and 80),
  status text not null default 'draft' check (status in ('draft', 'submitted', 'released')),
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  signed_by uuid,
  signer_name text,
  signature text,
  released_at timestamptz,
  edited_by uuid,
  edited_at timestamptz,
  -- Nothing is released without a signature.
  check (status <> 'released' or (signed_by is not null and signature is not null and released_at is not null))
);
create index cmd_awards_committee on public.cmd_awards (committee_id);
create index cmd_awards_event on public.cmd_awards (event_id);

-- The delegate's account, if they have one now.
create function public.cmd_award_winner(p_source text, p_source_id text) returns uuid
language sql stable security definer set search_path = public as $$
  select case p_source
    when 'application' then (select a."user" from event_delegate_applications a where a.id::text = p_source_id)
    when 'imported_applicant' then (select i.user_id from event_imported_applicants i where i.id::text = p_source_id)
    when 'imported_member' then (select m.user_id from event_imported_party_members m where m.id::text = p_source_id)
  end
$$;

-- Answers only about the caller, so it cannot be used to look accounts up.
create function public.cmd_award_mine(p_source text, p_source_id text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(cmd_award_winner(p_source, p_source_id) = auth.uid(), false)
$$;

alter table public.cmd_awards enable row level security;
revoke all on public.cmd_awards from anon, authenticated;
grant select on public.cmd_awards to authenticated;
create policy cmd_awards_read on public.cmd_awards for select to authenticated
  using (
    cmd_can_manage(committee_id)
    or _is_superadmin()
    or (status = 'released' and cmd_award_mine(source, source_id))
  );

-- A committee's delegates, without the caller check of the cmd_delegates view.
create function public._cmd_award_roster(p_committee uuid)
returns table(id uuid, source text, source_id text, display_name text, country text)
language sql stable security definer set search_path = public as $$
  select md5(d.source || ':' || d.source_id)::uuid, d.source, d.source_id, d.display_name, d.country
  from (
    select 'application' as source, a.id::text as source_id, coalesce(p.full_name, '—') as display_name,
           a.alloc_country as country, a.event as event_id, a.alloc_committee as committee
      from event_delegate_applications a left join profiles p on p.id = a."user"
    union all
    select 'imported_applicant', i.id::text, i.full_name, i.alloc_country, i.event_id, i.alloc_committee
      from event_imported_applicants i
    union all
    select 'imported_member', m.id::text, m.full_name, m.alloc_country, pt.event_id, m.alloc_committee
      from event_imported_party_members m join event_imported_parties pt on pt.id = m.imported_party_id
  ) d
  join cmd_committees c on c.event_id = d.event_id and trim(c.name) = trim(d.committee)
  where c.id = p_committee and nullif(trim(d.country), '') is not null
$$;

create function public.cmd_award_add(p_committee uuid, p_delegate uuid, p_title text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not coalesce(cmd_can_manage(p_committee), false) then raise exception 'not_allowed'; end if;
  insert into cmd_awards (event_id, committee_id, committee_name, source, source_id, delegate_name, country, title)
  select c.event_id, c.id, c.name, r.source, r.source_id, r.display_name, r.country, trim(p_title)
    from cmd_committees c, _cmd_award_roster(c.id) r
   where c.id = p_committee and r.id = p_delegate
  returning id into v_id;
  if v_id is null then raise exception 'delegate_not_found'; end if;
  return v_id;
end $$;

-- Chairs take back their own draft.
create function public.cmd_award_remove(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from cmd_awards where id = p_id and status = 'draft' and cmd_can_manage(committee_id);
  if not found then raise exception 'not_allowed'; end if;
end $$;

create function public.cmd_award_submit(p_committee uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_event uuid; v_name text; v_admin uuid;
begin
  if not coalesce(cmd_can_manage(p_committee), false) then raise exception 'not_allowed'; end if;
  update cmd_awards set status = 'submitted' where committee_id = p_committee and status = 'draft';
  if not found then return; end if;
  select event_id, name into v_event, v_name from cmd_committees where id = p_committee;
  for v_admin in
    select owner_id from events where id = v_event and owner_id is not null
    union select user_id from event_admins where event_id::text = v_event::text
  loop
    perform _cmd_notify(v_admin, v_event, 'Ödüller imza bekliyor', v_name || ' ödülleri gönderildi.', 'cmd_award_submitted');
  end loop;
end $$;

create function public.cmd_award_send_back(p_committee uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from cmd_committees c where c.id = p_committee and is_event_admin(c.event_id::text)) then
    raise exception 'not_allowed';
  end if;
  update cmd_awards set status = 'draft' where committee_id = p_committee and status = 'submitted';
end $$;

-- The executive signature releases the awards. All of them, or none.
create function public.cmd_award_sign(p_ids uuid[], p_signature text) returns integer
language plpgsql security definer set search_path = public as $$
declare v_name text; r cmd_awards%rowtype; v_count integer := 0; v_user uuid;
begin
  if p_signature is null or p_signature not like 'data:image/png;base64,%' or length(p_signature) > 200000 then
    raise exception 'bad_signature';
  end if;
  select coalesce(nullif(trim(full_name), ''), email) into v_name from profiles where id = auth.uid();
  for r in select * from cmd_awards where id = any(p_ids) for update loop
    if r.status <> 'submitted' or not coalesce(is_event_admin(r.event_id::text), false) then
      raise exception 'not_allowed';
    end if;
    update cmd_awards set status = 'released', signed_by = auth.uid(), signer_name = coalesce(v_name, '—'),
           signature = p_signature, released_at = now()
     where id = r.id;
    v_count := v_count + 1;
    v_user := cmd_award_winner(r.source, r.source_id);
    if v_user is not null then
      perform _cmd_notify(v_user, r.event_id, 'Ödül kazandın', r.title || ' · ' || r.committee_name, 'cmd_award');
    end if;
  end loop;
  if v_count <> coalesce(cardinality(p_ids), 0) then raise exception 'changed'; end if;
  return v_count;
end $$;

-- Superadmin only: change the name or the delegate of any award, or withdraw it.
create function public.cmd_award_override(p_id uuid, p_title text default null, p_delegate uuid default null, p_delete boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare r cmd_awards%rowtype;
begin
  if not coalesce(_is_superadmin(), false) then raise exception 'not_allowed'; end if;
  select * into r from cmd_awards where id = p_id for update;
  if r.id is null then raise exception 'not_found'; end if;
  if p_delete then delete from cmd_awards where id = p_id; return; end if;
  if p_delegate is not null then
    select x.source, x.source_id, x.display_name, x.country
      into r.source, r.source_id, r.delegate_name, r.country
      from _cmd_award_roster(r.committee_id) x where x.id = p_delegate;
    if r.source is null then raise exception 'delegate_not_found'; end if;
  end if;
  update cmd_awards set source = r.source, source_id = r.source_id, delegate_name = r.delegate_name,
         country = r.country, title = coalesce(nullif(trim(p_title), ''), title),
         edited_by = auth.uid(), edited_at = now()
   where id = p_id;
end $$;

create function public.cmd_award_delegates(p_committee uuid)
returns table(id uuid, display_name text, country text)
language sql stable security definer set search_path = public as $$
  select r.id, r.display_name, r.country from _cmd_award_roster(p_committee) r
   where _is_superadmin() order by r.country
$$;

revoke execute on function
  public.cmd_award_winner(text, text), public.cmd_award_mine(text, text), public._cmd_award_roster(uuid), public.cmd_award_add(uuid, uuid, text),
  public.cmd_award_remove(uuid), public.cmd_award_submit(uuid), public.cmd_award_send_back(uuid),
  public.cmd_award_sign(uuid[], text), public.cmd_award_override(uuid, text, uuid, boolean), public.cmd_award_delegates(uuid)
  from public, anon, authenticated;
grant execute on function
  public.cmd_award_mine(text, text), public.cmd_award_add(uuid, uuid, text), public.cmd_award_remove(uuid),
  public.cmd_award_submit(uuid), public.cmd_award_send_back(uuid), public.cmd_award_sign(uuid[], text),
  public.cmd_award_override(uuid, text, uuid, boolean), public.cmd_award_delegates(uuid)
  to authenticated;

commit;
