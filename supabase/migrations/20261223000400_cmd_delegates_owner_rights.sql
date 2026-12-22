-- Chairs and academy staff saw no delegates: the view had been switched to
-- security_invoker, so the Confexon tables' own row rules (event admins only)
-- applied to them. It is meant to run with the owner's rights and does its own
-- check with cmd_can_manage. Supabase's advisor flags such views; do not "fix"
-- this one that way.
alter view public.cmd_delegates set (security_invoker = false);
