-- Run after the catalog fixtures with owner c and viewer a.
set role authenticated;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
insert into public.announcements(id,title,details,event_at,location,link_url)
values('44444444-4444-4444-4444-444444444444','Upcoming lesson','Bring your questions','2027-01-02 12:00+00','Online','https://example.com/event');
reset role;
set role anon;
set request.jwt.claim.sub='';
do $$ begin
 if exists(select 1 from public.announcements where id='44444444-4444-4444-4444-444444444444') then raise exception 'Guest saw draft'; end if;
 if exists(select 1 from public.notifications where item_id='44444444-4444-4444-4444-444444444444') then raise exception 'Draft generated public alert'; end if;
 begin insert into public.announcements(title,details) values('Forged','No'); raise exception 'Guest inserted announcement';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
do $$ declare changed int; begin
 if exists(select 1 from public.announcements where id='44444444-4444-4444-4444-444444444444') then raise exception 'Viewer saw draft'; end if;
 if has_schema_privilege('authenticated','private','USAGE') then raise exception 'Viewer can inspect private alert queue'; end if;
 begin insert into public.announcements(title,details) values('Viewer post','Not allowed'); raise exception 'Viewer inserted announcement';
 exception when insufficient_privilege then null; end;
 update public.announcements set title='Viewer edit' where id='44444444-4444-4444-4444-444444444444';
 get diagnostics changed = row_count;
 if changed<>0 then raise exception 'Viewer edited draft'; end if;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
update public.announcements set status='published' where id='44444444-4444-4444-4444-444444444444';
update public.announcements set title='Updated lesson',details='Updated schedule details' where id='44444444-4444-4444-4444-444444444444';
update public.announcements set status='draft' where id='44444444-4444-4444-4444-444444444444';
update public.announcements set status='published' where id='44444444-4444-4444-4444-444444444444';
reset role;
do $$ begin
 if (select count(*) from private.notification_outbox where kind='announcement' and item_id='44444444-4444-4444-4444-444444444444')<>1 then raise exception 'Announcement alert duplicated'; end if;
 if (select details from public.notifications where item_id='44444444-4444-4444-4444-444444444444')<>'Updated schedule details' then raise exception 'Announcement edit not reflected'; end if;
 if (select title from private.notification_outbox where item_id='44444444-4444-4444-4444-444444444444')<>'Updated lesson' then raise exception 'Pending alert title not refreshed'; end if;
end $$;
set role anon;
do $$ begin
 if (select count(*) from public.announcements where id='44444444-4444-4444-4444-444444444444')<>1 then raise exception 'Published announcement hidden'; end if;
 if (select count(*) from public.notifications where kind='announcement' and item_id='44444444-4444-4444-4444-444444444444')<>1 then raise exception 'Published notification hidden'; end if;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
do $$ declare event_id uuid; begin
 select id into event_id from public.notifications where item_id='44444444-4444-4444-4444-444444444444';
 perform public.mark_notification_read(event_id);
 if (select count(*) from public.notification_reads where notification_id=event_id)<>1 then raise exception 'Read receipt missing'; end if;
end $$;
reset role;
update private.notification_outbox set state='dispatching' where kind='announcement' and item_id='44444444-4444-4444-4444-444444444444';
select set_config('test.announcement_event',(select id::text from private.notification_outbox where item_id='44444444-4444-4444-4444-444444444444'),false);
set role service_role;
do $$ declare event_id uuid:=current_setting('test.announcement_event')::uuid; begin
 if public.notification_ready(event_id) is null then raise exception 'Published event not dispatchable'; end if;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
update public.announcements set status='draft' where id='44444444-4444-4444-4444-444444444444';
reset role;
set role service_role;
do $$ declare event_id uuid:=current_setting('test.announcement_event')::uuid; begin
 if public.notification_ready(event_id) is not null then raise exception 'Unpublished event remained dispatchable'; end if;
end $$;
reset role;
set role anon;
do $$ begin
 if exists(select 1 from public.notifications where item_id='44444444-4444-4444-4444-444444444444') then raise exception 'Unpublished announcement visible'; end if;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
delete from public.announcements where id='44444444-4444-4444-4444-444444444444';
reset role;
do $$ begin
 if exists(select 1 from private.notification_outbox where item_id='44444444-4444-4444-4444-444444444444') then raise exception 'Deleted announcement retained alert'; end if;
end $$;
select 'PASS: owner announcements, guest visibility, one alert, receipts and unpublish safety';
