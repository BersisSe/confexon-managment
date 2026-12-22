-- A superadmin is not always around: event admins may reset the awards PIN too,
-- but only for someone on a committee of a conference they run.
create or replace function public.cmd_award_pin_reset(p_email text) returns boolean
language plpgsql security definer set search_path = public as $$
declare v_super boolean := coalesce(_is_superadmin(), false);
begin
  if not v_super
     and not exists (select 1 from events e where e.owner_id = auth.uid())
     and not exists (select 1 from event_admins a where a.user_id = auth.uid()) then
    raise exception 'not_allowed';
  end if;
  delete from cmd_award_pins p
   using auth.users u
   where u.id = p.user_id and lower(u.email) = lower(trim(p_email))
     and (v_super
       or exists (select 1 from cmd_staff s
                   where s.user_id = u.id and s.kind = 'academy' and s.committee_id is not null
                     and is_event_admin(s.event_id::text))
       or exists (select 1 from cmd_chairs h join cmd_committees c on c.id = h.committee_id
                   where h.user_id = u.id and is_event_admin(c.event_id::text)));
  return found;
end $$;
