import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Daily-refreshing, stats-grounded feedback for one student.
//
// The card still covers the current ISO week, but it is refreshed at most
// once per UTC day AND only when the student has new quiz activity since the
// last check. Idle students never spend an AI call.
// The numbers it talks about are the SAME rolling 28-day metrics the student
// sees on their dashboard.
//
// Input:  { sessionToken, weekStart?: "YYYY-MM-DD" }
// Output: { week_start, week_end, metrics, week_context, since_last_check,
//           deltas, feedback, generated_at, cached, reason }

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

const GEMINI_ENDPOINT =
  "https://generativelanguage.googleapis.com/v1beta/models";
const GROQ_ENDPOINT = "https://api.groq.com/openai/v1/chat/completions";
const GEMINI_MODEL = "gemini-3.5-flash-lite";
const GROQ_MODEL = "openai/gpt-oss-20b";
const COOLDOWN_MS = 12 * 60 * 60 * 1000;

const METRIC_KEYS = [
  "accuracy",
  "retention",
  "improvement",
  "consistency",
  "focus",
] as const;

type MetricKey = (typeof METRIC_KEYS)[number];

const responseSchema = {
  type: "OBJECT",
  properties: {
    summary: { type: "STRING" },
    strengths: { type: "ARRAY", items: { type: "STRING" } },
    focus: {
      type: "OBJECT",
      properties: {
        metric: { type: "STRING" },
        current: { type: "STRING" },
        target: { type: "STRING" },
        why: { type: "STRING" },
        tips: { type: "ARRAY", items: { type: "STRING" } },
      },
      required: ["metric", "current", "target", "why", "tips"],
    },
    goal: { type: "STRING" },
  },
  required: ["summary", "strengths", "focus", "goal"],
};

function jsonResponse(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: corsHeaders,
  });
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

// The model sometimes ignores the "no weeks" instruction. Strip any week
// framing as a final guard so the card never talks about weekly periods.
function stripWeekReferences(value: string): string {
  return value
    .replace(/\b(this|next|last|past|every|each|a|the)\s+weeks?\b/gi, "")
    .replace(/\bweeks?'s\b/gi, "")
    .replace(/\bweekly\b/gi, "")
    .replace(/\bweeks?\b/gi, "")
    .replace(/\s+([.,;:!?])/g, "$1")
    .replace(/\s{2,}/g, " ")
    .replace(/^[\s,;:.!?-]+/, "")
    .trim();
}

function clampText(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = stripWeekReferences(value.trim());
  if (!trimmed) return null;
  return trimmed.length <= max ? trimmed : trimmed.slice(0, max);
}

function weekStartFor(date: string | undefined): string {
  if (date && /^\d{4}-\d{2}-\d{2}$/.test(date)) return date;
  const now = new Date();
  const monday = new Date(
    Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()),
  );
  monday.setUTCDate(monday.getUTCDate() - ((monday.getUTCDay() + 6) % 7));
  return monday.toISOString().slice(0, 10);
}

function weekEndFor(weekStart: string): string {
  const date = new Date(`${weekStart}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + 6);
  return date.toISOString().slice(0, 10);
}

function numberOrNull(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function formatMetric(value: number | null, metric: MetricKey): string {
  if (value === null) return "not available yet (not enough attempts)";
  if (metric === "improvement") {
    return `${value >= 0 ? "+" : ""}${value.toFixed(1)} points`;
  }
  return `${value.toFixed(1)}%`;
}

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
const supabaseServiceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

const sessionCache = new Map<string, number>();
const SESSION_CACHE_TTL_MS = 60_000;
const SESSION_CACHE_MAX = 500;

function clients() {
  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceRoleKey) {
    return null;
  }
  return {
    user: createClient(supabaseUrl, supabaseAnonKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    }),
    admin: createClient(supabaseUrl, supabaseServiceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    }),
  };
}

async function isSessionValid(
  client: ReturnType<typeof createClient>,
  token: string,
): Promise<"valid" | "invalid" | "error"> {
  const now = Date.now();
  const cached = sessionCache.get(token);
  if (cached && cached > now) return "valid";

  try {
    const { data, error } = await client.rpc("verify_session", {
      p_session_token: token,
    });
    if (error || data === false) {
      sessionCache.delete(token);
      return "invalid";
    }
    if (sessionCache.size >= SESSION_CACHE_MAX) {
      const oldest = sessionCache.keys().next().value;
      if (oldest !== undefined) sessionCache.delete(oldest);
    }
    sessionCache.set(token, now + SESSION_CACHE_TTL_MS);
    return "valid";
  } catch {
    return "error";
  }
}

const METRIC_LABELS: Record<MetricKey, string> = {
  accuracy: "Accuracy",
  retention: "Retention",
  improvement: "Improvement",
  consistency: "Consistency",
  focus: "Focus",
};

function metricSummary(metrics: Record<string, unknown>): string {
  return METRIC_KEYS.map((key) => {
    const value = numberOrNull(metrics[key]);
    return `- ${key}: ${formatMetric(value, key)}`;
  }).join("\n");
}

// Pick the strongest available metric to celebrate. Percent metrics win on
// their value; a positive improvement trend wins when no percent metric is
// at least 50%. Returns null when there is nothing positive to celebrate.
function strongestMetric(
  metrics: Record<string, unknown>,
): { key: MetricKey; label: string; value: string } | null {
  const percentKeys = METRIC_KEYS.filter(
    (key) => key !== "improvement",
  ) as MetricKey[];
  const candidates = percentKeys
    .map((key) => ({ key, value: numberOrNull(metrics[key]) }))
    .filter((item): item is { key: MetricKey; value: number } =>
      item.value !== null,
    )
    .sort((a, b) => b.value - a.value);

  const improvement = numberOrNull(metrics.improvement);
  if (improvement !== null && improvement >= 5) {
    candidates.push({ key: "improvement", value: improvement });
  }
  const best = candidates[0];
  if (!best || best.value < 50) return null;

  return {
    key: best.key,
    label: METRIC_LABELS[best.key],
    value: formatMetric(best.value, best.key),
  };
}

function buildPrompt(
  metrics: Record<string, unknown>,
  deltas: Record<string, unknown>,
  sinceLastCheck: Record<string, unknown>,
  deltaLabel: string,
): string {
  const deltaLines = METRIC_KEYS.map((key) => {
    const value = numberOrNull(deltas[key]);
    return value === null
      ? `- ${key}: no earlier snapshot to compare`
      : `- ${key}: ${value >= 0 ? "+" : ""}${value.toFixed(1)} points ${deltaLabel}`;
  }).join("\n");

  const strong = strongestMetric(metrics);
  const strengthInstruction = strong
    ? `- strengths[0] MUST boost morale by celebrating ${strong.label} at ${strong.value}. Include the exact value.`
    : "- strengths: celebrate honest progress without inventing a strong score.";

  return [
    "You are a supportive study coach for a student using a quiz app.",
    "Write ONE short feedback message for today's check, based ONLY on the data below.",
    "The percentages are the student's rolling 28-day stats - the exact",
    "numbers shown on their own dashboard. Do not recalculate or invent",
    "other numbers. If a metric says 'not available yet', say they need",
    "more attempts instead of making up advice for it.",
    "",
    "Student's current 28-day stats:",
    metricSummary(metrics),
    "",
    `Change ${deltaLabel}:`,
    deltaLines,
    "",
    "New activity since your previous check:",
    `- attempts: ${Number(sinceLastCheck.attempts ?? 0)}`,
    `- active days: ${Number(sinceLastCheck.active_days ?? 0)}`,
    "",
    "Rules:",
    "- Choose exactly ONE focus metric: the weakest one, or the one with",
    "  the largest drop. Never cover all five.",
    strengthInstruction,
    "- strengths: 1-2 short phrases (max 90 chars each). Never just count",
    "  attempts or active days - celebrate a concrete stat or real progress.",
    "- focus.current must repeat the chosen metric's value exactly as given.",
    "- focus.target must be a specific number in the SAME UNIT as the current",
    "  value: e.g. '26.4%' for percentages, or '+20 points' for improvement.",
    "  Never write vague goals like 'improve consistency'.",
    "- focus.tips: 2-3 concrete, actionable study tips for that metric only.",
    "- goal: one achievable next goal (max 140 chars).",
    "- Never mention weeks or named days: no 'this week', 'next week',",
    "  'weekly', 'today', 'yesterday' or 'tomorrow'. Say 'next time' or",
    "  'your next practice sessions' instead.",
    "- summary: 2-3 friendly sentences, max 320 chars. Address the student",
    "  directly. No markdown, no emoji, no invented data.",
    "- Keep the whole reply under 800 characters.",
  ].join("\n");
}

async function callGemini(
  prompt: string,
  apiKey: string,
): Promise<Record<string, unknown> | null> {
  const response = await fetch(
    `${GEMINI_ENDPOINT}/${encodeURIComponent(GEMINI_MODEL)}:generateContent`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": apiKey,
      },
      body: JSON.stringify({
        contents: [{ role: "user", parts: [{ text: prompt }] }],
        generationConfig: {
          responseMimeType: "application/json",
          responseSchema,
          maxOutputTokens: 1024,
          temperature: 0.4,
        },
      }),
    },
  );
  if (!response.ok) return null;
  const payload = await response.json();
  const parts = payload?.candidates?.[0]?.content?.parts;
  const text = Array.isArray(parts)
    ? parts
        .map((part: { text?: unknown }) => part?.text)
        .find((value: unknown) => typeof value === "string" && value.trim())
    : null;
  if (typeof text !== "string") return null;
  try {
    const parsed = JSON.parse(text);
    return isObject(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

async function callGroq(
  prompt: string,
  apiKey: string,
): Promise<Record<string, unknown> | null> {
  const response = await fetch(GROQ_ENDPOINT, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${apiKey}`,
    },
    body: JSON.stringify({
      model: GROQ_MODEL,
      messages: [
        {
          role: "system",
          content:
            "Return valid JSON only, matching the requested schema. No markdown.",
        },
        { role: "user", content: prompt },
      ],
      response_format: { type: "json_object" },
      max_completion_tokens: 1024,
      temperature: 0.4,
    }),
  });
  if (!response.ok) return null;
  const payload = await response.json();
  const content = payload?.choices?.[0]?.message?.content;
  if (typeof content !== "string") return null;
  try {
    const parsed = JSON.parse(content);
    return isObject(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

// Normalize a model-supplied target into the same absolute format as the
// current value. Handles both "26.4%" and "+5 points" style targets.
function normalizeTarget(
  rawTarget: unknown,
  metric: MetricKey,
  currentValue: number | null,
): string | null {
  const target = clampText(rawTarget, 60);
  if (!target) return null;

  const relativeMatch = target.match(/^([+-])\s*(\d+(?:\.\d+)?)\s*(?:points?|pts?)?$/i);
  if (relativeMatch && currentValue !== null) {
    const delta = parseFloat(relativeMatch[2]) * (relativeMatch[1] === "-" ? -1 : 1);
    const absolute = currentValue + delta;
    const rounded = Math.round(absolute * 10) / 10;
    const sign = delta >= 0 ? "+" : "";
    return `${formatMetric(rounded, metric)} (${sign}${delta} pts)`;
  }

  const absoluteMatch = target.match(/^(\d+(?:\.\d+)?)\s*%?$/);
  if (absoluteMatch && metric !== "improvement") {
    return formatMetric(parseFloat(absoluteMatch[1]), metric);
  }

  return target;
}

function validateFeedback(
  raw: Record<string, unknown>,
  metrics: Record<string, unknown>,
): Record<string, unknown> | null {
  const summary = clampText(raw.summary, 320);
  const goal = clampText(raw.goal, 140);
  if (!summary || !goal) return null;

  let strengths = Array.isArray(raw.strengths)
    ? raw.strengths
        .map((item) => clampText(item, 90))
        .filter((item): item is string => item !== null)
        .slice(0, 2)
    : [];

  // Guarantee at least one morale-boosting chip grounded in a real stat.
  const strong = strongestMetric(metrics);
  if (strong) {
    const needle = strong.value.toLowerCase();
    const labelNeedle = strong.label.toLowerCase();
    const hasStrongChip = strengths.some((chip) => {
      const lower = chip.toLowerCase();
      return lower.includes(needle) || lower.includes(labelNeedle);
    });
    if (!hasStrongChip) {
      strengths.unshift(`Great work on ${strong.label}: ${strong.value}!`);
    }
  }
  if (strengths.length === 0) return null;

  const focus = isObject(raw.focus) ? raw.focus : null;
  if (!focus) return null;
  const metric = focus.metric;
  if (
    typeof metric !== "string" ||
    !METRIC_KEYS.includes(metric as MetricKey)
  ) {
    return null;
  }
  // Always show the exact computed value, even if the model paraphrased it.
  const current = formatMetric(
    numberOrNull(metrics[metric]),
    metric as MetricKey,
  );
  const target = normalizeTarget(
    focus.target,
    metric as MetricKey,
    numberOrNull(metrics[metric]),
  );
  const why = clampText(focus.why, 220);
  const tips = Array.isArray(focus.tips)
    ? focus.tips
        .map((item) => clampText(item, 180))
        .filter((item): item is string => item !== null)
        .slice(0, 3)
    : [];
  if (!target || !why || tips.length < 2) return null;

  return {
    summary,
    strengths,
    focus: { metric, current, target, why, tips },
    goal,
  };
}

function buildDeltas(
  metrics: Record<string, unknown>,
  previous: Record<string, unknown> | null,
): Record<string, number | null> {
  const previousMetrics =
    previous && isObject(previous.metrics)
      ? (previous.metrics as Record<string, unknown>)
      : null;
  const result: Record<string, number | null> = {};
  for (const key of METRIC_KEYS) {
    const current = numberOrNull(metrics[key]);
    const before = previousMetrics ? numberOrNull(previousMetrics[key]) : null;
    result[key] =
      current !== null && before !== null
        ? Math.round((current - before) * 10) / 10
        : null;
  }
  return result;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse(405, { error: "Use POST for this endpoint." });
  }

  const api = clients();
  if (!api) {
    return jsonResponse(500, {
      error: "Feedback service configuration is incomplete.",
    });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonResponse(400, { error: "The request body must be valid JSON." });
  }
  if (!isObject(body)) {
    return jsonResponse(400, { error: "The request body must be an object." });
  }

  const { sessionToken, weekStart } = body;
  if (
    typeof sessionToken !== "string" ||
    sessionToken.length < 32 ||
    sessionToken.length > 256
  ) {
    return jsonResponse(401, { error: "Please log in to view feedback." });
  }

  const status = await isSessionValid(api.user, sessionToken);
  if (status === "invalid") {
    return jsonResponse(401, {
      error: "Your session has expired. Please log in again.",
    });
  }
  if (status === "error") {
    return jsonResponse(503, {
      error: "Could not verify your login session. Please try again.",
      retryable: true,
    });
  }

  const week = weekStartFor(typeof weekStart === "string" ? weekStart : undefined);
  const params = { p_session_token: sessionToken, p_week_start: week };

  const { data: stored, error: storedError } = await api.user.rpc(
    "get_student_weekly_feedback",
    params,
  );
  if (storedError) {
    return jsonResponse(503, {
      error: "Your feedback could not be loaded. Please try again.",
      retryable: true,
    });
  }

  const storedRecord = isObject(stored) ? stored : null;
  const generatedAtMs =
    storedRecord && typeof storedRecord.generated_at === "string"
      ? Date.parse(storedRecord.generated_at)
      : null;
  const hasValidGeneratedAt =
    generatedAtMs !== null && !Number.isNaN(generatedAtMs);

  const previousCheckAt =
    storedRecord && typeof storedRecord.generated_at === "string"
      ? storedRecord.generated_at
      : null;

  const { data: report, error: reportError } = await api.user.rpc(
    "get_student_weekly_metrics",
    { ...params, p_since: previousCheckAt },
  );
  if (reportError || !isObject(report)) {
    return jsonResponse(503, {
      error: "Your learning metrics could not be loaded. Please try again.",
      retryable: true,
    });
  }

  const metrics = isObject(report.metrics)
    ? (report.metrics as Record<string, unknown>)
    : {};
  const context = isObject(report.week_context)
    ? (report.week_context as Record<string, unknown>)
    : {};
  const sinceLastCheck = isObject(report.since_last_check)
    ? (report.since_last_check as Record<string, unknown>)
    : {};

  const hasFeedback = Boolean(
    storedRecord && isObject(storedRecord.feedback),
  );
  const newAttempts = Number(sinceLastCheck.attempts ?? 0);
  const nextUpdateAt = hasValidGeneratedAt
    ? new Date(generatedAtMs! + COOLDOWN_MS).toISOString()
    : null;

  // Refresh at most once every 12 hours. New practice inside the cooldown
  // queues up and is picked up on the next check after it expires.
  if (
    hasFeedback &&
    hasValidGeneratedAt &&
    Date.now() - generatedAtMs! < COOLDOWN_MS
  ) {
    return jsonResponse(200, {
      ...storedRecord,
      since_last_check: sinceLastCheck,
      next_update_at: nextUpdateAt,
      cached: true,
      reason: "cooldown",
    });
  }

  // Once the cooldown has passed, keep the snapshot only when there is
  // nothing new to talk about. Idle students never spend an AI call.
  if (hasFeedback && newAttempts === 0) {
    return jsonResponse(200, {
      ...storedRecord,
      since_last_check: sinceLastCheck,
      next_update_at: null,
      cached: true,
      reason: "unchanged",
    });
  }

  // Brand-new student with no attempts at all this week: nothing to report.
  if (Number(context.attempts ?? 0) === 0) {
    return jsonResponse(200, {
      week_start: week,
      week_end: weekEndFor(week),
      metrics,
      week_context: context,
      since_last_check: sinceLastCheck,
      deltas: {},
      feedback: null,
      next_update_at: null,
      cached: false,
      reason: "no_activity",
    });
  }

  // Compare with the previous check only. A first check simply reports that
  // there is no earlier snapshot - no week-based framing in the feedback.
  const comparison =
    storedRecord && isObject(storedRecord.metrics) ? storedRecord : null;
  const deltaLabel = "since your last check";
  const deltas = buildDeltas(metrics, comparison);
  const prompt = buildPrompt(metrics, deltas, sinceLastCheck, deltaLabel);

  const geminiKey = Deno.env.get("GEMINI_API_KEY_1")?.trim();
  const groqKey = Deno.env.get("GROQ_API_KEY_1")?.trim();
  let generated: Record<string, unknown> | null = null;
  let model = "";

  if (geminiKey) {
    generated = await callGemini(prompt, geminiKey);
    if (generated) model = GEMINI_MODEL;
  }
  if (!generated && groqKey) {
    generated = await callGroq(prompt, groqKey);
    if (generated) model = GROQ_MODEL;
  }
  if (!generated) {
    return jsonResponse(503, {
      error: "Feedback is not available right now. Please try again later.",
      retryable: true,
    });
  }

  const feedback = validateFeedback(generated, metrics);
  if (!feedback) {
    return jsonResponse(502, {
      error: "The feedback service returned an invalid response.",
      retryable: true,
    });
  }

  const { data: saved, error: saveError } = await api.admin.rpc(
    "save_student_weekly_feedback",
    {
      p_session_token: sessionToken,
      p_week_start: week,
      p_metrics: metrics,
      p_week_context: context,
      p_deltas: deltas,
      p_feedback: feedback,
      p_feedback_model: model,
    },
  );
  if (saveError) {
    return jsonResponse(503, {
      error: "Your feedback could not be saved. Please try again.",
      retryable: true,
    });
  }

  return jsonResponse(200, {
    week_start: week,
    week_end: weekEndFor(week),
    metrics,
    week_context: context,
    since_last_check: sinceLastCheck,
    deltas,
    feedback,
    feedback_model: model,
    generated_at: isObject(saved) ? saved.generated_at : null,
    next_update_at: new Date(Date.now() + COOLDOWN_MS).toISOString(),
    cached: false,
    reason: "generated",
  });
});
