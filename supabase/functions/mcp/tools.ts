// What an assistant can ask. Every tool only reads, and every read names the owner of the key.

export type Settings = { url: string; key: string };
type Person = { id: string; health: boolean };
type Input = Record<string, unknown>;
type Row = Record<string, unknown>;

/** Something the assistant can correct. It sees the text. */
export class Refusal extends Error {}
/** The database didn't answer. */
export class Unavailable extends Error {}

export type Tool = { name: string; title: string; description: string; inputSchema: Row; needsHealth?: boolean; read: (reader: Reader, input: Input) => Promise<Row> };

const LONGEST = 366;
const PAGE = 1000;
const PAGES = 10;
const POUNDS = 2.2046226218;

const zone = { type: "string", description: "IANA time zone of the person, such as America/Chicago. UTC without it." };
const span = {
  from: { type: "string", description: "First day, YYYY-MM-DD. 30 days ago without it." },
  to: { type: "string", description: "Last day, YYYY-MM-DD. Today without it." },
  time_zone: zone,
};
const schema = (properties: Row, required: string[] = []) => ({ type: "object", properties, ...(required.length ? { required } : {}), additionalProperties: false });
const TYPES = ["lift", "run", "swim", "climb", "stretch", "other"];

export async function run(at: Settings, person: Person, tool: Tool, input: unknown): Promise<Row> {
  if (input !== undefined && (typeof input !== "object" || input === null || Array.isArray(input))) throw new Refusal("The arguments have to be an object.");
  const found = (input ?? {}) as Input, known = Object.keys(tool.inputSchema.properties as Row);
  const unknown = Object.keys(found).find((name) => !known.includes(name));
  if (unknown !== undefined) throw new Refusal(`Unknown argument. This tool takes ${known.join(", ")}.`);
  return await tool.read(new Reader(at, person, found.time_zone), found);
}

class Reader {
  readonly today: string;
  readonly zone: string;
  readonly notes: string[] = [];
  private format: Intl.DateTimeFormat;

  constructor(private at: Settings, readonly person: Person, zone: unknown) {
    if (zone !== undefined && typeof zone !== "string") throw new Refusal("time_zone has to be text.");
    this.zone = zone ?? "UTC";
    try {
      this.format = new Intl.DateTimeFormat("en-CA", { timeZone: this.zone, year: "numeric", month: "2-digit", day: "2-digit" });
    } catch {
      throw new Refusal("Unknown time_zone. Use an IANA name such as America/Chicago.");
    }
    this.today = this.day(new Date());
  }

  day(moment: Date | string): string {
    return this.format.format(typeof moment === "string" ? new Date(moment) : moment);
  }

  /** The rows of this person. The owner is part of every request, because the service key sees everyone. */
  async rows(table: string, select: string, filters: [string, string][], order: string, owner = "user_id"): Promise<Row[]> {
    const all: Row[] = [];
    for (let page = 0; page < PAGES; page++) {
      const query = new URLSearchParams([["select", select], [owner, `eq.${this.person.id}`], ...filters, ["order", order], ["limit", String(PAGE)], ["offset", String(page * PAGE)]]);
      const response = await fetch(`${this.at.url}/rest/v1/${table}?${query}`, { headers: { apikey: this.at.key, Authorization: `Bearer ${this.at.key}` } });
      if (!response.ok) {
        await response.body?.cancel();
        throw new Unavailable(`${table} ${response.status}`);
      }
      const found = await response.json() as Row[];
      all.push(...found);
      if (found.length < PAGE) return all;
    }
    this.notes.push("There is more than fits into one answer. Ask for fewer days.");
    return all;
  }

  records(kind: string): Promise<Row[]> {
    return this.rows("athlete_records", "payload", [["kind", `eq.${kind}`], ["deleted_at", "is.null"]], "happened_at.desc,id")
      .then((rows) => rows.map((row) => row.payload as Row));
  }

  range(input: Input, days = 30): { from: string; to: string } {
    const read = (name: string, fallback: string) => {
      const value = input[name];
      if (value === undefined) return fallback;
      if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) || shifted(value, 0) !== value) throw new Refusal(`${name} has to be a day such as 2026-01-31.`);
      return value;
    };
    const to = read("to", this.today), from = read("from", shifted(to, 1 - days));
    if (from > to) throw new Refusal("from has to be before to.");
    if (shifted(from, LONGEST) <= to) throw new Refusal(`Ask for ${LONGEST} days at most.`);
    return { from, to };
  }

  /** A day in the person's zone can begin up to 14 hours away from the same day in UTC, so this asks for a day more on both sides. */
  moments(column: string, { from, to }: { from: string; to: string }): [string, string][] {
    return [[column, `gte.${shifted(from, -1)}T00:00:00Z`], [column, `lt.${shifted(to, 2)}T00:00:00Z`]];
  }

  async units(): Promise<{ weight: "kg" | "lb"; distance: "km" | "mi" }> {
    const [user] = await this.rows("users", "preferred_unit,preferred_distance_unit", [], "id", "id");
    return { weight: user?.preferred_unit === "kg" ? "kg" : "lb", distance: String(user?.preferred_distance_unit ?? "km").startsWith("mi") ? "mi" : "km" };
  }

  finish(result: Row): Row {
    return { ...result, ...(this.notes.length ? { notes: [...new Set(this.notes)] } : {}) };
  }
}

function shifted(day: string, by: number): string {
  const date = new Date(`${day}T00:00:00Z`);
  if (Number.isNaN(date.getTime())) throw new Refusal("A day has to look like 2026-01-31.");
  date.setUTCDate(date.getUTCDate() + by);
  return date.toISOString().slice(0, 10);
}

const number = (value: unknown): number | null => typeof value === "number" && Number.isFinite(value) ? value : null;
const round = (value: number, digits = 1): number => Math.round(value * 10 ** digits) / 10 ** digits;
const sum = (values: (number | null)[]): number => values.reduce<number>((all, value) => all + (value ?? 0), 0);
const mass = (kg: number, unit: "kg" | "lb") => round(unit === "kg" ? kg : kg * POUNDS);
const one = (value: unknown): Row | undefined => (Array.isArray(value) ? value[0] : value ?? undefined) as Row | undefined;
const many = (value: unknown): Row[] => (Array.isArray(value) ? value : value ? [value] : []) as Row[];
/** Leaves out what isn't known, so that nothing unknown looks like a zero. */
const known = (row: Row): Row => Object.fromEntries(Object.entries(row).filter(([, value]) => value !== null && value !== undefined));

// Training -------------------------------------------------------------------------

const WORKOUT = "id,workout_type,workout_subtype,title,started_at,ended_at,duration_seconds,calories_burned,apple_health_id,"
  + "run_details(distance_km,avg_heart_rate),workout_sets(reps,weight_kg,is_warmup,exercises(name)),climbing_logs(grade_system,grade,result,attempts)";

async function workouts(reader: Reader, range: { from: string; to: string }, type?: string): Promise<Row[]> {
  const units = await reader.units();
  const found = await reader.rows("workouts", WORKOUT, [...reader.moments("started_at", range), ...(type ? [["workout_type", `eq.${type}`] as [string, string]] : [])], "started_at.desc,id");
  let hidden = 0;
  const rows = found.flatMap((row) => {
    const day = reader.day(String(row.started_at));
    if (day < range.from || day > range.to) return [];
    const sets = many(row.workout_sets).filter((set) => !set.is_warmup), climbs = many(row.climbing_logs), detail = one(row.run_details);
    // What only Apple Health knows is a health number. A session with sets or climbs from Atlas stays, without what Health measured.
    const isMeasured = row.apple_health_id !== null && !reader.person.health;
    if (isMeasured && !sets.length && !climbs.length) {
      hidden++;
      return [];
    }
    const seconds = number(row.duration_seconds) ?? (row.ended_at ? (Date.parse(String(row.ended_at)) - Date.parse(String(row.started_at))) / 1000 : null);
    const km = number(detail?.distance_km), exercises = new Map<string, Row[]>();
    for (const set of sets) {
      const name = String(one(set.exercises)?.name ?? "Unknown exercise");
      exercises.set(name, [...exercises.get(name) ?? [], set]);
    }
    return [known({
      day, type: row.workout_type, kind: row.workout_subtype, title: row.title,
      minutes: isMeasured || seconds === null || seconds <= 0 ? null : Math.round(seconds / 60),
      distance: isMeasured || km === null ? null : round(units.distance === "km" ? km : km * 0.621371, 2),
      distance_unit: isMeasured || km === null ? null : units.distance,
      kcal: isMeasured || !reader.person.health ? null : number(row.calories_burned),
      average_heart_rate: reader.person.health ? number(detail?.avg_heart_rate) : null,
      exercises: exercises.size ? [...exercises].map(([name, sets]) => {
        const top = sets.reduce((best, set) => (number(set.weight_kg) ?? 0) > (number(best.weight_kg) ?? 0) ? set : best);
        return known({ name, working_sets: sets.length, reps: sum(sets.map((set) => number(set.reps))), heaviest: number(top.weight_kg) ? mass(number(top.weight_kg)!, units.weight) : null, unit: number(top.weight_kg) ? units.weight : null });
      }) : null,
      climbs: climbs.length ? climbs.map((climb) => ({ grade: climb.grade, system: climb.grade_system, result: climb.result, attempts: climb.attempts })) : null,
    })];
  });
  if (hidden) reader.notes.push(`${hidden} workout${hidden === 1 ? "" : "s"} from Apple Health left out, because this key doesn't include body data.`);
  return rows;
}

async function exercise(reader: Reader, input: Input): Promise<Row> {
  if (typeof input.name !== "string") throw new Refusal("name has to be text, such as bench press.");
  // Only letters, digits and spaces reach the filter, where a star or a comma would mean something.
  const words = input.name.normalize("NFKC").replace(/[^\p{L}\p{N} ]/gu, " ").trim().split(/\s+/).filter(Boolean).slice(0, 6);
  if (!words.length || input.name.length > 80) throw new Refusal("name has to be the name of an exercise, such as bench press.");
  const range = reader.range(input, 180), units = await reader.units();
  const sets = await reader.rows("workout_sets", "reps,weight_kg,is_warmup,rpe,rir,set_kind,load_kind,is_each_hand,exercises!inner(name),workouts!inner(started_at,user_id)",
    [["exercises.name", `ilike.*${words.join("*")}*`], ...reader.moments("workouts.started_at", range)], "workout_id,set_number,id", "workouts.user_id");

  const names = new Map<string, Map<string, Row[]>>();
  for (const set of sets) {
    const day = reader.day(String(one(set.workouts)?.started_at));
    if (set.is_warmup || set.set_kind === "warmup" || day < range.from || day > range.to) continue;
    const name = String(one(set.exercises)?.name), days = names.get(name) ?? new Map<string, Row[]>();
    days.set(day, [...days.get(day) ?? [], set]);
    names.set(name, days);
  }
  if (!names.size) reader.notes.push("No working sets with this name in these days. The name may be different in Atlas, or the days too few.");
  const exercises = [...names].sort((a, b) => b[1].size - a[1].size).slice(0, 5).map(([name, days]) => ({
    name, unit: units.weight,
    sessions: [...days].sort(([a], [b]) => a < b ? 1 : -1).slice(0, 60).map(([day, sets]) => {
      const top = sets.reduce((best, set) => (number(set.weight_kg) ?? 0) > (number(best.weight_kg) ?? 0) ? set : best);
      const best = Math.max(0, ...sets.map((set) => oneRepMax(set) ?? 0));
      return known({
        day, working_sets: sets.length, reps: sum(sets.map((set) => number(set.reps))),
        heaviest: number(top.weight_kg) ? mass(number(top.weight_kg)!, units.weight) : null, heaviest_reps: number(top.reps),
        each_hand: top.is_each_hand ? true : null, load: top.load_kind && top.load_kind !== "external" ? top.load_kind : null,
        estimated_max: best ? mass(best, units.weight) : null,
      });
    }),
  }));
  if (names.size > 5) reader.notes.push(`${names.size} exercises match. These are the five with the most sessions.`);
  if (exercises.some((one) => one.sessions.some((session) => "estimated_max" in session))) reader.notes.push("estimated_max is Epley's estimate for one repetition, worked out from the best set of the day.");
  return reader.finish({ ...range, exercises });
}

/** The same estimate as in the app (Atlas/EnginesV2/Strength/Sets.swift). Body weight isn't known here, so only outside loads count. */
export function oneRepMax(set: Row): number | null {
  const kg = number(set.weight_kg), reps = number(set.reps);
  if (!kg || !reps || kg <= 0 || reps < 1 || reps > 15) return null;
  if ((set.load_kind ?? "external") !== "external" || !["normal", "failure"].includes(String(set.set_kind ?? "normal"))) return null;
  const rpe = number(set.rpe), spare = number(set.rir) ?? (rpe === null ? 0 : 10 - rpe), effort = reps + Math.max(0, spare);
  return effort === 1 ? kg : effort <= 15 ? kg * (1 + effort / 30) : null;
}

// Food -----------------------------------------------------------------------------

async function foodDays(reader: Reader, range: { from: string; to: string }): Promise<Row[]> {
  const [meals, drinks, answers] = await Promise.all([
    reader.rows("food_logs", "calories,protein_g,carbs_g,fat_g,fiber_g,logged_at", reader.moments("logged_at", range), "logged_at.desc,id"),
    reader.rows("intake_logs", "kind,amount,logged_at", [["kind", "in.(water,caffeine)"], ...reader.moments("logged_at", range)], "logged_at.desc,id"),
    reader.rows("nutrition_days", "day,is_complete", [["day", `gte.${range.from}`], ["day", `lte.${range.to}`]], "day"),
  ]);
  const complete = new Map(answers.map((row) => [String(row.day), row.is_complete === true]));
  const days = new Map<string, { meals: Row[]; drinks: Row[] }>();
  const put = (row: Row, part: "meals" | "drinks") => {
    const day = reader.day(String(row.logged_at));
    if (day < range.from || day > range.to) return;
    const found = days.get(day) ?? { meals: [], drinks: [] };
    found[part].push(row);
    days.set(day, found);
  };
  meals.forEach((row) => put(row, "meals"));
  drinks.forEach((row) => put(row, "drinks"));
  return [...days].sort(([a], [b]) => a < b ? 1 : -1).map(([day, { meals, drinks }]) => {
    const total = (column: string) => meals.some((meal) => number(meal[column]) !== null) ? Math.round(sum(meals.map((meal) => number(meal[column])))) : null;
    const drunk = (kind: string) => drinks.some((drink) => drink.kind === kind) ? Math.round(sum(drinks.filter((drink) => drink.kind === kind).map((drink) => number(drink.amount)))) : null;
    const unknown = meals.filter((meal) => number(meal.calories) === null).length;
    return known({
      day, meals: meals.length, kcal: total("calories"), protein_g: total("protein_g"), carbs_g: total("carbs_g"), fat_g: total("fat_g"), fiber_g: total("fiber_g"),
      water_ml: drunk("water"), caffeine_mg: drunk("caffeine"), is_complete: complete.get(day) ?? null, meals_without_kcal: unknown || null, is_today: day === reader.today ? true : null,
    });
  });
}

async function target(reader: Reader): Promise<Row | null> {
  const known = (await reader.records("food_target")).filter((one) => typeof one.since === "string" && one.since <= reader.today)
    .sort((a, b) => String(a.since) < String(b.since) ? 1 : -1)[0];
  if (known) return { kcal: known.kcal, protein_g: known.proteinG, since: known.since };
  const [older] = await reader.rows("nutrition_goals", "daily_calorie_target,daily_protein_target_g", [["is_active", "is.true"]], "updated_at.desc,id");
  return older ? { kcal: older.daily_calorie_target, protein_g: older.daily_protein_target_g } : null;
}

// Goals ----------------------------------------------------------------------------

async function goals(reader: Reader): Promise<Row[]> {
  const found = await reader.records("goal");
  if (!found.length) return [];
  const units = await reader.units();
  const lifts = found.flatMap((goal) => { const id = (one((goal.kind as Row)?.lift)?.exercise); return typeof id === "string" && /^[0-9a-f-]{36}$/i.test(id) ? [id] : []; });
  const names = new Map<string, unknown>();
  if (lifts.length) {
    // A goal can only be about an exercise from the person's own sets, so the name comes from there.
    for (const set of await reader.rows("workout_sets", "exercise_id,exercises(name),workouts!inner(user_id)", [["exercise_id", `in.(${lifts.join(",")})`]], "workout_id,id", "workouts.user_id")) {
      names.set(String(set.exercise_id).toLowerCase(), one(set.exercises)?.name);
    }
  }
  let hidden = 0;
  const all = found.flatMap((goal) => {
    const kind = Object.keys(goal.kind as Row ?? {})[0], detail = one((goal.kind as Row)?.[kind]) ?? {};
    if ((kind === "sleep" || kind === "weight") && !reader.person.health) {
      hidden++;
      return [];
    }
    const isMass = kind === "weight" || kind === "lift", unit = kind === "sleep" ? "hours a night" : kind === "run" ? "seconds" : units.weight;
    const show = (value: unknown) => { const amount = number(value); return amount === null ? null : isMass ? mass(amount, units.weight) : round(amount, 2); };
    const end = goal.end as Row | undefined, how = end && Object.keys(end)[0];
    const paused = many(goal.pauses).some((pause) => String(pause.from) <= reader.today && (!pause.to || String(pause.to) >= reader.today));
    return [known({
      about: kind, exercise: typeof detail.exercise === "string" ? names.get(detail.exercise.toLowerCase()) ?? null : null, distance_m: number(detail.meters),
      unit, start: show(goal.start), target: show(goal.target), started_on: goal.startedOn, planned_weeks: goal.length,
      state: how ?? (paused ? "paused" : "active"), ended_on: how ? one((end![how] as Row)?._0 ?? null) ?? null : null, leads: goal.leads === true ? true : null,
      finished_weeks: many(goal.closed).map((week) => {
        const mark = one(week.mark), slots = Array.isArray(week.slots) ? week.slots : [];
        return known({
          week: week.number, result: week.result, steps_done: slots.filter((slot) => slot === "done").length, steps_needed: week.needed, expected: show(mark?.expected),
          // A strap may have measured these nights, and its readings aren't passed on. The nights themselves are in get_body.
          measured: kind === "sleep" ? null : show(mark?.measured ?? week.measured),
        });
      }),
    })];
  });
  if (hidden) reader.notes.push(`${hidden} goal${hidden === 1 ? "" : "s"} about sleep or weight left out, because this key doesn't include body data.`);
  return all;
}

// Body -----------------------------------------------------------------------------

/** The days of a direct WHOOP connection. Null when the person didn't allow this, and empty without a connection. */
async function whoop(reader: Reader, days: [string, string][]): Promise<Row[] | null> {
  const [connection] = await reader.rows("wearable_connections", "assistants_at", [["provider", "eq.whoop"]], "provider");
  if (!connection) return [];
  if (!connection.assistants_at) return null;
  const found = await reader.rows("wearable_days",
    "day,recovery_score,hrv_rmssd_ms,resting_heart_rate,respiratory_rate,sleep_hours,sleep_need_hours,light_minutes,deep_minutes,rem_minutes,awake_minutes,sleep_performance,blood_oxygen,skin_temperature_c,strain,energy_kcal,steps,is_calibrating",
    [["provider", "eq.whoop"], ...days], "day.desc");
  return found.map((row) => known(Object.fromEntries(Object.entries(row).map(([name, value]) => [name, typeof value === "number" ? round(value) : name === "is_calibrating" && !value ? null : value]))));
}

async function body(reader: Reader, input: Input): Promise<Row> {
  const range = reader.range(input), units = await reader.units(), days: [string, string][] = [["day", `gte.${range.from}`], ["day", `lte.${range.to}`]];
  const [weights, nights, entries, measured, strap] = await Promise.all([
    reader.rows("body_weights", "day,kg,source", days, "day.desc,source.desc"),
    reader.records("night"),
    reader.rows("journal_entries", "day,tag,level", days, "day.desc,tag"),
    reader.rows("health_metrics", "date,sleep_hours,hrv_ms,resting_heart_rate,steps", [["date", `gte.${range.from}`], ["date", `lte.${range.to}`]], "date.desc"),
    whoop(reader, days),
  ]);
  const tags = new Map<string, Row[]>(), seen = new Set<string>();
  for (const entry of entries) tags.set(String(entry.day), [...tags.get(String(entry.day)) ?? [], known({ tag: entry.tag, level: entry.level })]);
  const typed = new Map(nights.map((night) => [String(night.day), Number(night.hours)]));
  // A night someone typed in corrects the measured one, as in the app.
  const measuredNights = measured.filter((row) => number(row.sleep_hours) !== null && !typed.has(String(row.date)));
  const slept = [
    ...[...typed].filter(([day]) => day >= range.from && day <= range.to).map(([day, hours]) => ({ day, hours: round(hours), source: "typed in" })),
    ...measuredNights.map((row) => ({ day: String(row.date), hours: round(Number(row.sleep_hours)), source: "Apple Health" })),
  ].sort((a, b) => a.day < b.day ? 1 : -1);
  const signals = measured.map((row) => known({
    day: String(row.date), hrv_ms: number(row.hrv_ms) === null ? null : round(Number(row.hrv_ms)),
    resting_pulse: number(row.resting_heart_rate) === null ? null : Math.round(Number(row.resting_heart_rate)), steps: number(row.steps),
  })).filter((day) => Object.keys(day).length > 1);
  reader.notes.push("The nights and signals come from Apple Health and are saved when Atlas is opened, so days can be missing. These numbers are for training, not for medical advice.");
  if (strap === null) reader.notes.push("This person has a WHOOP connection and hasn't allowed assistants to read it. They can change that in Atlas under Settings, WHOOP.");
  if (strap?.length) reader.notes.push("whoop is measured and scored by WHOOP. Its HRV is RMSSD and can't be compared with hrv_ms, which is SDNN.");
  return reader.finish({
    ...range,
    // "manual" sorts before "health", and what the person typed counts.
    weights: weights.flatMap((row) => { const day = String(row.day); if (seen.has(day)) return []; seen.add(day); return [{ day, weight: mass(Number(row.kg), units.weight), unit: units.weight }]; }),
    nights: slept, signals, ...(strap?.length ? { whoop: strap } : {}),
    journal: [...tags].map(([day, tags]) => ({ day, tags })),
  });
}

// The list -------------------------------------------------------------------------

export const TOOLS: Tool[] = [
  {
    name: "get_overview", title: "Last seven days",
    description: "The last seven days in short: workouts by type, food on average, the food target and all goals. Call this first. For single workouts, days or weeks use the other tools.",
    inputSchema: schema({ time_zone: zone }),
    read: async (reader) => {
      const range = { from: shifted(reader.today, -6), to: reader.today };
      const [sessions, food, aim, plans] = await Promise.all([workouts(reader, range), foodDays(reader, range), target(reader), goals(reader)]);
      const types = [...new Set(sessions.map((one) => String(one.type)))].map((type) => {
        const own = sessions.filter((one) => one.type === type), timed = own.filter((one) => one.minutes !== undefined);
        return known({ type, workouts: own.length, minutes: timed.length ? sum(timed.map((one) => number(one.minutes))) : null });
      });
      // Today isn't over, so it would pull the average down.
      const over = food.filter((day) => day.day !== reader.today && number(day.kcal) !== null);
      const mean = (column: string) => over.length ? Math.round(sum(over.map((day) => number(day[column]))) / over.length) : null;
      return reader.finish({
        ...range, time_zone: reader.zone, training: types,
        food: known({ days_with_food: over.length, average_kcal: mean("kcal"), average_protein_g: mean("protein_g"), target: aim }),
        goals: plans.filter((goal) => goal.state === "active" || goal.state === "paused"),
      });
    },
  },
  {
    name: "list_workouts", title: "Workouts",
    description: "Workouts of up to 366 days, newest first, with minutes, distance, exercises with their working sets and heaviest weight, and climbs. For one exercise over time use get_exercise.",
    inputSchema: schema({ ...span, type: { type: "string", enum: TYPES, description: "Only this type." } }),
    read: async (reader, input) => {
      if (input.type !== undefined && !TYPES.includes(String(input.type))) throw new Refusal(`type has to be one of ${TYPES.join(", ")}.`);
      const range = reader.range(input), found = await workouts(reader, range, input.type as string | undefined);
      if (found.length > 200) reader.notes.push(`${found.length} workouts match. These are the newest 200.`);
      return reader.finish({ ...range, count: found.length, workouts: found.slice(0, 200) });
    },
  },
  {
    name: "get_exercise", title: "One exercise over time",
    description: "Every session of an exercise by its name or a part of it, newest first: working sets, reps, the heaviest set and an estimated maximum. Looks back 180 days unless from is given.",
    inputSchema: schema({ name: { type: "string", description: "Name or a part of it, such as bench press." }, ...span }, ["name"]),
    read: exercise,
  },
  {
    name: "get_food", title: "Food by day",
    description: "Energy, protein, carbs, fat, fiber, water and caffeine for each day with something logged, and the current target. is_complete is the person's own answer to whether they logged everything.",
    inputSchema: schema(span),
    read: async (reader, input) => {
      const range = reader.range(input), [days, aim] = await Promise.all([foodDays(reader, range), target(reader)]);
      return reader.finish({ ...range, target: aim, days });
    },
  },
  {
    name: "get_goals", title: "Goals",
    description: "Goals with their start, target and each finished week. The current week is only known on the phone.",
    inputSchema: schema({ time_zone: zone }),
    read: async (reader) => reader.finish({ goals: await goals(reader) }),
  },
  {
    name: "get_body", title: "Weight, nights, signals and journal",
    description: "Weigh-ins, nights, HRV, resting pulse, steps and journal tags by day, and the days from WHOOP when the person allowed them.",
    inputSchema: schema(span), needsHealth: true,
    read: body,
  },
];
