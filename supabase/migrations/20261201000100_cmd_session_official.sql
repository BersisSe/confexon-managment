-- Whether the committee is in official session; the management view shows it.
alter table public.cmd_sessions add column official boolean not null default true;
