-- Owner c, viewer a, and a new confirmed editor f from the catalog fixtures.
insert into auth.users(id,email,email_confirmed_at) values
 ('ffffffff-ffff-ffff-ffff-ffffffffffff','editor@example.test',now());
insert into public.announcements(id,title,details,status) values
 ('91000000-0000-0000-0000-000000000004','Hidden owner draft','Owner only','draft');
set role authenticated;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
select public.owner_set_editor_password('synthetic-local-password-only');
reset role;
do $$ begin
 if (select password_hash from private.editor_management_password)='synthetic-local-password-only' then raise exception 'Management password stored as plain text'; end if;
end $$;
set role authenticated;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
do $$ begin
 if not public.owner_editor_password_ready() then raise exception 'Owner password not configured'; end if;
 begin perform public.owner_save_editor('editor@example.test','wrong-password','publisher',array['videos']);
  raise exception 'Incorrect password accepted';
 exception when insufficient_privilege then null; end;
 begin perform public.owner_save_editor('editor@example.test','synthetic-local-password-only','publisher',array['channels']);
  raise exception 'Invalid scope accepted';
 exception when raise_exception then if sqlerrm='Invalid scope accepted' then raise; end if; end;
end $$;
select public.owner_save_editor('editor@example.test','synthetic-local-password-only','editor',array['videos','quizzes']);
do $$ begin
 if jsonb_array_length(public.owner_list_editors())<>1 then raise exception 'Owner cannot list editors'; end if;
end $$;
set request.jwt.claim.sub='ffffffff-ffff-ffff-ffff-ffffffffffff';
do $$ begin
 if public.is_owner() or not public.can_edit_content('videos') or public.can_edit_content('announcements') or
    public.can_publish_content('videos') then raise exception 'Draft editor permissions incorrect'; end if;
 if exists(select 1 from public.announcements where id='91000000-0000-0000-0000-000000000004') then raise exception 'Unscoped editor read announcement draft'; end if;
 if has_schema_privilege('authenticated','private','USAGE') then raise exception 'Editor can inspect private schema'; end if;
 begin perform public.owner_list_editors(); raise exception 'Editor listed staff';
 exception when insufficient_privilege then null; end;
 begin perform public.owner_youtube_settings(); raise exception 'Editor read YouTube settings';
 exception when insufficient_privilege then null; end;
 begin perform public.owner_notification_status(); raise exception 'Editor read notification queue';
 exception when insufficient_privilege then null; end;
 begin insert into public.channels(name,handle) values('Forbidden','@forbidden'); raise exception 'Editor added channel';
 exception when insufficient_privilege then null; end;
 begin insert into public.announcements(title,details) values('Forbidden','No scope'); raise exception 'Editor added announcement';
 exception when insufficient_privilege then null; end;
end $$;
insert into public.videos(id,channel_id,section_id,title,youtube_url,status) values
 ('99999999-9999-9999-9999-999999999999','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','Editor draft','https://youtu.be/fq4N0hgOWzU','draft');
select public.owner_create_quiz('99999999-9999-9999-9999-999999999999','Editor quiz',
 '{"options":["A","B"],"correct_index":0}'::jsonb);
do $$ begin
 begin update public.videos set status='published' where id='99999999-9999-9999-9999-999999999999';
  raise exception 'Draft editor published video';
 exception when insufficient_privilege then null; end;
 begin update public.videos set title='Changed published video' where id='11111111-1111-1111-1111-111111111111';
  raise exception 'Draft editor edited published video';
 exception when insufficient_privilege then null; end;
 begin delete from public.videos where id='11111111-1111-1111-1111-111111111111';
  raise exception 'Draft editor deleted published video';
 exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
select public.owner_save_editor('editor@example.test','synthetic-local-password-only','editor',array['sections','videos','quizzes','announcements','playlists']);
insert into public.playlists(id,channel_id,youtube_playlist_id,title,active) values
 ('91000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001','PLTESTEDIT02','Visible playlist',true);
insert into public.playlist_videos(playlist_id,video_id,position) values
 ('91000000-0000-0000-0000-000000000005','11111111-1111-1111-1111-111111111111',0);
set request.jwt.claim.sub='ffffffff-ffff-ffff-ffff-ffffffffffff';
insert into public.sections(id,channel_id,name,active) values
 ('91000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','Editor section',false);
insert into public.playlists(id,channel_id,youtube_playlist_id,title,active) values
 ('91000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','PLTESTEDIT01','Editor playlist',false);
insert into public.announcements(id,title,details,status) values
 ('91000000-0000-0000-0000-000000000003','Editor event','Draft details','draft');
do $$ begin
 begin update public.sections set active=true where id='91000000-0000-0000-0000-000000000001';
  raise exception 'Draft editor activated section';
 exception when insufficient_privilege then null; end;
 begin update public.playlists set active=true where id='91000000-0000-0000-0000-000000000002';
  raise exception 'Draft editor activated playlist';
 exception when insufficient_privilege then null; end;
 begin update public.playlists set sync_managed=true where id='91000000-0000-0000-0000-000000000002';
  raise exception 'Editor changed YouTube management';
 exception when insufficient_privilege then null; end;
 begin update public.playlist_videos set playlist_id='91000000-0000-0000-0000-000000000002'
  where playlist_id='91000000-0000-0000-0000-000000000005';
  raise exception 'Draft editor moved a visible playlist item';
 exception when insufficient_privilege then null; end;
 begin update public.announcements set status='published' where id='91000000-0000-0000-0000-000000000003';
  raise exception 'Draft editor published announcement';
 exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
select public.owner_save_editor('editor@example.test','synthetic-local-password-only','publisher',array['videos','quizzes']);
set request.jwt.claim.sub='ffffffff-ffff-ffff-ffff-ffffffffffff';
do $$ begin
 if not public.can_publish_content('videos') or public.can_publish_content('announcements') then raise exception 'Publisher scope incorrect'; end if;
end $$;
update public.videos set status='published' where id='99999999-9999-9999-9999-999999999999';
set request.jwt.claim.sub='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
do $$ declare changed int; begin
 if not exists(select 1 from public.videos where id='99999999-9999-9999-9999-999999999999') then raise exception 'Viewer cannot see published editor video'; end if;
 update public.videos set title='Viewer edit' where id='99999999-9999-9999-9999-999999999999';
 get diagnostics changed = row_count;
 if changed<>0 then raise exception 'Viewer edited content'; end if;
 begin perform public.owner_save_editor('editor@example.test','synthetic-local-password-only','publisher',array['videos']);
  raise exception 'Viewer changed editor role';
 exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub='cccccccc-cccc-cccc-cccc-cccccccccccc';
select public.owner_remove_editor('ffffffff-ffff-ffff-ffff-ffffffffffff');
set request.jwt.claim.sub='ffffffff-ffff-ffff-ffff-ffffffffffff';
do $$ declare changed int; begin
 if public.can_edit_content() then raise exception 'Removed editor still authorized'; end if;
 update public.videos set title='Removed edit' where id='99999999-9999-9999-9999-999999999999';
 get diagnostics changed = row_count;
 if changed<>0 then raise exception 'Removed editor edited content'; end if;
end $$;
reset role;
select 'PASS: hashed management password, scoped draft and publisher roles, revocation and owner-only settings';
