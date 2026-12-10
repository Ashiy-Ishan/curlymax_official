-- Owner-authored announcements and future event details. Apply once to existing projects.
begin;
create table public.announcements (
 id uuid primary key default gen_random_uuid(),
 title text not null check(length(trim(title)) between 1 and 200),
 details text not null check(length(trim(details)) between 1 and 5000),
 event_at timestamptz,
 location text check(location is null or length(location) <= 200),
 link_url text check(link_url is null or (length(link_url) <= 1000 and link_url ~ '^https://[A-Za-z0-9.-]+([/?#][^[:space:]]*)?$')),
 status text not null default 'draft' check(status in ('draft','published')),
 published_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
alter table public.announcements enable row level security;
create policy announcements_read on public.announcements for select to anon,authenticated
 using(status='published' or public.is_owner());
create policy announcements_owner on public.announcements for all to authenticated
 using(public.is_owner()) with check(public.is_owner());
revoke all on public.announcements from public,anon,authenticated;
grant select on public.announcements to anon,authenticated;
grant insert,update,delete on public.announcements to authenticated;

create function public.announcement_visible(target uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.announcements a where a.id=target and a.status='published')
$$;
revoke all on function public.announcement_visible(uuid) from public,anon;
grant execute on function public.announcement_visible(uuid) to anon,authenticated,service_role;

alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check(kind in ('video','quiz','announcement'));
alter table public.notifications add column details text, add column event_at timestamptz,
 add column location text, add column link_url text;
drop policy notification_publication_visible on public.notifications;
create policy notification_publication_visible on public.notifications for select to anon,authenticated
 using((kind='video' and public.video_visible(item_id)) or
       (kind='quiz' and public.quiz_visible(item_id)) or
       (kind='announcement' and public.announcement_visible(item_id)));

create or replace function private.record_notification() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 insert into public.notifications(id,kind,item_id,title,created_at,details,event_at,location,link_url)
 select new.id,new.kind,new.item_id,new.title,new.created_at,
  a.details,a.event_at,a.location,a.link_url
 from (select 1) x left join public.announcements a
  on new.kind='announcement' and a.id=new.item_id;
 return new;
end $$;

create function private.publish_announcement() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 new.updated_at:=now();
 if new.status='published' and (tg_op='INSERT' or old.status<>'published') then
  new.published_at:=coalesce(new.published_at,now());
 end if;
 return new;
end $$;
create trigger announcement_prepare before insert or update on public.announcements
 for each row execute function private.publish_announcement();
create function private.announcement_changed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then
  delete from private.notification_outbox where kind='announcement' and item_id=old.id;
  return old;
 end if;
 if new.status='published' then
  insert into private.notification_outbox(kind,item_id,title)
   values('announcement',new.id,new.title) on conflict(kind,item_id) do nothing;
  update private.notification_outbox set title=new.title
   where kind='announcement' and item_id=new.id and state='pending';
 end if;
 update public.notifications set title=new.title,details=new.details,event_at=new.event_at,
  location=new.location,link_url=new.link_url
 where kind='announcement' and item_id=new.id;
 return new;
end $$;
create trigger announcement_changed after insert or update or delete on public.announcements
 for each row execute function private.announcement_changed();
revoke all on function private.publish_announcement(),private.announcement_changed(),private.record_notification() from public,anon,authenticated;

create or replace function public.claim_notifications() returns setof private.notification_outbox
language sql security definer set search_path='' as $$
 update private.notification_outbox o set state='dispatching',dispatched_at=now(),
  attempt_count=o.attempt_count+1,last_attempt_at=now()
 where o.id in (
  select n.id from private.notification_outbox n where n.state='pending'
   and ((n.kind='video' and public.video_visible(n.item_id)) or
        (n.kind='quiz' and public.quiz_visible(n.item_id)) or
        (n.kind='announcement' and public.announcement_visible(n.item_id)))
  order by n.created_at for update skip locked limit 5
 ) returning o.*
$$;
create or replace function public.notification_ready(event uuid) returns jsonb
language sql security definer set search_path='' as $$
 select to_jsonb(n) from private.notification_outbox n where n.id=event and n.state='dispatching'
 and ((n.kind='video' and public.video_visible(n.item_id)) or
      (n.kind='quiz' and public.quiz_visible(n.item_id)) or
      (n.kind='announcement' and public.announcement_visible(n.item_id)))
$$;
revoke all on function public.notification_ready(uuid),public.claim_notifications() from public,anon,authenticated;
grant execute on function public.notification_ready(uuid),public.claim_notifications() to service_role;

create or replace function public.mark_notification_read(event uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required' using errcode='42501'; end if;
 if not exists(select 1 from public.notifications n where n.id=event and
  ((n.kind='video' and public.video_visible(n.item_id)) or
   (n.kind='quiz' and public.quiz_visible(n.item_id)) or
   (n.kind='announcement' and public.announcement_visible(n.item_id)))) then
  raise exception 'Notification unavailable' using errcode='42501';
 end if;
 insert into public.notification_reads(notification_id,user_id) values(event,auth.uid()) on conflict do nothing;
end $$;
revoke all on function public.mark_notification_read(uuid) from public,anon;
grant execute on function public.mark_notification_read(uuid) to authenticated;
alter publication supabase_realtime add table public.announcements;
notify pgrst,'reload schema';
commit;
