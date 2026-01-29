# Manual Test Guide: parse_import Edge Function (SERVER-ONLY)

## Important: Server-Only Architecture
The iOS app does NO local parsing. All parsing happens on this Edge Function.
If this function fails, the import fails — there is no fallback.

## Prerequisites
1. Deploy the function: `supabase functions deploy parse_import`
2. Set the OPENAI_API_KEY secret: `supabase secrets set OPENAI_API_KEY=sk-...`
3. Get an access token from your Supabase auth session

## Health Check
```bash
curl -i "https://nqaodudipodgtrnxcknv.supabase.co/functions/v1/parse_import/health" \
  -H "Authorization: Bearer <ACCESS_TOKEN>" \
  -H "apikey: <ANON_KEY>"
```

Expected: HTTP 200 with `{"ok":true,"function":"parse_import","version":2,...}`

## Test Cases

### 1. Pull-ups with reps only (bodyweight)
```bash
curl -X POST "https://nqaodudipodgtrnxcknv.supabase.co/functions/v1/parse_import/parse" \
  -H "Authorization: Bearer <ACCESS_TOKEN>" \
  -H "apikey: <ANON_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "Pull-ups: x8; x6; x5\nChin-ups: x10, x8",
    "preferred_unit": "kg",
    "timezone": "America/Los_Angeles"
  }'
```

Expected:
- Pull-ups parsed with 3 sets (reps: 8, 6, 5) and `weight_kg: null`
- Chin-ups parsed with 2 sets (reps: 10, 8) and `weight_kg: null`
- `confidence` should be > 0.6
- `debug_id` present in response

### 2. Multi-day block
```bash
curl -X POST "https://nqaodudipodgtrnxcknv.supabase.co/functions/v1/parse_import/parse" \
  -H "Authorization: Bearer <ACCESS_TOKEN>" \
  -H "apikey: <ANON_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "Tue Jan 20\nBack + Biceps\nDeadlift: 135lb x8; 185lb x6; 225lb x4\nBarbell Rows: 95lb x10; 115lb x8\n\nWed Jan 21\nChest + Triceps\nBench Press: 135lb x10; 155lb x8; 175lb x6",
    "preferred_unit": "lb",
    "timezone": "America/New_York"
  }'
```

Expected:
- 2 days parsed (Jan 20 and Jan 21)
- First day: "Back + Biceps" with Deadlift (3 sets) and Barbell Rows (2 sets)
- Second day: "Chest + Triceps" with Bench Press (3 sets)
- Weights converted to kg internally

### 3. Complex format (S1 notation)
```bash
curl -X POST "https://nqaodudipodgtrnxcknv.supabase.co/functions/v1/parse_import/parse" \
  -H "Authorization: Bearer <ACCESS_TOKEN>" \
  -H "apikey: <ANON_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "Leg Press\nS1 — 45.4 kg | 100 lb × 10 (Standard)\nS2 — 68.0 kg | 150 lb × 8 (Standard)\nS3 — 45.4 kg | 100 lb × 12 (Drop)",
    "preferred_unit": "kg",
    "timezone": "UTC"
  }'
```

Expected:
- Leg Press with 3 sets
- Set 1: weight_kg=45.4, reps=10, kind="standard"
- Set 2: weight_kg=68.0, reps=8, kind="standard"
- Set 3: weight_kg=45.4, reps=12, kind="drop"

### 4. Error case: Empty text
```bash
curl -X POST "https://nqaodudipodgtrnxcknv.supabase.co/functions/v1/parse_import/parse" \
  -H "Authorization: Bearer <ACCESS_TOKEN>" \
  -H "apikey: <ANON_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "",
    "preferred_unit": "kg",
    "timezone": "UTC"
  }'
```

Expected: HTTP 400 with `{"ok":false,"error":"Text cannot be empty.","debug_id":"..."}`

### 5. Error case: Unauthorized
```bash
curl -X POST "https://nqaodudipodgtrnxcknv.supabase.co/functions/v1/parse_import/parse" \
  -H "apikey: <ANON_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "Test",
    "preferred_unit": "kg",
    "timezone": "UTC"
  }'
```

Expected: HTTP 401 with `{"ok":false,"error":"Unauthorized","debug_id":"..."}`

## iOS App Test Scenarios

### Happy Path
1. Open Settings → Import Workout History
2. Paste multi-day test text
3. Tap "Preview Import"
4. Verify: Loading indicator shows "Parsing on server..."
5. Verify: Preview shows days/exercises/sets from SERVER
6. Tap "Import"
7. Check Stats tab updates immediately
8. Force quit and relaunch → sessions persist
9. Login on another device → sessions sync

### Network Error (Offline)
1. Enable Airplane Mode
2. Paste text and tap "Preview Import"
3. Verify: Error card shows "Unable to reach server..."
4. Verify: "Try Again" button is visible
5. Verify: NO local parsing happens, NO partial import
6. Disable Airplane Mode
7. Tap "Try Again" → should work

### Server Error
1. (Temporarily break the Edge Function or use invalid API key)
2. Paste text and tap "Preview Import"
3. Verify: Error card shows server error message
4. Verify: "Try Again" button is visible
5. Verify: NO local parsing, NO fallback

## Verification Checklist
- [ ] Pull-ups with `x8; x6` parse as reps with null weight_kg
- [ ] Multi-day block parses into multiple DayPlan entries with correct dates
- [ ] "S1 — 45.4 kg | 100 lb × 10 (Standard)" parses correctly
- [ ] Junk lines (totals, notes, separators) appear in unparsed_lines, not exercises
- [ ] Warmup sets have kind="warmup"
- [ ] Drop sets have kind="drop"
- [ ] Per-side exercises have qualifiers set
- [ ] Confidence score reflects parsing quality
- [ ] **Offline mode shows error, NO local fallback**
- [ ] **Server error shows error, NO local fallback**
- [ ] **debug_id is included in all responses**
- [ ] Imported sessions sync to device B after login

## Local Testing (before deploy)
```bash
cd /Users/bhagyeshsagole/dev/Atlas
supabase functions serve parse_import --env-file ./supabase/.env.local
```

Then test against `http://localhost:54321/functions/v1/parse_import/parse`
