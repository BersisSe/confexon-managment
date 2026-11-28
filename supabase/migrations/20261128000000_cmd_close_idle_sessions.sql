-- End sessions nobody has touched for a while. Runs on the server, so it works
-- even when every device is closed.
create extension if not exists pg_cron;

create function public.cmd_close_idle_sessions(p_idle interval default interval '6 hours') returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  with activity as (
    select s.id, greatest(
      s.started_at,
      (select max(created_at) from cmd_log where session_id = s.id),
      (select max(updated_at) from cmd_attendance where session_id = s.id),
      (select max(greatest(started_at, running_since, finished_at)) from cmd_speakers where session_id = s.id),
      (select max(greatest(created_at, running_since)) from cmd_motions where session_id = s.id),
      (select max(created_at) from cmd_votes where session_id = s.id),
      (select max(created_at) from cmd_notes where session_id = s.id),
      (select max(updated_at) from cmd_documents where session_id = s.id)
    ) as last_at
    from cmd_sessions s
    where s.status = 'open'
  ), closed as (
    -- ended_at is the last real activity, not the time of this clean-up.
    update cmd_sessions s set status = 'closed', ended_at = a.last_at
    from activity a
    where s.id = a.id and s.status = 'open' and a.last_at < now() - p_idle
    returning s.id
  ), speakers as (
    update cmd_speakers set running_since = null
    where session_id in (select id from closed) and running_since is not null
  ), motions as (
    update cmd_motions set running_since = null
    where session_id in (select id from closed) and running_since is not null
  )
  insert into cmd_log (session_id, kind, data)
  select id, 'session_ended', '{"auto": true}'::jsonb from closed;

  get diagnostics n = row_count;
  return n;
end $$;

-- Only the scheduler may call it.
revoke execute on function public.cmd_close_idle_sessions(interval) from public, anon, authenticated;

select cron.schedule('cmd-close-idle-sessions', '*/15 * * * *', 'select public.cmd_close_idle_sessions()');
