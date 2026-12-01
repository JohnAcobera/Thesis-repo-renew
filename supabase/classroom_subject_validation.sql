-- Run after classroom_subjects.sql and classrooms.sql.
-- Adds canonical subject codes to classrooms and an RPC the extraction
-- function uses to check whether a student is enrolled in a subject.

alter table public.classrooms
  add column if not exists subject_code text
    references public.classroom_subjects(subject_code);

create index if not exists classrooms_subject_code_idx
  on public.classrooms (subject_code);

-- Backfill legacy classrooms whose free-text subject exactly matches a
-- canonical title. Unmatched ones stay null until an instructor recreates
-- or edits the classroom.
update public.classrooms c
set subject_code = subject.subject_code
from public.classroom_subjects subject
where c.subject_code is null
  and lower(trim(c.subject)) = lower(trim(subject.subject_title));

-- Replace the free-text classroom creation function. The instructor now
-- picks a subject_title from classroom_subjects; the name and subject shown
-- in the UI are derived from the selected canonical subject code.
drop function if exists public.create_instructor_classroom(text, text, text, text);

create or replace function public.create_instructor_classroom(
  p_session_token text,
  p_subject_code text,
  p_icon_key text
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  verified_user_id bigint;
  created_classroom public.classrooms%rowtype;
  classroom_code text;
  selected_subject public.classroom_subjects%rowtype;
begin
  select u.id into verified_user_id
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.role = 'instructor';

  if verified_user_id is null then
    if exists (
      select 1
      from public.user_sessions s
      join public.users u on u.id = s.user_id
      where s.session_token = p_session_token and s.expires_at > now()
    ) then
      raise exception 'Only instructors can manage classrooms';
    end if;
    raise exception 'Invalid or expired session';
  end if;

  if length(trim(coalesce(p_subject_code, ''))) = 0 then
    raise exception 'Subject is required';
  end if;

  select * into selected_subject
  from public.classroom_subjects
  where upper(trim(subject_code)) = upper(trim(p_subject_code));

  if selected_subject.subject_code is null then
    raise exception 'Subject not found';
  end if;

  if p_icon_key is null or p_icon_key not in (
    'book',
    'science',
    'computer',
    'calculate',
    'palette',
    'language',
    'history',
    'music'
  ) then
    raise exception 'Invalid classroom icon';
  end if;

  loop
    classroom_code := upper(encode(gen_random_bytes(6), 'hex'));

    exit when not exists (
      select 1 from public.classrooms c where c.code = classroom_code
    );
  end loop;

  insert into public.classrooms (
    instructor_id, name, subject, subject_code, code, icon_key
  ) values (
    verified_user_id,
    selected_subject.subject_title,
    selected_subject.subject_title,
    selected_subject.subject_code,
    classroom_code,
    p_icon_key
  )
  returning * into created_classroom;

  return jsonb_build_object(
    'id', created_classroom.id,
    'name', created_classroom.name,
    'subject', created_classroom.subject,
    'subject_code', created_classroom.subject_code,
    'code', created_classroom.code,
    'icon_key', created_classroom.icon_key,
    'created_at', created_classroom.created_at,
    'student_count', 0,
    'activity_count', 0
  );
end;
$$;

-- Include subject_code in the student's joined-classroom list.
create or replace function public.list_student_classrooms(
  p_session_token text
) returns jsonb
language plpgsql
stable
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
    and u.role = 'student';

  if verified_user_id is null then
    if exists (
      select 1
      from public.user_sessions s
      join public.users u on u.id = s.user_id
      where s.session_token = p_session_token and s.expires_at > now()
    ) then
      raise exception 'Only students can view joined classrooms';
    end if;
    raise exception 'Invalid or expired session';
  end if;

  return coalesce(
    (
      select jsonb_agg(
        jsonb_build_object(
          'id', c.id,
          'name', c.name,
          'subject', c.subject,
          'subject_code', c.subject_code,
          'code', c.code,
          'icon_key', c.icon_key,
          'created_at', c.created_at,
          'student_count', (
            select count(*)
            from public.classroom_students all_students
            where all_students.classroom_id = c.id
          ),
          'activity_count', 0
        )
        order by cs.joined_at desc
      )
      from public.classroom_students cs
      join public.classrooms c on c.id = cs.classroom_id
      where cs.student_id = verified_user_id
    ),
    '[]'::jsonb
  );
end;
$$;

-- Used by extract-source-text to verify enrollment in the subject code
-- found inside an uploaded PDF/DOCX.
create or replace function public.get_student_subject_codes(
  p_session_token text
) returns jsonb
language plpgsql
stable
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
    and u.role = 'student';

  if verified_user_id is null then
    raise exception 'Invalid or expired session';
  end if;

  return coalesce(
    (
      select jsonb_agg(
        jsonb_build_object(
          'subject_code', subject.subject_code,
          'subject_title', subject.subject_title
        )
        order by subject.subject_code
      )
      from public.classroom_students membership
      join public.classrooms classroom
        on classroom.id = membership.classroom_id
      join public.classroom_subjects subject
        on subject.subject_code = classroom.subject_code
      where membership.student_id = verified_user_id
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.create_instructor_classroom(text, text, text)
  from public;
grant execute on function public.create_instructor_classroom(text, text, text)
  to anon, authenticated;

revoke all on function public.list_student_classrooms(text) from public;
grant execute on function public.list_student_classrooms(text)
  to anon, authenticated;

revoke all on function public.get_student_subject_codes(text) from public;
grant execute on function public.get_student_subject_codes(text)
  to anon, authenticated;

notify pgrst, 'reload schema';
