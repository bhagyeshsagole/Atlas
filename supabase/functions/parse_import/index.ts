import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { v4 as uuidv4 } from "https://esm.sh/uuid@9.0.0";

// ============================================================================
// parse_import Edge Function (SERVER-ONLY PARSING)
// ============================================================================
// Parses messy workout text using OpenAI Structured Outputs (JSON Schema).
// Returns an ImportPlan that the iOS app can convert to SwiftData models.
//
// IMPORTANT: This is the ONLY place where workout import parsing happens.
// The iOS app does NOT do local parsing. If this fails, the import fails.
// ============================================================================

const FUNCTION_NAME = "parse_import";
const MAX_INPUT_CHARS = 30_000;
const MODEL = "gpt-4o-mini";

// Caps for parsed output
const MAX_DAYS = 14;
const MAX_EXERCISES_PER_DAY = 40;
const MAX_SETS_PER_EXERCISE = 60;
const MAX_UNPARSED_LINES = 80;

// ============================================================================
// Types
// ============================================================================

interface ParseRequest {
  text: string;
  preferred_unit: "kg" | "lb";
  timezone: string;
  default_date_hint?: string;
}

interface SetPlan {
  set_index: number;
  reps: number | null;
  weight_kg: number | null;
  weight_display: string | null;
  kind: "warmup" | "standard" | "drop" | "failure" | "unknown";
  notes: string | null;
}

interface ExercisePlan {
  name: string;
  qualifiers: string | null;
  sets: SetPlan[];
}

interface DayPlan {
  date_iso: string | null;
  label: string;
  exercises: ExercisePlan[];
}

interface ImportPlanMeta {
  source_text_hash: string;
  timezone: string;
  preferred_unit: "kg" | "lb";
  confidence: number;
}

interface ImportPlan {
  meta: ImportPlanMeta;
  days: DayPlan[];
  unparsed_lines: string[];
}

interface ValidationError {
  field: string;
  message: string;
}

// ============================================================================
// JSON Schema for OpenAI Structured Outputs
// ============================================================================

const importPlanSchema = {
  type: "object",
  required: ["meta", "days", "unparsed_lines"],
  additionalProperties: false,
  properties: {
    meta: {
      type: "object",
      required: ["source_text_hash", "timezone", "preferred_unit", "confidence"],
      additionalProperties: false,
      properties: {
        source_text_hash: { type: "string" },
        timezone: { type: "string" },
        preferred_unit: { type: "string", enum: ["kg", "lb"] },
        confidence: { type: "number" },
      },
    },
    days: {
      type: "array",
      items: {
        type: "object",
        required: ["date_iso", "label", "exercises"],
        additionalProperties: false,
        properties: {
          date_iso: { type: ["string", "null"] },
          label: { type: "string" },
          exercises: {
            type: "array",
            items: {
              type: "object",
              required: ["name", "qualifiers", "sets"],
              additionalProperties: false,
              properties: {
                name: { type: "string" },
                qualifiers: { type: ["string", "null"] },
                sets: {
                  type: "array",
                  items: {
                    type: "object",
                    required: [
                      "set_index",
                      "reps",
                      "weight_kg",
                      "weight_display",
                      "kind",
                      "notes",
                    ],
                    additionalProperties: false,
                    properties: {
                      set_index: { type: "integer" },
                      reps: { type: ["integer", "null"] },
                      weight_kg: { type: ["number", "null"] },
                      weight_display: { type: ["string", "null"] },
                      kind: {
                        type: "string",
                        enum: ["warmup", "standard", "drop", "failure", "unknown"],
                      },
                      notes: { type: ["string", "null"] },
                    },
                  },
                },
              },
            },
          },
        },
      },
    },
    unparsed_lines: {
      type: "array",
      items: { type: "string" },
    },
  },
};

// ============================================================================
// Utilities
// ============================================================================

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

const jsonResponse = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      ...corsHeaders,
    },
  });

const jsonError = (message: string, status = 400, debugId?: string) =>
  jsonResponse(
    debugId ? { ok: false, error: message, debug_id: debugId } : { ok: false, error: message },
    status
  );

const normalizeRoute = (pathname: string) => {
  const cleaned = pathname.replace(/\/+/g, "/");
  const prefix = `/${FUNCTION_NAME}`;
  if (cleaned.startsWith(prefix)) {
    const remainder = cleaned.slice(prefix.length);
    return remainder === "" ? "/" : remainder;
  }
  return cleaned === "" ? "/" : cleaned;
};

function simpleHash(str: string): string {
  let hash = 0;
  for (let i = 0; i < str.length; i++) {
    const char = str.charCodeAt(i);
    hash = ((hash << 5) - hash) + char;
    hash = hash & hash;
  }
  return Math.abs(hash).toString(16).padStart(8, "0");
}

// ============================================================================
// Server-Side Validation (STRICT)
// ============================================================================

function validateImportPlan(parsed: ImportPlan): ValidationError[] {
  const errors: ValidationError[] = [];

  // Must have at least 1 day
  if (!parsed.days || parsed.days.length === 0) {
    errors.push({ field: "days", message: "At least 1 day is required" });
    return errors; // Can't validate further without days
  }

  // Validate each day
  for (let dayIdx = 0; dayIdx < parsed.days.length; dayIdx++) {
    const day = parsed.days[dayIdx];

    // Day must have a label
    if (!day.label || day.label.trim() === "") {
      day.label = "Imported"; // Fix missing label
    }

    // Day must have at least 1 exercise
    if (!day.exercises || day.exercises.length === 0) {
      errors.push({
        field: `days[${dayIdx}].exercises`,
        message: `Day "${day.label}" must have at least 1 exercise`
      });
      continue;
    }

    // Validate each exercise
    for (let exIdx = 0; exIdx < day.exercises.length; exIdx++) {
      const exercise = day.exercises[exIdx];

      // Exercise must have a name
      if (!exercise.name || exercise.name.trim() === "") {
        errors.push({
          field: `days[${dayIdx}].exercises[${exIdx}].name`,
          message: "Exercise name is required"
        });
      }

      // Exercise must have at least 1 set
      if (!exercise.sets || exercise.sets.length === 0) {
        errors.push({
          field: `days[${dayIdx}].exercises[${exIdx}].sets`,
          message: `Exercise "${exercise.name}" must have at least 1 set`
        });
        continue;
      }

      // Validate set indices (must start at 1 and increment)
      for (let setIdx = 0; setIdx < exercise.sets.length; setIdx++) {
        const set = exercise.sets[setIdx];
        const expectedIndex = setIdx + 1;

        if (set.set_index !== expectedIndex) {
          // Auto-fix the index
          set.set_index = expectedIndex;
        }

        // Validate reps (must be positive if not null)
        if (set.reps !== null && set.reps < 0) {
          errors.push({
            field: `days[${dayIdx}].exercises[${exIdx}].sets[${setIdx}].reps`,
            message: "Reps must be non-negative"
          });
        }

        // Validate weight_kg (must be non-negative if not null)
        if (set.weight_kg !== null && set.weight_kg < 0) {
          errors.push({
            field: `days[${dayIdx}].exercises[${exIdx}].sets[${setIdx}].weight_kg`,
            message: "Weight must be non-negative"
          });
        }
      }
    }
  }

  return errors;
}

// ============================================================================
// OpenAI System Prompt
// ============================================================================

const systemPrompt = `You are a workout log parser. Extract structured workout data from messy text logs.

CRITICAL RULES:
1. You MUST extract at least 1 day with at least 1 exercise with at least 1 set. If you cannot, set confidence to 0.
2. Extract days, exercises, and sets from the input text.
3. If a line contains a date (e.g., "Tue Jan 20", "2024-01-20", "1/20"), create a new day entry with that date in YYYY-MM-DD format.
4. If no date is found, use null for date_iso and group under a single day with label "Imported".
5. For bodyweight exercises (pull-ups, chin-ups, dips, push-ups, planks, etc.), weight_kg MUST be null and weight_display should be "BW".
6. If text says "each" or "per side", set qualifiers to "per side" and keep weight as given (do NOT double it).
7. Convert all weights to kg. If input is in lb, convert: kg = lb / 2.20462. Keep weight_display as the original text.
8. Map tags: "Warmup"/"W"/"w/u" → "warmup", "Drop"/"DS"/"drop set" → "drop", "Failure"/"F" → "failure", otherwise "standard".
9. For patterns like "x8; x6" (reps only), these are bodyweight sets with null weight_kg.
10. For patterns like "135 lb x6; 155 lb x2", parse each as separate sets.
11. For patterns like "S1 — 45.4 kg | 100 lb × 10 (Standard)", extract weight_kg=45.4, weight_display="45.4 kg | 100 lb", reps=10, kind="standard".
12. Ignore lines that are clearly not workout data (totals, notes, separators, headers). Add them to unparsed_lines (max 80).
13. Exercise names should be cleaned: trim whitespace, collapse multiple spaces, capitalize properly.
14. Set confidence based on how well-structured the input is (0.0 = garbage, 1.0 = perfect).
15. Respect caps: max ${MAX_DAYS} days, max ${MAX_EXERCISES_PER_DAY} exercises per day, max ${MAX_SETS_PER_EXERCISE} sets per exercise.
16. set_index MUST start at 1 for each exercise and increment by 1 for each set.

OUTPUT FORMAT: JSON matching the provided schema exactly. All fields are required.`;

// ============================================================================
// Main Handler
// ============================================================================

serve(async (req) => {
  const debugId = uuidv4().slice(0, 8);
  const url = new URL(req.url);
  const route = normalizeRoute(url.pathname);

  // Handle CORS preflight
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }

  // Health check
  if (req.method === "GET") {
    const isHealth =
      route === "/" ||
      route === "/health" ||
      url.searchParams.get("health") === "1";
    if (isHealth) {
      return jsonResponse({
        ok: true,
        function: FUNCTION_NAME,
        ts: new Date().toISOString(),
        version: 2,
      });
    }
  }

  // Only POST to /parse or / is accepted
  if (req.method !== "POST" || (route !== "/parse" && route !== "/")) {
    return jsonError("Not found", 404, debugId);
  }

  // Check environment
  const openaiKey = Deno.env.get("OPENAI_API_KEY");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");

  if (!openaiKey || !supabaseUrl || !supabaseAnonKey) {
    console.error(`[${debugId}] Server misconfigured`);
    return jsonError(
      "Server misconfigured: missing required environment variables.",
      500,
      debugId
    );
  }

  // Auth check (REQUIRED)
  const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
    global: {
      headers: { Authorization: req.headers.get("Authorization") ?? "" },
    },
  });
  const {
    data: { user },
    error: userError,
  } = await supabaseClient.auth.getUser();

  if (userError || !user) {
    console.error(`[${debugId}] Unauthorized: ${userError?.message}`);
    return jsonError("Unauthorized", 401, debugId);
  }

  // Parse request body
  let payload: ParseRequest;
  try {
    payload = await req.json();
  } catch {
    return jsonError("Invalid JSON payload.", 400, debugId);
  }

  // Validate input
  if (!payload.text || typeof payload.text !== "string") {
    return jsonError("Missing or invalid 'text' field.", 400, debugId);
  }
  if (payload.text.trim().length === 0) {
    return jsonError("Text cannot be empty.", 400, debugId);
  }
  if (payload.text.length > MAX_INPUT_CHARS) {
    return jsonError(
      `Input too large. Maximum ${MAX_INPUT_CHARS} characters allowed.`,
      413,
      debugId
    );
  }
  if (!payload.preferred_unit || !["kg", "lb"].includes(payload.preferred_unit)) {
    return jsonError("Invalid 'preferred_unit'. Must be 'kg' or 'lb'.", 400, debugId);
  }
  if (!payload.timezone || typeof payload.timezone !== "string") {
    payload.timezone = "UTC";
  }

  const textHash = simpleHash(payload.text);
  console.log(`[${debugId}] Parsing ${payload.text.length} chars for user ${user.id.slice(0, 8)}...`);

  // Build user prompt
  let userPrompt = `Parse this workout log:\n\n${payload.text}`;
  if (payload.default_date_hint) {
    userPrompt += `\n\nDefault date hint (use if no date found): ${payload.default_date_hint}`;
  }
  userPrompt += `\n\nPreferred unit: ${payload.preferred_unit}`;
  userPrompt += `\nTimezone: ${payload.timezone}`;
  userPrompt += `\nSource hash: ${textHash}`;

  try {
    // Call OpenAI with Structured Outputs
    const openaiResponse = await fetch(
      "https://api.openai.com/v1/chat/completions",
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${openaiKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          model: MODEL,
          messages: [
            { role: "system", content: systemPrompt },
            { role: "user", content: userPrompt },
          ],
          temperature: 0.1,
          response_format: {
            type: "json_schema",
            json_schema: {
              name: "import_plan",
              strict: true,
              schema: importPlanSchema,
            },
          },
        }),
      }
    );

    if (!openaiResponse.ok) {
      const errorText = await openaiResponse.text();
      console.error(`[${debugId}] OpenAI error ${openaiResponse.status}:`, errorText.slice(0, 500));
      return jsonError(
        "AI parsing failed. Please try again.",
        502,
        debugId
      );
    }

    const openaiData = await openaiResponse.json();
    const content = openaiData.choices?.[0]?.message?.content;

    if (!content) {
      console.error(`[${debugId}] OpenAI returned empty content`);
      return jsonError("AI returned empty response. Please try again.", 502, debugId);
    }

    let parsed: ImportPlan;
    try {
      parsed = JSON.parse(content);
    } catch (parseError) {
      console.error(`[${debugId}] Failed to parse OpenAI JSON:`, content.slice(0, 500));
      return jsonError("AI returned invalid data. Please try again.", 502, debugId);
    }

    // Apply caps
    if (parsed.days.length > MAX_DAYS) {
      parsed.days = parsed.days.slice(0, MAX_DAYS);
    }
    for (const day of parsed.days) {
      if (day.exercises.length > MAX_EXERCISES_PER_DAY) {
        day.exercises = day.exercises.slice(0, MAX_EXERCISES_PER_DAY);
      }
      for (const exercise of day.exercises) {
        if (exercise.sets.length > MAX_SETS_PER_EXERCISE) {
          exercise.sets = exercise.sets.slice(0, MAX_SETS_PER_EXERCISE);
        }
      }
    }
    if (parsed.unparsed_lines.length > MAX_UNPARSED_LINES) {
      parsed.unparsed_lines = parsed.unparsed_lines.slice(0, MAX_UNPARSED_LINES);
    }

    // Ensure meta fields
    parsed.meta.source_text_hash = textHash;
    parsed.meta.timezone = payload.timezone;
    parsed.meta.preferred_unit = payload.preferred_unit;

    // STRICT SERVER-SIDE VALIDATION
    const validationErrors = validateImportPlan(parsed);
    if (validationErrors.length > 0) {
      console.error(`[${debugId}] Validation failed:`, validationErrors);
      return jsonError(
        `Invalid parse result: ${validationErrors[0].message}`,
        422,
        debugId
      );
    }

    console.log(`[${debugId}] Success: ${parsed.days.length} days, ${parsed.days.reduce((a, d) => a + d.exercises.length, 0)} exercises, confidence=${parsed.meta.confidence}`);

    return jsonResponse({ ok: true, parsed, debug_id: debugId });
  } catch (error) {
    const message = (error as Error).message ?? "Unknown error";
    console.error(`[${debugId}] Error:`, message);
    return jsonError("An unexpected error occurred. Please try again.", 500, debugId);
  }
});
