-- Fix social_shares FK: coaches exist in auth.users but NOT in public.users.
-- Dropping the FK constraints to public.users and re-pointing to auth.users
-- so coaches can insert shares (web → iOS pipeline).

ALTER TABLE public.social_shares
  DROP CONSTRAINT IF EXISTS social_shares_from_user_id_fkey,
  DROP CONSTRAINT IF EXISTS social_shares_to_user_id_fkey;

ALTER TABLE public.social_shares
  ADD CONSTRAINT social_shares_from_user_id_fkey
    FOREIGN KEY (from_user_id) REFERENCES auth.users(id) ON DELETE CASCADE,
  ADD CONSTRAINT social_shares_to_user_id_fkey
    FOREIGN KEY (to_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
