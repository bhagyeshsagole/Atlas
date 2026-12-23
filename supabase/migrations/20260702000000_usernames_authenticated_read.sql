-- Scope "usernames: anyone can read" to authenticated callers only.
-- It was created with using(true) (20260418000000_social.sql), which is
-- anon-readable — anyone with the public anon key, signed in or not,
-- could enumerate every username.

DROP POLICY IF EXISTS "usernames: anyone can read" ON public.usernames;
DROP POLICY IF EXISTS "usernames: authenticated can read" ON public.usernames;

CREATE POLICY "usernames: authenticated can read" ON public.usernames
  FOR SELECT
  USING (auth.role() = 'authenticated');
