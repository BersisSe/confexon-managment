-- Resolutions are Confexon event outputs: one list for both apps. Command only
-- stores the file; event_outputs holds the public link to it.
begin;

update storage.buckets set public = true where id = 'cmd-resolutions';

-- Event admins can already write event_outputs. This lets the rest of a
-- committee's managers add resolutions, only for files in their own folder.
create policy event_outputs_cmd_resolution_insert on public.event_outputs
  for insert to authenticated
  with check (
    kind = 'resolution'
    and exists (
      select 1 from public.cmd_committees c
       where c.event_id = event_outputs.event_id
         and public.cmd_can_manage(c.id)
         and event_outputs.url ~ ('^https://[a-z0-9]+\.supabase\.co/storage/v1/object/public/cmd-resolutions/' || c.id || '/[A-Za-z0-9_.-]+$')
    )
  );

commit;
