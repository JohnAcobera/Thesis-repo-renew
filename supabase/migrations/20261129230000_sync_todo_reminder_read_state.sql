create table if not exists public.todo_reminder_states (
  user_id bigint not null references public.users(id) on delete cascade,
  notification_id text not null
    check (length(notification_id) between 1 and 200),
  first_seen_at timestamptz,
  read_at timestamptz,
  primary key (user_id, notification_id)
);

alter table public.todo_reminder_states enable row level security;
revoke all on table public.todo_reminder_states from anon, authenticated;

create or replace function public.get_my_todo_reminder_state(
  p_session_token text,
  p_notification_id text
) returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  verified_user_id bigint;
  reminder_state public.todo_reminder_states%rowtype;
begin
  select u.id into verified_user_id
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.is_active
    and u.role in ('student', 'instructor')
  limit 1;

  if verified_user_id is null then
    raise exception 'Invalid or expired session';
  end if;
  if p_notification_id is null
     or length(p_notification_id) not between 1 and 200 then
    raise exception 'To-do reminder ID is invalid';
  end if;

  select * into reminder_state
  from public.todo_reminder_states
  where user_id = verified_user_id
    and notification_id = p_notification_id;

  return jsonb_build_object(
    'is_read', reminder_state.read_at is not null,
    'first_seen_at', reminder_state.first_seen_at
  );
end;
$$;

create or replace function public.mark_my_todo_reminder_read(
  p_session_token text,
  p_notification_id text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  verified_user_id bigint;
begin
  select u.id into verified_user_id
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.is_active
    and u.role in ('student', 'instructor')
  limit 1;

  if verified_user_id is null then
    raise exception 'Invalid or expired session';
  end if;
  if p_notification_id is null
     or length(p_notification_id) not between 1 and 200 then
    raise exception 'To-do reminder ID is invalid';
  end if;

  insert into public.todo_reminder_states (user_id, notification_id, read_at)
  values (verified_user_id, p_notification_id, now())
  on conflict (user_id, notification_id) do update
  set read_at = coalesce(
    public.todo_reminder_states.read_at,
    excluded.read_at
  );
end;
$$;

create or replace function public.record_my_todo_reminder_seen(
  p_session_token text,
  p_notification_id text,
  p_seen_at timestamptz
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  verified_user_id bigint;
begin
  select u.id into verified_user_id
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.is_active
    and u.role in ('student', 'instructor')
  limit 1;

  if verified_user_id is null then
    raise exception 'Invalid or expired session';
  end if;
  if p_notification_id is null
     or length(p_notification_id) not between 1 and 200
     or p_seen_at is null then
    raise exception 'To-do reminder state is invalid';
  end if;

  insert into public.todo_reminder_states (
    user_id,
    notification_id,
    first_seen_at
  ) values (
    verified_user_id,
    p_notification_id,
    p_seen_at
  )
  on conflict (user_id, notification_id) do update
  set first_seen_at = coalesce(
    public.todo_reminder_states.first_seen_at,
    excluded.first_seen_at
  );
end;
$$;

revoke all on function public.get_my_todo_reminder_state(text, text)
  from public;
revoke all on function public.mark_my_todo_reminder_read(text, text)
  from public;
revoke all on function public.record_my_todo_reminder_seen(
  text, text, timestamptz
) from public;

grant execute on function public.get_my_todo_reminder_state(text, text)
  to anon, authenticated;
grant execute on function public.mark_my_todo_reminder_read(text, text)
  to anon, authenticated;
grant execute on function public.record_my_todo_reminder_seen(
  text, text, timestamptz
) to anon, authenticated;

create or replace function public.broadcast_todo_reminder_state_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform realtime.send(
    '{}'::jsonb,
    'student_notifications_changed',
    'student-notifications',
    false
  );
  perform realtime.send(
    '{}'::jsonb,
    'instructor_notifications_changed',
    'instructor-notifications',
    false
  );
  return null;
end;
$$;

revoke all on function public.broadcast_todo_reminder_state_change()
  from public;

drop trigger if exists todo_reminder_state_broadcast
  on public.todo_reminder_states;
create trigger todo_reminder_state_broadcast
  after insert or update or delete on public.todo_reminder_states
  for each statement execute function
    public.broadcast_todo_reminder_state_change();

notify pgrst, 'reload schema';
