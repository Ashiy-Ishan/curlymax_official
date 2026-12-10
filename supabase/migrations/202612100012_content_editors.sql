-- One owner may grant and revoke multiple content editors. Owner-only
-- notification and YouTube settings remain gated by public.is_owner().
begin;
create table private.editors (
 user_id uuid primary key references auth.users(id) on delete cascade,
 role text not null check(role in ('editor','publisher')),
 scopes text[] not null check(cardinality(scopes)>0 and scopes <@ array['sections','videos','quizzes','announcements','playlists']::text[]),
 added_at timestamptz not null default now()
);
alter table private.editors enable row level security;
revoke all on private.editors from public,anon,authenticated;
create table private.editor_management_password (
 singleton boolean primary key default true check(singleton),
 password_hash text not null
);
alter table private.editor_management_password enable row level security;
revoke all on private.editor_management_password from public,anon,authenticated;

create function public.can_edit_content() returns boolean
language sql stable security definer set search_path='' as $$
 select public.is_owner() or exists(
  select 1 from private.editors e where e.user_id=auth.uid()
 )
$$;
create function public.can_edit_content(scope text) returns boolean
language sql stable security definer set search_path='' as $$
 select public.is_owner() or exists(
  select 1 from private.editors e where e.user_id=auth.uid() and scope=any(e.scopes)
 )
$$;
create function public.can_publish_content(scope text) returns boolean
language sql stable security definer set search_path='' as $$
 select public.is_owner() or exists(
  select 1 from private.editors e where e.user_id=auth.uid() and e.role='publisher' and scope=any(e.scopes)
 )
$$;
create function public.editor_capabilities() returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('role',e.role,'scopes',e.scopes)
 from private.editors e where e.user_id=auth.uid()
$$;
revoke all on function public.can_edit_content(),public.can_edit_content(text),public.can_publish_content(text),public.editor_capabilities() from public;
grant execute on function public.can_edit_content(),public.can_edit_content(text),public.can_publish_content(text) to anon,authenticated;
grant execute on function public.editor_capabilities() to authenticated;

-- Resolve pgcrypto's installed schema without trusting a writable search_path.
create function private.hash_editor_password(value text) returns text
language plpgsql set search_path='' as $$
declare crypto_schema text; result text;
begin
 select n.nspname into crypto_schema from pg_catalog.pg_extension e
 join pg_catalog.pg_namespace n on n.oid=e.extnamespace where e.extname='pgcrypto';
 if crypto_schema is null then raise exception 'pgcrypto is required'; end if;
 execute format('select %I.crypt($1,%I.gen_salt($2,$3))',crypto_schema,crypto_schema)
 into result using value,'bf',12;
 return result;
end $$;
create function private.editor_password_matches(value text,saved_hash text) returns boolean
language plpgsql set search_path='' as $$
declare crypto_schema text; matched boolean;
begin
 select n.nspname into crypto_schema from pg_catalog.pg_extension e
 join pg_catalog.pg_namespace n on n.oid=e.extnamespace where e.extname='pgcrypto';
 if crypto_schema is null then raise exception 'pgcrypto is required'; end if;
 execute format('select %I.crypt($1,$2)=$2',crypto_schema)
 into matched using value,saved_hash;
 return coalesce(matched,false);
end $$;
revoke all on function private.hash_editor_password(text),private.editor_password_matches(text,text) from public,anon,authenticated;

create function public.owner_editor_password_ready() returns boolean
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.is_owner() then raise exception 'Owner only' using errcode='42501'; end if;
 return exists(select 1 from private.editor_management_password);
end $$;
create function public.owner_set_editor_password(new_password text,current_password text default null) returns void
language plpgsql security definer set search_path='' as $$
declare previous_hash text;
begin
 if not public.is_owner() then raise exception 'Owner only' using errcode='42501'; end if;
 if new_password is null or char_length(new_password)<12 or octet_length(new_password)>72 then raise exception 'Use a private password of at least 12 characters and at most 72 UTF-8 bytes'; end if;
 select password_hash into previous_hash from private.editor_management_password where singleton for update;
 if previous_hash is not null and not private.editor_password_matches(current_password,previous_hash) then
  raise exception 'Current management password is incorrect' using errcode='42501';
 end if;
 insert into private.editor_management_password(singleton,password_hash) values(true,private.hash_editor_password(new_password))
 on conflict(singleton) do update set password_hash=excluded.password_hash;
end $$;

create function public.owner_list_editors() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.is_owner() then raise exception 'Owner only' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',e.user_id,'email',u.email,'role',e.role,'scopes',e.scopes,'added_at',e.added_at) order by lower(u.email))
  from private.editors e join auth.users u on u.id=e.user_id),'[]'::jsonb);
end $$;
create function public.owner_save_editor(target_email text,management_password text,assigned_role text,assigned_scopes text[]) returns uuid
language plpgsql security definer set search_path='' as $$
declare target_id uuid; clean_email text:=lower(trim(target_email)); saved_hash text;
begin
 if not public.is_owner() then raise exception 'Owner only' using errcode='42501'; end if;
 select password_hash into saved_hash from private.editor_management_password where singleton;
 if saved_hash is null then raise exception 'Set the editor management password first'; end if;
 if not private.editor_password_matches(management_password,saved_hash) then
  raise exception 'Management password is incorrect' using errcode='42501';
 end if;
 if assigned_role is null or assigned_role not in ('editor','publisher') or assigned_scopes is null or cardinality(assigned_scopes)=0 or
    not assigned_scopes <@ array['sections','videos','quizzes','announcements','playlists']::text[] then
  raise exception 'Choose a role and at least one valid content type';
 end if;
 if clean_email is null or length(clean_email) not between 3 and 254 or clean_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
  raise exception 'Enter a valid editor email';
 end if;
 select id into target_id from auth.users where lower(email)=clean_email and email_confirmed_at is not null;
 if target_id is null then raise exception 'Ask this editor to sign in with Google once, then try again'; end if;
 if exists(select 1 from private.owners where user_id=target_id) then raise exception 'This account is already the owner'; end if;
 insert into private.editors(user_id,role,scopes) values(target_id,assigned_role,assigned_scopes)
 on conflict(user_id) do update set role=excluded.role,scopes=excluded.scopes;
 return target_id;
end $$;
create function public.owner_remove_editor(target uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not public.is_owner() then raise exception 'Owner only' using errcode='42501'; end if;
 delete from private.editors where user_id=target;
end $$;
revoke all on function public.owner_editor_password_ready(),public.owner_set_editor_password(text,text),public.owner_list_editors(),public.owner_save_editor(text,text,text,text[]),public.owner_remove_editor(uuid) from public,anon;
grant execute on function public.owner_editor_password_ready(),public.owner_set_editor_password(text,text),public.owner_list_editors(),public.owner_save_editor(text,text,text,text[]),public.owner_remove_editor(uuid) to authenticated;

-- Editors may read drafts and manage content; channel configuration stays owner-only.
alter policy channel_read on public.channels using(active or public.can_edit_content());
alter policy section_read on public.sections using(public.can_edit_content('sections') or public.can_edit_content('videos') or public.can_edit_content('playlists') or (active and exists(select 1 from public.channels c where c.id=channel_id and c.active)));
alter policy video_read on public.videos using(public.video_visible(id) or public.can_edit_content('videos') or public.can_edit_content('quizzes') or public.can_edit_content('playlists'));
alter policy quiz_read on public.quizzes using(public.quiz_visible(id) or public.can_edit_content('quizzes'));
alter policy question_read on public.questions using(public.quiz_visible(quiz_id) or public.can_edit_content('quizzes'));
alter policy visible_playlists on public.playlists using(public.can_edit_content('playlists') or (active and exists(select 1 from public.channels c where c.id=channel_id and c.active)));
alter policy visible_playlist_videos on public.playlist_videos using(public.can_edit_content('playlists') or (public.video_visible(video_id) and exists(select 1 from public.playlists p where p.id=playlist_id and p.active)));
alter policy announcements_read on public.announcements using(status='published' or public.can_edit_content('announcements'));

alter policy section_owner on public.sections using(public.can_edit_content('sections')) with check(public.can_edit_content('sections'));
alter policy video_owner on public.videos using(public.can_edit_content('videos')) with check(public.can_edit_content('videos'));
alter policy quiz_owner on public.quizzes using(public.can_edit_content('quizzes')) with check(public.can_edit_content('quizzes'));
alter policy question_owner on public.questions using(public.can_edit_content('quizzes')) with check(public.can_edit_content('quizzes'));
alter policy owner_playlists on public.playlists using(public.can_edit_content('playlists')) with check(public.can_edit_content('playlists'));
alter policy owner_playlist_videos on public.playlist_videos using(public.can_edit_content('playlists')) with check(public.can_edit_content('playlists'));
alter policy announcements_owner on public.announcements using(public.can_edit_content('announcements')) with check(public.can_edit_content('announcements'));

-- Existing quiz RPC names stay stable for Studio callers.
create or replace function public.set_answer_key(question uuid, answer_index int)
returns void language plpgsql security definer set search_path='' as $$
declare target_quiz uuid;
begin
 if not public.can_edit_content('quizzes') then raise exception 'Quiz editor or owner only' using errcode='42501'; end if;
 select quiz_id into target_quiz from public.questions where id=question;
 perform 1 from public.quizzes where id=target_quiz and status='draft' for update;
 if not found then raise exception 'Quiz missing or published'; end if;
 if answer_index is null or not exists (
  select 1 from public.questions where id=question and quiz_id=target_quiz
  and answer_index>=0 and answer_index<jsonb_array_length(options)
 ) then raise exception 'Invalid question or answer index'; end if;
 insert into private.answer_keys(question_id,correct_index) values(question,answer_index)
 on conflict(question_id) do update set correct_index=excluded.correct_index;
end $$;

create or replace function public.owner_quiz_questions(target uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if not public.can_edit_content('quizzes') then raise exception 'Quiz editor or owner only' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'prompt',q.prompt,'options',q.options,'correct_index',k.correct_index,'explanation',k.explanation) order by q.position)
 from public.questions q left join private.answer_keys k on k.question_id=q.id where q.quiz_id=target),'[]'::jsonb);
end $$;

create or replace function public.owner_save_questions(target uuid, items jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare item jsonb; question_id uuid; idx int:=0; choices jsonb; answer int;
begin
 if not public.can_edit_content('quizzes') then raise exception 'Quiz editor or owner only' using errcode='42501'; end if;
 perform 1 from public.quizzes where id=target and status='draft' for update;
 if not found then raise exception 'Quiz missing or published. Unpublish before editing.'; end if;
 if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)>100 then raise exception 'Use an array of at most 100 questions'; end if;
 delete from public.questions where quiz_id=target;
 for item in select value from jsonb_array_elements(items) loop
  choices:=item->'options';
  if jsonb_typeof(choices) is distinct from 'array' then raise exception 'Options must be an array'; end if;
  if coalesce(item->>'correct_index','') !~ '^[0-5]$' then raise exception 'Choose a valid answer'; end if;
  answer:=(item->>'correct_index')::int;
  if answer>=jsonb_array_length(choices) then raise exception 'Answer outside options'; end if;
  insert into public.questions(quiz_id,prompt,options,position) values(target,item->>'prompt',choices,idx) returning id into question_id;
  insert into private.answer_keys(question_id,correct_index,explanation) values(question_id,answer,coalesce(item->>'explanation',''));
  idx:=idx+1;
 end loop;
end $$;

create or replace function public.owner_create_quiz(video_id uuid,title text,question jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare quiz_id uuid; clean_title text:=trim(title); prompt text; choices jsonb; feedback text;
begin
 if not public.can_edit_content('quizzes') then raise exception 'Quiz editor or owner only' using errcode='42501'; end if;
 if clean_title is null or length(clean_title)=0 or length(clean_title)>500 then raise exception 'Enter a quiz title of 1 to 500 characters'; end if;
 if jsonb_typeof(question) is distinct from 'object' then raise exception 'Provide a question'; end if;
 if question->'prompt' is not null and question->'prompt'<>'null'::jsonb and jsonb_typeof(question->'prompt')<>'string' then raise exception 'Question prompt must be text'; end if;
 if question->'explanation' is not null and question->'explanation'<>'null'::jsonb and jsonb_typeof(question->'explanation')<>'string' then raise exception 'Explanation must be text'; end if;
 prompt:=coalesce(nullif(trim(question->>'prompt'),''),clean_title);
 feedback:=coalesce(trim(question->>'explanation'),'');
 choices:=question->'options';
 if jsonb_typeof(choices) is distinct from 'array' then raise exception 'Provide two to four answer options'; end if;
 if jsonb_array_length(choices) not between 2 and 4 or exists(select 1 from jsonb_array_elements(choices) x where jsonb_typeof(x)<>'string' or length(trim(x #>> '{}'))=0) then raise exception 'Provide two to four nonempty text options'; end if;
 select jsonb_agg(trim(x.value #>> '{}') order by x.ordinality) into choices from jsonb_array_elements(choices) with ordinality x(value,ordinality);
 if coalesce(question->>'correct_index','') !~ '^[0-3]$' or (question->>'correct_index')::int>=jsonb_array_length(choices) then raise exception 'Choose a valid correct answer'; end if;
 insert into public.quizzes(video_id,title,status) values(video_id,clean_title,'draft') returning id into quiz_id;
 perform public.owner_save_questions(quiz_id,jsonb_build_array(jsonb_build_object('prompt',prompt,'options',choices,'correct_index',(question->>'correct_index')::int,'explanation',feedback)));
 return quiz_id;
end $$;

create or replace function public.owner_import_quiz(video_id uuid, title text, items jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare quiz_id uuid; item jsonb; choices jsonb; clean_title text:=trim(title);
begin
 if not public.can_edit_content('quizzes') then raise exception 'Quiz editor or owner only' using errcode='42501'; end if;
 if clean_title is null or length(clean_title) not between 1 and 500 then raise exception 'Quiz title must contain 1 to 500 characters'; end if;
 if items is null or octet_length(items::text)>1048576 then raise exception 'Quiz JSON is too large'; end if;
 if jsonb_typeof(items) is distinct from 'array' then raise exception 'Questions must be an array'; end if;
 if jsonb_array_length(items) not between 1 and 100 then raise exception 'Provide 1 to 100 questions'; end if;
 perform 1 from public.videos v where v.id=video_id;
 if not found then raise exception 'Video not found'; end if;
 for item in select value from jsonb_array_elements(items) loop
  if jsonb_typeof(item) is distinct from 'object' then raise exception 'Each question must be an object'; end if;
  if exists(select 1 from jsonb_object_keys(item) k where k not in ('prompt','options','correct_index','explanation')) then raise exception 'Unsupported question field'; end if;
  if jsonb_typeof(item->'prompt') is distinct from 'string' or length(trim(item->>'prompt')) not between 1 and 5000 then raise exception 'Question prompt must contain 1 to 5000 characters'; end if;
  choices:=item->'options';
  if jsonb_typeof(choices) is distinct from 'array' then raise exception 'Options must be an array'; end if;
  if jsonb_array_length(choices) not between 2 and 4 then raise exception 'Provide 2 to 4 options'; end if;
  if exists(select 1 from jsonb_array_elements(choices) o where jsonb_typeof(o)<>'string' or length(trim(o #>> '{}')) not between 1 and 1000) then raise exception 'Options must contain 1 to 1000 characters'; end if;
  if jsonb_typeof(item->'correct_index') is distinct from 'number' or coalesce(item->>'correct_index','') !~ '^[0-3]$' then raise exception 'Provide a zero-based integer answer index'; end if;
  if (item->>'correct_index')::int>=jsonb_array_length(choices) then raise exception 'Answer index outside options'; end if;
  if item ? 'explanation' and (jsonb_typeof(item->'explanation') is distinct from 'string' or length(item->>'explanation')>5000) then raise exception 'Explanation must be text up to 5000 characters'; end if;
 end loop;
 insert into public.quizzes(video_id,title,status) values(video_id,clean_title,'draft') returning id into quiz_id;
 perform public.owner_save_questions(quiz_id,items);
 return quiz_id;
end $$;

-- Draft editors cannot change already visible content or publish new content.
create or replace function private.publish_item() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is not null and public.can_edit_content(tg_table_name) and
    not public.can_publish_content(tg_table_name) and
    (new.status='published' or (tg_op='UPDATE' and old.status='published')) then
  raise exception 'Publisher permission required' using errcode='42501';
 end if;
 if new.status='published' and (tg_op='INSERT' or old.status<>'published') then
  if tg_table_name='quizzes' then
   if not public.video_visible(new.video_id) then raise exception 'Publish the video first'; end if;
   if not exists(select 1 from public.questions where quiz_id=new.id) or exists(select 1 from public.questions q left join private.answer_keys k on k.question_id=q.id where q.quiz_id=new.id and (k.question_id is null or k.correct_index>=jsonb_array_length(q.options))) then raise exception 'Every quiz needs questions and valid answer keys'; end if;
  end if;
  new.published_at:=coalesce(new.published_at,now());
  insert into private.notification_outbox(kind,item_id,title) values(case when tg_table_name='videos' then 'video' else 'quiz' end,new.id,new.title) on conflict do nothing;
 end if;
 return new;
end $$;
create or replace function private.publish_announcement() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is not null and public.can_edit_content('announcements') and
    not public.can_publish_content('announcements') and
    (new.status='published' or (tg_op='UPDATE' and old.status='published')) then
  raise exception 'Publisher permission required' using errcode='42501';
 end if;
 new.updated_at:=now();
 if new.status='published' and (tg_op='INSERT' or old.status<>'published') then
  new.published_at:=coalesce(new.published_at,now());
 end if;
 return new;
end $$;
create function private.guard_editor_visibility() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='playlists' and auth.uid() is not null and not public.is_owner() then
  if tg_op='INSERT' and new.sync_managed then
   raise exception 'Only the owner can enable YouTube playlist management' using errcode='42501';
  elsif tg_op='UPDATE' and new.sync_managed is distinct from old.sync_managed then
   raise exception 'Only the owner can change YouTube playlist management' using errcode='42501';
  end if;
 end if;
 if auth.uid() is not null and public.can_edit_content(tg_table_name) and
    not public.can_publish_content(tg_table_name) and
    (new.active or (tg_op='UPDATE' and old.active)) then
  raise exception 'Publisher permission required' using errcode='42501';
 end if;
 return new;
end $$;
create trigger section_editor_visibility before insert or update on public.sections
 for each row execute function private.guard_editor_visibility();
create trigger playlist_editor_visibility before insert or update on public.playlists
 for each row execute function private.guard_editor_visibility();
create function private.guard_editor_delete() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is not null and public.can_edit_content(tg_table_name) and
    not public.can_publish_content(tg_table_name) and
    (to_jsonb(old)->>'status'='published' or to_jsonb(old)->>'active'='true') then
  raise exception 'Publisher permission required' using errcode='42501';
 end if;
 return old;
end $$;
create trigger video_editor_delete before delete on public.videos for each row execute function private.guard_editor_delete();
create trigger quiz_editor_delete before delete on public.quizzes for each row execute function private.guard_editor_delete();
create trigger announcement_editor_delete before delete on public.announcements for each row execute function private.guard_editor_delete();
create trigger section_editor_delete before delete on public.sections for each row execute function private.guard_editor_delete();
create trigger playlist_editor_delete before delete on public.playlists for each row execute function private.guard_editor_delete();
create function private.guard_editor_playlist_members() returns trigger
language plpgsql security definer set search_path='' as $$
declare target_id uuid;
begin
 target_id:=case when tg_op='DELETE' then old.playlist_id else new.playlist_id end;
 if auth.uid() is not null and public.can_edit_content('playlists') and
    not public.can_publish_content('playlists') and
    (exists(select 1 from public.playlists where id=target_id and active) or
     (tg_op='UPDATE' and exists(select 1 from public.playlists where id=old.playlist_id and active))) then
  raise exception 'Publisher permission required' using errcode='42501';
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
create trigger playlist_member_editor_guard before insert or update or delete on public.playlist_videos
 for each row execute function private.guard_editor_playlist_members();
revoke all on function private.guard_editor_visibility(),private.guard_editor_delete(),private.guard_editor_playlist_members() from public,anon,authenticated;
notify pgrst,'reload schema';
commit;
