-- Run after custom_auth.sql, quiz_attempts.sql and instructor_reports.sql.
--
-- Stores one feedback snapshot per student per ISO week. The metrics in the
-- snapshot are the SAME rolling 28-day values the student sees on their
-- dashboard, not a seven-day-only slice. The weekly window is used only for
-- generation cadence, trend context and "what changed this week" notes.

create table if not exists public.student_weekly_stats (
  id uuid primary key default gen_random_uuid(),
  user_id bigint not null references public.users(id) on delete cascade,
  week_start date not null,
  week_end date not null,
  metrics jsonb not null default '{}'::jsonb,
  week_context jsonb not null default '{}'::jsonb,
  deltas jsonb not null default '{}'::jsonb,
  feedback jsonb,
  feedback_model text,
  generated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint student_weekly_stats_user_week_key unique (user_id, week_start),
  constraint student_weekly_stats_week_order_check check (week_end >= week_start)
);

create index if not exists student_weekly_stats_user_week_idx
  on public.student_weekly_stats (user_id, week_start desc);

alter table public.student_weekly_stats enable row level security;
revoke all on table public.student_weekly_stats from anon, authenticated;

-- The earlier two-argument version is replaced by the three-argument one
-- below; drop it so PostgREST only exposes the current signature.
drop function if exists public.get_student_weekly_metrics(text, date);

-- ---------------------------------------------------------------------------
-- Rolling 28-day metrics for one student. Mirrors quiz_service.dart:
--   accuracy     = all attempts in the window
--   consistency  = active days / eligible days
--   focus        = first attempt per quiz in the window
--   retention    = two most recent attempts in the window, or the two most
--                  recent on record when the window has fewer than two
--   improvement  = same window/fallback rule as retention
-- ---------------------------------------------------------------------------
create or replace function public.get_student_weekly_metrics(
  p_session_token text,
  p_week_start date default null,
  p_since timestamptz default null
) returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user_id bigint;
  v_created_at timestamptz;
  v_week_start date;
  v_week_end date;
  v_window_start date;
  v_eligible_days integer;
begin
  select u.id, u.created_at into v_user_id, v_created_at
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.role = 'student'
  limit 1;

  if v_user_id is null then
    raise exception 'Invalid or expired session';
  end if;

  v_week_start := coalesce(
    p_week_start,
    date_trunc('week', (now() at time zone 'UTC'))::date
  );
  v_week_end := v_week_start + 6;
  v_window_start := greatest(v_created_at::date, current_date - 27);
  v_eligible_days := current_date - v_window_start + 1;

  if v_created_at::date > current_date then
    v_eligible_days := 0;
  end if;

  return (
    with ranked_attempts as (
      select
        a.id,
        a.quiz_id,
        a.score,
        a.total_questions,
        a.created_at,
        row_number() over (
          partition by a.quiz_id
          order by a.created_at desc, a.id desc
        ) as latest_rank,
        row_number() over (
          partition by a.quiz_id
          order by a.created_at, a.id
        ) as first_rank,
        100.0 * a.score / nullif(a.total_questions, 0) as percentage,
        lag(100.0 * a.score / nullif(a.total_questions, 0)) over (
          partition by a.quiz_id
          order by a.created_at, a.id
        ) as previous_percentage
      from public.student_generated_quizzes quiz
      join public.quiz_attempts a on a.quiz_id = quiz.id
      where quiz.user_id = v_user_id
        and a.created_at::date <= current_date
    ),
    window_attempts as (
      select
        ranked.*,
        row_number() over (
          partition by quiz_id
          order by created_at desc, id desc
        ) as window_latest_rank,
        row_number() over (
          partition by quiz_id
          order by created_at, id
        ) as window_first_rank,
        lag(percentage) over (
          partition by quiz_id
          order by created_at, id
        ) as window_previous_percentage
      from ranked_attempts ranked
      where ranked.created_at::date >= v_window_start
    ),
    window_counts as (
      select quiz_id, count(*)::integer as attempts_in_window
      from window_attempts
      group by quiz_id
    ),
    retention_by_quiz as (
      select
        wa.quiz_id,
        avg(wa.percentage) as percentage,
        max(wa.created_at) as latest_created_at
      from window_attempts wa
      join window_counts counts on counts.quiz_id = wa.quiz_id
      where counts.attempts_in_window >= 2 and wa.window_latest_rank <= 2
      group by wa.quiz_id
      union all
      select
        ranked.quiz_id,
        avg(ranked.percentage) as percentage,
        max(ranked.created_at) as latest_created_at
      from ranked_attempts ranked
      left join window_counts counts on counts.quiz_id = ranked.quiz_id
      where coalesce(counts.attempts_in_window, 0) < 2
        and ranked.latest_rank <= 2
      group by ranked.quiz_id
      having count(*) >= 2
    ),
    improvement_by_quiz as (
      select
        wa.quiz_id,
        avg(wa.percentage - wa.window_previous_percentage) as percentage,
        max(wa.created_at) as latest_created_at
      from window_attempts wa
      join window_counts counts on counts.quiz_id = wa.quiz_id
      where counts.attempts_in_window >= 2
        and wa.window_previous_percentage is not null
      group by wa.quiz_id
      union all
      select
        ranked.quiz_id,
        avg(ranked.percentage - ranked.previous_percentage) as percentage,
        max(ranked.created_at) as latest_created_at
      from ranked_attempts ranked
      left join window_counts counts on counts.quiz_id = ranked.quiz_id
      where coalesce(counts.attempts_in_window, 0) < 2
        and ranked.previous_percentage is not null
      group by ranked.quiz_id
    ),
    focus_by_quiz as (
      select score, total_questions, percentage, created_at
      from window_attempts
      where window_first_rank = 1
    ),
    week_attempts as (
      select *
      from window_attempts
      where created_at::date between v_week_start
        and least(v_week_end, current_date)
    ),
    -- Activity since the previous generation. Used by the edge function to
    -- skip an AI call on days where the student did not practice.
    since_last_check as (
      select
        count(*)::integer as attempts,
        count(distinct created_at::date)::integer as active_days
      from window_attempts
      where p_since is null or created_at > p_since
    ),
    lifetime as (
      select
        count(*)::integer as attempt_count,
        avg(100.0 * score / nullif(total_questions, 0)) as average_percentage
      from public.quiz_attempts
      where user_id = v_user_id
    )
    select jsonb_build_object(
      'week_start', v_week_start,
      'week_end', v_week_end,
      'account_created_at', v_created_at,
      'metrics', jsonb_build_object(
        'accuracy', (
          select 100.0 * sum(score) / nullif(sum(total_questions), 0)
          from window_attempts
        ),
        'retention', (select avg(percentage) from retention_by_quiz),
        'improvement', (select avg(percentage) from improvement_by_quiz),
        'consistency', case
          when v_eligible_days <= 0 then null
          else 100.0 * (
            select count(distinct created_at::date) from window_attempts
          ) / v_eligible_days
        end,
        'focus', (
          select 100.0 * sum(score) / nullif(sum(total_questions), 0)
          from focus_by_quiz
        ),
        'window_start', v_window_start,
        'eligible_days', v_eligible_days,
        'active_days', (
          select count(distinct created_at::date) from window_attempts
        ),
        'attempts_in_window', (select count(*) from window_attempts)
      ),
      'week_context', jsonb_build_object(
        'attempts', (select count(*) from week_attempts),
        'active_days', (
          select count(distinct created_at::date) from week_attempts
        ),
        'quizzes_practiced', (
          select count(distinct quiz_id) from week_attempts
        )
      ),
      'since_last_check', jsonb_build_object(
        'attempts', (select attempts from since_last_check),
        'active_days', (select active_days from since_last_check)
      ),
      'totals', jsonb_build_object(
        'attempts', (select attempt_count from lifetime),
        'average_percentage', (select average_percentage from lifetime)
      )
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Read the stored snapshot for a week (null feedback when not generated yet).
-- ---------------------------------------------------------------------------
create or replace function public.get_student_weekly_feedback(
  p_session_token text,
  p_week_start date default null
) returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user_id bigint;
  v_week_start date;
  v_result jsonb;
begin
  select u.id into v_user_id
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.role = 'student'
  limit 1;

  if v_user_id is null then
    raise exception 'Invalid or expired session';
  end if;

  v_week_start := coalesce(
    p_week_start,
    date_trunc('week', (now() at time zone 'UTC'))::date
  );

  select jsonb_build_object(
    'week_start', snapshot.week_start,
    'week_end', snapshot.week_end,
    'metrics', snapshot.metrics,
    'week_context', snapshot.week_context,
    'deltas', snapshot.deltas,
    'feedback', snapshot.feedback,
    'feedback_model', snapshot.feedback_model,
    'generated_at', snapshot.generated_at
  ) into v_result
  from public.student_weekly_stats snapshot
  where snapshot.user_id = v_user_id
    and snapshot.week_start = v_week_start;

  return v_result;
end;
$$;

-- ---------------------------------------------------------------------------
-- Upsert a generated snapshot. Used by the generate-weekly-feedback function.
-- ---------------------------------------------------------------------------
create or replace function public.save_student_weekly_feedback(
  p_session_token text,
  p_week_start date,
  p_metrics jsonb,
  p_week_context jsonb,
  p_deltas jsonb,
  p_feedback jsonb,
  p_feedback_model text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id bigint;
  v_result jsonb;
begin
  select u.id into v_user_id
  from public.user_sessions s
  join public.users u on u.id = s.user_id
  where s.session_token = p_session_token
    and s.expires_at > now()
    and u.role = 'student'
  limit 1;

  if v_user_id is null then
    raise exception 'Invalid or expired session';
  end if;

  insert into public.student_weekly_stats as snapshot (
    user_id, week_start, week_end, metrics, week_context, deltas,
    feedback, feedback_model, generated_at, updated_at
  ) values (
    v_user_id,
    p_week_start,
    p_week_start + 6,
    p_metrics,
    p_week_context,
    p_deltas,
    p_feedback,
    p_feedback_model,
    now(),
    now()
  )
  on conflict (user_id, week_start) do update
  set
    metrics = excluded.metrics,
    week_context = excluded.week_context,
    deltas = excluded.deltas,
    feedback = excluded.feedback,
    feedback_model = excluded.feedback_model,
    generated_at = excluded.generated_at,
    updated_at = excluded.updated_at
  returning jsonb_build_object(
    'week_start', snapshot.week_start,
    'week_end', snapshot.week_end,
    'feedback', snapshot.feedback,
    'generated_at', snapshot.generated_at
  ) into v_result;

  return v_result;
end;
$$;

revoke all on function public.get_student_weekly_metrics(text, date, timestamptz)
  from public;
grant execute on function public.get_student_weekly_metrics(
  text, date, timestamptz
) to anon, authenticated;

revoke all on function public.get_student_weekly_feedback(text, date) from public;
grant execute on function public.get_student_weekly_feedback(text, date)
  to anon, authenticated;

revoke all on function public.save_student_weekly_feedback(
  text, date, jsonb, jsonb, jsonb, jsonb, text
) from public;
grant execute on function public.save_student_weekly_feedback(
  text, date, jsonb, jsonb, jsonb, jsonb, text
) to anon, authenticated;

notify pgrst, 'reload schema';
