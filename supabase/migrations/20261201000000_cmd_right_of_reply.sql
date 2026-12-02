-- Marks a speaker-list entry as a right of reply (moderated caucus).
alter table public.cmd_speakers add column right_of_reply boolean not null default false;
