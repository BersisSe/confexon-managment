-- Access requests were open to every signed-in user for every upcoming event.
-- Only people assigned to the event's academy or organization team may see its
-- committees here; cmd_request_access reads this list, so it is limited too.
create or replace function public.cmd_list_requestable_events()
returns table(event_id uuid, title text, event_date text, committees jsonb)
language sql stable security definer set search_path to 'public'
as $function$
  select e.id, e.title, e.event_date,
         jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name)
                   order by c.sort_order, c.name)
    from events e
    join cmd_committees c on c.event_id = e.id
   where case when e.event_date ~ '^\d{4}-\d{2}-\d{2}'
              then left(e.event_date, 10) >= to_char(current_date - 3, 'YYYY-MM-DD')
              else true end
     and (
       exists (select 1 from cmd_staff s
                where s.event_id = e.id and s.user_id = auth.uid())
       or exists (select 1 from cmd_chairs h
                    join cmd_committees hc on hc.id = h.committee_id
                   where hc.event_id = e.id and h.user_id = auth.uid())
       -- Assigned in Confexon but not yet synced into cmd_staff.
       or exists (select 1 from event_academy_applications a
                   where a.event = e.id and a."user" = auth.uid()
                     and a.assigned_role is not null)
       or exists (select 1 from event_orga_applications o
                   where o.event = e.id and o."user" = auth.uid()
                     and o.assigned is not null)
     )
   group by e.id, e.title, e.event_date
   order by e.event_date;
$function$;
