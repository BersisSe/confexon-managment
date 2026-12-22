-- Delegates get at the chairs' computers. So chairs can no longer read the
-- awards table: drafts open only with their own PIN, and once sent they cannot
-- read the names at all. A wrong PIN is answered, not raised, so it stays counted.
begin;

create table public.cmd_award_pins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  hash text not null,
  tries integer not null default 0,
  locked_until timestamptz
);
alter table public.cmd_award_pins enable row level security;
revoke all on public.cmd_award_pins from anon, authenticated;

alter policy cmd_awards_read on public.cmd_awards
  using (is_event_admin(event_id::text) or _is_superadmin() or (status = 'released' and cmd_award_mine(source, source_id)));

-- 'ok', 'no_pin', 'wrong' or 'locked'. Five wrong tries lock it for 15 minutes.
create function public._cmd_award_pin(p_pin text) returns text
language plpgsql security definer set search_path = public as $$
declare r cmd_award_pins%rowtype;
begin
  select * into r from cmd_award_pins where user_id = auth.uid() for update;
  if r.user_id is null then return 'no_pin'; end if;
  if r.locked_until > now() then return 'locked'; end if;
  if p_pin is null then return 'wrong'; end if;
  if extensions.crypt(p_pin, r.hash) = r.hash then
    update cmd_award_pins set tries = 0, locked_until = null where user_id = r.user_id;
    return 'ok';
  end if;
  update cmd_award_pins
     set tries = case when r.tries >= 4 then 0 else r.tries + 1 end,
         locked_until = case when r.tries >= 4 then now() + interval '15 minutes' end
   where user_id = r.user_id;
  return case when r.tries >= 4 then 'locked' else 'wrong' end;
end $$;

-- Only sets a first PIN; a forgotten one is reset by a superadmin.
create function public.cmd_award_pin_set(p_pin text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or p_pin !~ '^\d{4,8}$' then raise exception 'bad_pin'; end if;
  insert into cmd_award_pins (user_id, hash) values (auth.uid(), extensions.crypt(p_pin, extensions.gen_salt('bf')))
  on conflict (user_id) do nothing;
  return case when found then 'ok' else 'exists' end;
end $$;

create function public.cmd_award_pin_reset(p_email text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(_is_superadmin(), false) then raise exception 'not_allowed'; end if;
  delete from cmd_award_pins where user_id in (select id from auth.users where lower(email) = lower(trim(p_email)));
  return found;
end $$;

-- The number sent is shown without a PIN; names never are once sent.
create function public.cmd_award_list(p_committee uuid, p_pin text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_status text; v_sent integer;
begin
  if not coalesce(cmd_can_manage(p_committee), false) then raise exception 'not_allowed'; end if;
  select count(*) into v_sent from cmd_awards where committee_id = p_committee and status <> 'draft';
  if p_pin is null then
    select case when locked_until > now() then 'locked' else 'need_pin' end into v_status
      from cmd_award_pins where user_id = auth.uid();
    return jsonb_build_object('status', coalesce(v_status, 'no_pin'), 'sent', v_sent);
  end if;
  v_status := _cmd_award_pin(p_pin);
  return jsonb_build_object('status', v_status, 'sent', v_sent, 'drafts',
    case when v_status = 'ok' then coalesce((
      select jsonb_agg(jsonb_build_object('id', id, 'title', title, 'delegate_name', delegate_name, 'country', country) order by created_at)
        from cmd_awards where committee_id = p_committee and status = 'draft'), '[]'::jsonb)
    else '[]'::jsonb end);
end $$;

-- Writing needs the PIN too, so nobody slips in an award of their own.
drop function public.cmd_award_add(uuid, uuid, text);
drop function public.cmd_award_remove(uuid);
drop function public.cmd_award_submit(uuid);

create function public.cmd_award_add(p_committee uuid, p_delegate uuid, p_title text, p_pin text) returns text
language plpgsql security definer set search_path = public as $$
declare v_status text;
begin
  if not coalesce(cmd_can_manage(p_committee), false) then raise exception 'not_allowed'; end if;
  v_status := _cmd_award_pin(p_pin);
  if v_status <> 'ok' then return v_status; end if;
  insert into cmd_awards (event_id, committee_id, committee_name, source, source_id, delegate_name, country, title)
  select c.event_id, c.id, c.name, r.source, r.source_id, r.display_name, r.country, trim(p_title)
    from cmd_committees c, _cmd_award_roster(c.id) r
   where c.id = p_committee and r.id = p_delegate;
  if not found then raise exception 'delegate_not_found'; end if;
  return 'ok';
end $$;

create function public.cmd_award_remove(p_id uuid, p_pin text) returns text
language plpgsql security definer set search_path = public as $$
declare v_status text;
begin
  v_status := _cmd_award_pin(p_pin);
  if v_status <> 'ok' then return v_status; end if;
  delete from cmd_awards where id = p_id and status = 'draft' and cmd_can_manage(committee_id);
  if not found then raise exception 'not_allowed'; end if;
  return 'ok';
end $$;

create function public.cmd_award_submit(p_committee uuid, p_pin text) returns text
language plpgsql security definer set search_path = public as $$
declare v_status text; v_event uuid; v_name text; v_admin uuid;
begin
  if not coalesce(cmd_can_manage(p_committee), false) then raise exception 'not_allowed'; end if;
  v_status := _cmd_award_pin(p_pin);
  if v_status <> 'ok' then return v_status; end if;
  update cmd_awards set status = 'submitted' where committee_id = p_committee and status = 'draft';
  if not found then return 'ok'; end if;
  select event_id, name into v_event, v_name from cmd_committees where id = p_committee;
  for v_admin in
    select owner_id from events where id = v_event and owner_id is not null
    union select user_id from event_admins where event_id::text = v_event::text
  loop
    perform _cmd_notify(v_admin, v_event, 'Ödüller imza bekliyor', v_name || ' ödülleri gönderildi.', 'cmd_award_submitted');
  end loop;
  return 'ok';
end $$;

revoke execute on function
  public._cmd_award_pin(text), public.cmd_award_pin_set(text), public.cmd_award_pin_reset(text),
  public.cmd_award_list(uuid, text), public.cmd_award_add(uuid, uuid, text, text),
  public.cmd_award_remove(uuid, text), public.cmd_award_submit(uuid, text)
  from public, anon, authenticated;
grant execute on function
  public.cmd_award_pin_set(text), public.cmd_award_pin_reset(text), public.cmd_award_list(uuid, text),
  public.cmd_award_add(uuid, uuid, text, text), public.cmd_award_remove(uuid, text), public.cmd_award_submit(uuid, text)
  to authenticated;

commit;
