-- ═══════════════════════════════════════════════════════════════
-- Migration 20260416013000: Coach Athlete Nickname
-- Adds a coach-scoped display name for each athlete relationship.
-- ═══════════════════════════════════════════════════════════════

ALTER TABLE public.coach_athlete_relationships
  ADD COLUMN IF NOT EXISTS athlete_nickname text;

-- ═══════════════════════════════════════════════════════════════
-- Done.
-- ═══════════════════════════════════════════════════════════════
