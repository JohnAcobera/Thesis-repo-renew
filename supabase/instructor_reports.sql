-- Run after custom_auth.sql, classrooms.sql, and quiz_attempts.sql.
create or replace function public.get_instructor_reports(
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
    and u.role = 'instructor'
  limit 1;

  if verified_user_id is null then
    if exists (
      select 1
      from public.user_sessions s
      join public.users u on u.id = s.user_id
      where s.session_token = p_session_token and s.expires_at > now()
    ) then
      raise exception 'Only instructors can view reports';
    end if;
    raise exception 'Invalid or expired session';
  end if;

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'id', classroom.id,
        'name', classroom.name,
        'subject', classroom.subject,
        'student_count', (
          select count(*)::integer
          from public.classroom_students membership
          where membership.classroom_id = classroom.id
        ),
        'activity_count', 0,
        'average_score', null,
        'students', coalesce((
          select jsonb_agg(
            jsonb_build_object(
              'id', student.id,
              'full_name', student.full_name,
              'email', student.email,
              'role', student.role,
              'joined_at', membership.joined_at,
              'created_at', student.created_at,
              'completed_activity_count', 0,
              'total_activity_count', 0,
              'attempt_count', student_performance.attempt_count,
              'average_score', student_performance.average_score,
              'generated_quiz_count', (
                select count(*)::integer
                from public.student_generated_quizzes quiz
                where quiz.user_id = student.id
              ),
              'personal_attempt_count', personal_performance.attempt_count,
              'personal_average_score', personal_performance.average_score,
              'accuracy_percentage', radar_metrics.accuracy_percentage,
              'retention_percentage', radar_metrics.retention_percentage,
              'improvement_percentage', radar_metrics.improvement_percentage,
              'consistency_percentage', radar_metrics.consistency_percentage,
              'focus_percentage', radar_metrics.focus_percentage,
              'metric_samples', jsonb_build_object(
                'accuracy', radar_metrics.accuracy_samples,
                'retention', radar_metrics.retention_samples,
                'improvement', radar_metrics.improvement_samples,
                'consistency', radar_metrics.consistency_samples,
                'focus', radar_metrics.focus_samples
              )
            )
            order by student.full_name, student.id
          )
          from public.classroom_students membership
          join public.users student on student.id = membership.student_id
          cross join lateral (
            select
              0::integer as completed_activity_count,
              0::integer as attempt_count,
              null::numeric as average_score
          ) student_performance
          -- Personal average follows the same rolling 28-day window that the
          -- student sees on their own dashboard. Lifetime attempt_count is
          -- kept as context for the instructor.
          cross join lateral (
            select
              (
                select count(*)::integer
                from public.quiz_attempts attempt
                where attempt.user_id = student.id
              ) as attempt_count,
              (
                select avg(
                  100.0 * attempt.score / nullif(attempt.total_questions, 0)
                )
                from public.quiz_attempts attempt
                where attempt.user_id = student.id
                  and attempt.created_at::date between
                    greatest(student.created_at::date, current_date - 27)
                    and current_date
              ) as average_score
          ) personal_performance
          cross join lateral (
            with ranked_attempts as (
              select
                attempt.id,
                attempt.quiz_id,
                attempt.score,
                attempt.total_questions,
                attempt.created_at,
                row_number() over (
                  partition by attempt.quiz_id
                  order by attempt.created_at desc, attempt.id desc
                ) as latest_rank,
                row_number() over (
                  partition by attempt.quiz_id
                  order by attempt.created_at, attempt.id
                ) as first_rank,
                100.0 * attempt.score
                  / nullif(attempt.total_questions, 0) as percentage,
                lag(
                  100.0 * attempt.score
                    / nullif(attempt.total_questions, 0)
                ) over (
                  partition by attempt.quiz_id
                  order by attempt.created_at, attempt.id
                ) as previous_percentage
              from public.student_generated_quizzes quiz
              join public.quiz_attempts attempt
                on attempt.quiz_id = quiz.id
              where quiz.user_id = student.id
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
              where ranked.created_at::date between
                greatest(student.created_at::date, current_date - 27)
                and current_date
            ),
            window_counts as (
              select quiz_id, count(*)::integer as attempts_in_window
              from window_attempts
              group by quiz_id
            ),
            -- Retention and improvement prefer the 28-day window. If a quiz
            -- has fewer than two attempts in it, fall back to the two most
            -- recent attempts on record so a quiet month does not erase them.
            retention_by_quiz as (
              select
                wa.quiz_id,
                avg(wa.percentage) as percentage,
                max(wa.created_at) as latest_created_at
              from window_attempts wa
              join window_counts counts on counts.quiz_id = wa.quiz_id
              where counts.attempts_in_window >= 2
                and wa.window_latest_rank <= 2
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
                avg(wa.percentage - wa.window_previous_percentage)
                  as percentage,
                max(wa.created_at) as latest_created_at
              from window_attempts wa
              join window_counts counts on counts.quiz_id = wa.quiz_id
              where counts.attempts_in_window >= 2
                and wa.window_previous_percentage is not null
              group by wa.quiz_id
              union all
              select
                ranked.quiz_id,
                avg(ranked.percentage - ranked.previous_percentage)
                  as percentage,
                max(ranked.created_at) as latest_created_at
              from ranked_attempts ranked
              left join window_counts counts on counts.quiz_id = ranked.quiz_id
              where coalesce(counts.attempts_in_window, 0) < 2
                and ranked.previous_percentage is not null
              group by ranked.quiz_id
            ),
            focus_by_quiz as (
              select quiz_id, score, total_questions, percentage, created_at
              from window_attempts
              where window_first_rank = 1
            ),
            consistency_by_day as (
              select
                calendar.activity_date,
                case when count(attempt.created_at) > 0 then 1.0 else 0.0 end
                  as active
              from generate_series(
                greatest(student.created_at::date, current_date - 27),
                current_date,
                interval '1 day'
              ) as calendar(activity_date)
              left join window_attempts attempt
                on attempt.created_at::date = calendar.activity_date::date
              where student.created_at::date <= current_date
              group by calendar.activity_date
            )
            select
              (
                select 100.0 * sum(score) / nullif(sum(total_questions), 0)
                from window_attempts
              ) as accuracy_percentage,
              (select avg(percentage) from retention_by_quiz)
                as retention_percentage,
              (select avg(percentage) from improvement_by_quiz)
                as improvement_percentage,
              case
                when student.created_at::date > current_date then null
                else 100.0 * (
                  select count(distinct created_at::date)
                  from window_attempts
                ) / (
                  current_date
                  - greatest(student.created_at::date, current_date - 27)
                  + 1
                )
              end as consistency_percentage,
              (
                select 100.0 * sum(score) / nullif(sum(total_questions), 0)
                from focus_by_quiz
              ) as focus_percentage,
              (
                select coalesce(
                  jsonb_agg(sample.percentage order by sample.created_at),
                  '[]'::jsonb
                )
                from (
                  select percentage, created_at
                  from window_attempts
                  order by created_at desc, quiz_id
                  limit 12
                ) sample
              ) as accuracy_samples,
              (
                select coalesce(
                  jsonb_agg(sample.percentage order by sample.latest_created_at),
                  '[]'::jsonb
                )
                from (
                  select percentage, latest_created_at
                  from retention_by_quiz
                  order by latest_created_at desc, quiz_id
                  limit 12
                ) sample
              ) as retention_samples,
              (
                select coalesce(
                  jsonb_agg(sample.percentage order by sample.latest_created_at),
                  '[]'::jsonb
                )
                from (
                  select percentage, latest_created_at
                  from improvement_by_quiz
                  order by latest_created_at desc, quiz_id
                  limit 12
                ) sample
              ) as improvement_samples,
              (
                select coalesce(
                  jsonb_agg(active order by activity_date),
                  '[]'::jsonb
                )
                from (
                  select activity_date, active
                  from consistency_by_day
                  order by activity_date desc
                  limit 28
                ) sample
              ) as consistency_samples,
              (
                select coalesce(
                  jsonb_agg(sample.percentage order by sample.created_at),
                  '[]'::jsonb
                )
                from (
                  select percentage, created_at
                  from focus_by_quiz
                  order by created_at desc, quiz_id
                  limit 12
                ) sample
              ) as focus_samples
            from (select 1 as marker) marker
          ) radar_metrics
          where membership.classroom_id = classroom.id
            and student.role = 'student'
        ), '[]'::jsonb)
      )
      order by classroom.name, classroom.id
    )
    from public.classrooms classroom
    where classroom.instructor_id = verified_user_id
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.get_instructor_reports(text) from public;
grant execute on function public.get_instructor_reports(text)
  to anon, authenticated;

notify pgrst, 'reload schema';
