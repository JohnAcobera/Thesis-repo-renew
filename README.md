# QuizForge

See [SYSTEM_ALGORITHM.md](./SYSTEM_ALGORITHM.md) for end-to-end data flows,
calculations, and the RPC/Edge Function API reference.

## Supabase configuration

Copy `.env.example` to `.env` and set `SUPABASE_URL` and
`SUPABASE_ANON_KEY` to your Supabase project URL and public anon/publishable
key. The `.env` file is ignored by Git and is not bundled as an app asset.

Pass the file to Flutter when running or building so the values are compiled
into the app. In VS Code, start the `Flutter (custom Supabase auth)` launch
configuration with F5. From a terminal, use:

```sh
flutter run --dart-define-from-file=.env
flutter build appbundle --release --dart-define-from-file=.env
flutter build web --dart-define-from-file=.env --no-wasm-dry-run
```

For CI, pass values from the build environment with
`--dart-define=SUPABASE_URL="$SUPABASE_URL"` and
`--dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY"`, or provide a securely
managed `.env` file. The Supabase anon/publishable key is public in a web app;
never use a service-role key. Protect data with Supabase Row Level Security.
The web build command above targets the standard JavaScript output. Building
with `--wasm` also requires replacing `flutter_secure_storage` with a
WebAssembly-compatible storage implementation.

For hosting under a subpath, set the corresponding base href, for example:

```sh
flutter build web --dart-define-from-file=.env --no-wasm-dry-run --base-href=/your-subpath/
```

If the profile shows "Joined: Not available", re-run
`supabase/custom_auth.sql` in the Supabase SQL Editor. Its login and
restored-session RPCs return `users.created_at`, which the profile displays as
the account's join date. Re-run this migration to restrict public
self-registration to student accounts; instructor accounts must be created
through the admin workflow once it is available. The migration allows the
`admin` role for accounts created directly in the database. Admin sign-in uses
the separate `admin_credentials` table for usernames and password hashes;
student and instructor sign-in continues to use email. Re-running the
migration copies existing admin password hashes into that table when their
email prefixes are unambiguous.

To create an admin, insert the account and its separate credentials. Replace
the email, username, and password with unique values:

```sql
with new_admin as (
  insert into public.users (full_name, email, role, is_active)
  values ('Administrator', 'admin@example.com', 'admin', true)
  returning id
)
insert into public.admin_credentials (admin_id, username, password_hash)
select id, 'admin', crypt('replace-with-a-strong-password', gen_salt('bf', 12))
from new_admin;
```

Never store plaintext passwords or use the sample values in production.

To change an account password manually, open
`supabase/change_password.sql`, replace the email and password placeholders,
and run it in the Supabase SQL Editor. The script hashes the password using the
same method as login and updates the separate credential hash for admin
accounts. It requires a password of at least 8 characters and fails if the
account or its admin credential record is missing.

## Admin panel

The admin login is available directly at `/admin` in a Flutter web build, or
at `/#/admin` when using Flutter's default hash-based web URL. It is not linked
from the main app. Re-run `supabase/custom_auth.sql` before creating an admin
account with the `admin` role. Public self-registration remains student-only.
Run the web app locally with
`flutter run -d chrome --dart-define-from-file=.env`. When deploying with
path-based URLs to Netlify, the `web/_redirects` rule serves `index.html` for
`/admin` and other app routes. Build the web app and deploy the contents of
`build/web` so the redirect rule is included.
For an existing Supabase project, re-run `supabase/custom_auth.sql` to install
the admin credentials table and sign-in RPC, copy eligible existing admin
hashes, and enforce account status. Then run
`supabase/admin_overview.sql` after `custom_auth.sql` and `classrooms.sql`, and
run `supabase/admin_management.sql` after those scripts. Re-run it on existing
deployments to install the classroom roster management RPCs. The management
script enables teacher account creation, account editing and access
management, platform-wide classroom and student directories, and the admin
activity log. Deactivated accounts receive a clear deactivation message when
signing in; their sessions are revoked, while their classroom and learning
history are preserved. Admins can update classroom names and subjects from the
Classrooms screen without changing its code, teacher, or student enrollments.
They can open a classroom roster to review enrolled students and remove a
student's enrollment; the student can rejoin with the classroom code, and the
removal is recorded in the admin activity log.
The admin workspace includes an overview, Teachers, Classrooms, Students, and
Activity Log screens.
Teacher passwords are set by the admin and must be shared securely. The
overview reports active student and instructor totals, classroom totals, and
the eight most recent account, classroom, and enrollment updates.

## Generative quizzes

Run `supabase/quiz_attempts.sql` (or re-run it on an existing project) in the
Supabase SQL Editor to enable saved quizzes and the custom-session RPCs. Re-run
it to update the save function to accept both multiple-choice and True or False
questions.
Run `supabase/quiz_generation_telemetry.sql` in the SQL Editor to record each
generation-model attempt. If you already applied an earlier version of
this migration, re-run it to add the item-type and item-count fields and remove
the previously added shared Groq token-budget reservation functions and table,
then deploy the updated Edge Functions. The
`quiz_generation_model_performance` view
groups metrics by generated content type, API key label, and model.
It reports API-key failover counts when a secondary key is selected because the
primary key is not configured or is in cooldown; hedge behavior is not included
in the telemetry, though parallel hedging remains enabled. The API key label is
the configured environment-variable name
(for example `GROQ_API_KEY_1`), never the secret. The view includes
average, p50, and p90 latency in milliseconds and winner counts,
generated and accepted item totals, and source-size averages. Types include
quizzes, true/false quizzes, mixed quizzes, matching,
flashcards, and handouts. For handouts, item counts refer to sections. Cancelled
attempts are counted separately and excluded from latency calculations. All
telemetry views exclude attempts without an API-key label,
including older records from before labels were logged. Attempt latency is
recorded per model call; the misleading
request-wide duration field is omitted. Re-running the SQL script removes that
column from an existing telemetry table.

For the detailed routing, hedging, failover, validation, and telemetry
calculations used by the generation functions, see
[GENERATION_ROUTING_AND_VALIDATION.md](./GENERATION_ROUTING_AND_VALIDATION.md).

To compare output volume by type and model, query
`public.quiz_generation_model_performance` for `generation_type`,
`generated_item_count`, and `accepted_item_count`.
For each model's lowest and highest attempt latency across all API keys and
generation types, query `public.quiz_generation_model_latency_range`; it also
shows total attempts and the count of non-cancelled latency samples.
For a model-level summary across all API keys and content types, query
`public.quiz_generation_model_attempt_summary`. It shows total labeled attempts
(including cancelled attempts) and average, p50, and p90 latency. Cancelled
attempts are excluded from latency metrics.
For a plain-language explanation of the latency columns, see
[LATENCY_METRICS.md](./LATENCY_METRICS.md).
For the Student Home spider chart's metric formulas and time windows, see
[STUDENT_RADAR_CHART_METRICS.md](./STUDENT_RADAR_CHART_METRICS.md).

The Edge Function uses the server-side `SUPABASE_SERVICE_ROLE_KEY` for
telemetry; keep that key in Edge Function secrets and never expose it to the
Flutter app.
The raw attempt table and aggregate view are not readable by anonymous or
authenticated clients.
Student-generated quizzes are saved after a student completes them. Instructors
can save generated quizzes in Learning Materials; posted classroom activities
have been retired. Students can practice saved quizzes with unlimited attempts.
The student dashboard shows recent quiz scores and historical classroom
attribution; saved quizzes can be retaken from the dashboard. The recent
activity list includes completed flashcard and matching sessions.
To award and show Learner Points for quiz attempts, run
`supabase/learner_points.sql`, `supabase/quiz_attempts.sql`, and
`supabase/learning_streak.sql`, then run
`supabase/learner_points_automation.sql`. Re-run the automation script if the
quiz results page reports that Learner Points are not configured or cannot
load points for a saved quiz attempt. The current RPC does not depend on the
retired classroom-activity schema.
Run `supabase/learning_inventory.sql` in the Supabase SQL Editor to create the
separate inventory tables and custom-session RPCs. This migration does not
alter existing tables. Student-generated quizzes are listed from existing
saved-quiz data; flashcards and matching activities use the new inventory.
Run `supabase/learning_inventory_favorites.sql` as well to enable persisted
favorites for personal inventory activities. Inventory also supports title
search and groups results under quizzes, flashcards, and matching activities.
Run `supabase/achievement_badges.sql` after `custom_auth.sql`,
`quiz_attempts.sql`, `learning_inventory.sql`, `learner_points.sql`,
`learner_points_leaderboard.sql`, and `learning_streak.sql` to award the
one-time student achievement badges and show them on student profiles. Quiz
time-based badges use Asia/Manila time.

Deploy the Edge Functions with the Supabase CLI:

```sh
supabase functions deploy extract-source-text
supabase functions deploy generate-quiz
supabase functions deploy generate-true-or-false
supabase functions deploy generate-flashcards
supabase functions deploy generate-matching
supabase functions deploy generate-mixed-quiz
supabase functions deploy pdf-generation
```

The `pdf-generation` study-handout function accepts a custom session token, up
to 200 characters of context, and optional title/term/definition hex colors.
It generates a detailed, prose-first handout with section overviews,
subsection explanations, and key terms. The Flutter app validates and previews
the structured response, then creates the downloadable PDF on the client.
Handouts are excluded from quiz-output validation and item-count-based model
selection; `pdf-generation` uses its own handout structure validation.
Deploy the function after adding the `GEMINI_API_KEY_1`–`GEMINI_API_KEY_5` and
`GROQ_API_KEY_1`–`GROQ_API_KEY_3` Edge Function secrets.

Run `supabase/learning_streak.sql` in the Supabase SQL Editor to enable profile
login-date highlights and consecutive-day streak counts. The migration records
future logins and backfills dates from existing custom sessions. It also
records student active-learning days through the
`record_user_activity_day(p_session_token text)` RPC. Re-run this script if
that RPC is missing; it reloads the PostgREST schema cache when complete.

Run `supabase/classrooms.sql` in the Supabase SQL Editor to enable instructor
classroom creation and listing. Classroom access is validated using the app's
custom session token, and each classroom receives a unique shareable code.
If this migration was already applied, run it again to enable the classroom
icon selection and dashboard stats RPC. It also prepares a classroom
membership table and student RPCs so students can join by code from their My
Classroom screen and instructor class counts reflect memberships. The
dashboard stats RPC counts unique students across classrooms owned by the
instructor. It also enables instructor classroom deletion. Classroom lists and
dashboard statistics do not require the retired classroom-activity feature.

Posted classroom activities are retired. Do not apply
`supabase/classroom_activities.sql` to a new deployment. Keep the script only
for historical database migration compatibility; it creates legacy tables and
RPCs and is not part of the current app setup.

For an existing deployment that enabled classroom activities, migrate that
database to the activity-disabled schema with
`supabase/classroom_activities_disabled.sql` following the script's header
instructions. Re-run `classrooms.sql` and `quiz_attempts.sql` first if their
current versions have not been applied, then re-run
`admin_overview.sql`, `instructor_reports.sql`,
`instructor_learning_materials.sql`, `student_notifications.sql`, and
`instructor_notifications.sql` as applicable. This retains classroom
membership and historical quiz/attempt records while disabling legacy activity
posting and submission. Do not manually delete historical quiz attribution
columns or migration files as part of this app cleanup.

Run `supabase/instructor_classroom_students.sql` after `classrooms.sql` to
enable the instructor
classroom roster. Instructors can review classmates and join dates, and remove
students from a classroom. Removing a student preserves existing quiz attempts.

Run `supabase/instructor_reports.sql` after `custom_auth.sql`,
`classrooms.sql`, and `quiz_attempts.sql` to enable
the instructor Reports screen. It summarizes classrooms and student quiz
performance and provides account details, overall quiz statistics, and quiz
generation counts for each enrolled student. Student details include the same
Accuracy, Retention, Improvement, Consistency, and Focus radar chart as the
student dashboard.

Run `supabase/instructor_learning_materials.sql` after `custom_auth.sql` and
`quiz_attempts.sql` to enable the instructor
Learning Materials library. Instructors can review, organize, and delete saved
quizzes. Quizzes can be sorted by recency, name, or question count and
organized into named folders. Student quiz attempt records are retained when a
saved quiz is deleted.

Run `supabase/encrypted_todos.sql` after `custom_auth.sql` to enable student
and instructor task storage in Supabase. Task lists are stored as plaintext
JSON and can be accessed across devices. Existing device-local task lists are
migrated when first opened. Existing encrypted cloud lists are migrated when
their original device key is available; lists without a key are cleared when
opened. Re-run this SQL script on projects that already enabled encrypted task
storage.

Run `supabase/migrations/20261129230000_sync_todo_reminder_read_state.sql` on
existing projects to sync to-do reminder read status and timestamps across
devices. New installations should apply this migration after
`supabase/encrypted_todos.sql`.

Tasks support due dates, notes, priorities, completion tracking, and overdue or
due-today/tomorrow dashboard alerts. These are in-app reminders shown on the
dashboard, not background push notifications.

Run `supabase/student_notifications.sql` after `learner_points.sql`,
`quiz_attempts.sql`, `learner_points_automation.sql`, `learning_streak.sql`,
`learner_points_leaderboard.sql`, and `classrooms.sql` to enable the student
notification bell. It shows daily LP and streak rewards, streaks of at least
three days that ended, quiz LP reward breakdowns, last week's final leaderboard
rank, and classroom join/removal events. Notifications are kept for 90 days,
support marking unread items as read, and the removal trigger records future
classroom removals. Instructors can send students an editable, encouraging
feedback draft from the low-stat insights; sent messages appear in the student's
notification list.

Run `supabase/instructor_notifications.sql` after `custom_auth.sql` and
`classrooms.sql` to enable the instructor notification bell. It reports new
classroom memberships. Notifications are kept for 90 days and support marking
unread items as read.

The quiz-generation function prioritizes Groq keys 5 and 2, then can fall back
to keys 1, 3, and 4. Flashcards and true-or-false prioritize keys 1 and 2;
matching and mixed-quiz prioritize keys 4 and 3. All five functions can use
Groq keys 1 through 5, with the remaining keys as fallbacks, and try Gemini
models after Groq. `pdf-generation` remains Gemini-first and uses Groq keys 1
through 3. Configure the relevant `GROQ_API_KEY_n` secrets and
`GEMINI_API_KEY_1` through `GEMINI_API_KEY_5` in Supabase; unused Groq key
slots are not loaded by a function. Keep provider keys out of the Flutter app.
The generation functions validate the app's custom session token; they do not
use Supabase Auth JWTs. PDF and DOCX text is extracted by `extract-source-text`
before it is sent for generation. TXT files are decoded by the app. Quiz
sources may be PDF, DOCX, or TXT files up to 3 MB. Scanned PDFs without
selectable text require OCR before they can be used. The separate limit for
extracted text is 100,000 characters; a file's byte size does not determine
its extracted character count.

For quiz, flashcard, matching, mixed-quiz, and true-or-false requests, the
preferred first model is selected by requested item count: GPT-OSS 120B for up
to 10 items, Qwen for 11–20 items, and GPT-OSS 20B for 21–30 items. Other Groq
models remain fallbacks, followed by Gemini.

## LLM quiz benchmark

The `benchmark-quiz-models` Edge Function compares the configured Groq and
Gemini quiz-generation candidates with OpenAI `gpt-6-luna`. It sends one
identical prompt to each configured candidate, without production fallback or
hedging, and returns each output, latency, JSON/schema validity, duplicate
question count, and provider-reported token usage. It requires an active admin
session and tests one source passage per request (up to 12,000 characters and
five questions); it does not save the supplied passage or benchmark output.

Add `OPENAI_API_KEY` to Supabase Edge Function secrets if it is not already
configured, then deploy the function:

```sh
supabase secrets set OPENAI_API_KEY=your-key
supabase functions deploy benchmark-quiz-models
```

Invoke it with an active admin custom session token and a representative,
non-sensitive passage:

```sh
curl -X POST "https://YOUR_PROJECT_REF.supabase.co/functions/v1/benchmark-quiz-models" \
  -H "Authorization: Bearer YOUR_SUPABASE_ANON_KEY" \
  -H "apikey: YOUR_SUPABASE_ANON_KEY" \
  -H "Content-Type: application/json" \
  -d "{\"sessionToken\":\"YOUR_ADMIN_SESSION_TOKEN\",\"confirmCost\":true,\"questionCount\":5,\"sourceText\":\"PASTE A REPRESENTATIVE LEARNING PASSAGE HERE\"}" \
  -o benchmark/results/water-cycle-run-01.json
```

Repeat with the same passage and settings when measuring run-to-run
consistency. Keep the returned JSON as raw study data. The automated schema
checks do not assess factual accuracy, source-grounding, difficulty, clarity,
or pedagogical value; have reviewers score anonymized outputs using a
predefined rubric before making quality claims. Report unavailable models and
provider errors rather than silently excluding failed runs. Record the test
date and calculate API cost from provider pricing applicable on that date;
the function reports token counts but does not assume or embed prices. Each
invocation sends up to six provider requests and may incur API charges; the
request requires `confirmCost: true` to make this explicit. The OpenAI
candidate is `gpt-6-luna`; verify model availability and pricing against the
[official model documentation](https://developers.openai.com/api/docs/models/gpt-6-luna)
when the evaluation is run. Provider-specific JSON modes and model-specific
reasoning effort are reported with each candidate result.
