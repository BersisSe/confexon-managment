-- Signing is one click: instead of a drawing, `signature` holds a fingerprint of
-- the award, its signer and the time. Any event admin's signature is enough.
begin;

create function public._cmd_award_fingerprint(a public.cmd_awards) returns text
language sql immutable set search_path = public as $$
  select regexp_replace(upper(substr(encode(extensions.digest(
    concat_ws('|', a.id, a.source, a.source_id, a.committee_name, a.title, a.signed_by, extract(epoch from a.released_at)),
    'sha256'), 'hex'), 1, 16)), '(.{4})(?!$)', '\1-', 'g')
$$;

drop function public.cmd_award_sign(uuid[], text);

create function public.cmd_award_sign(p_ids uuid[]) returns integer
language plpgsql security definer set search_path = public as $$
declare v_name text; r cmd_awards%rowtype; v_count integer := 0; v_user uuid;
begin
  select coalesce(nullif(trim(full_name), ''), email) into v_name from profiles where id = auth.uid();
  for r in select * from cmd_awards where id = any(p_ids) for update loop
    if r.status <> 'submitted' or not coalesce(is_event_admin(r.event_id::text), false) then
      raise exception 'not_allowed';
    end if;
    r.status := 'released';
    r.signed_by := auth.uid();
    r.signer_name := coalesce(v_name, '—');
    r.released_at := now();
    update cmd_awards set status = r.status, signed_by = r.signed_by, signer_name = r.signer_name,
           released_at = r.released_at, signature = _cmd_award_fingerprint(r)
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

-- A superadmin's change also renews the fingerprint of a signed award.
create or replace function public.cmd_award_override(p_id uuid, p_title text default null, p_delegate uuid default null, p_delete boolean default false)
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
  r.title := coalesce(nullif(trim(p_title), ''), r.title);
  update cmd_awards set source = r.source, source_id = r.source_id, delegate_name = r.delegate_name,
         country = r.country, title = r.title, edited_by = auth.uid(), edited_at = now(),
         signature = case when r.status = 'released' then _cmd_award_fingerprint(r) end
   where id = p_id;
end $$;

revoke execute on function public._cmd_award_fingerprint(public.cmd_awards), public.cmd_award_sign(uuid[])
  from public, anon, authenticated;
grant execute on function public.cmd_award_sign(uuid[]) to authenticated;

commit;
