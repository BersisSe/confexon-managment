-- Private storage for committee resolution files: <committee_id>/<file>.
-- cmd_can_manage covers the committee's chairs and all of the event's admins.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('cmd-resolutions', 'cmd-resolutions', false, 10485760, array[
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
]);

create policy cmd_resolutions_read on storage.objects for select to authenticated
  using (bucket_id = 'cmd-resolutions' and public.cmd_can_manage(((storage.foldername(name))[1])::uuid));

create policy cmd_resolutions_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'cmd-resolutions' and public.cmd_can_manage(((storage.foldername(name))[1])::uuid));
