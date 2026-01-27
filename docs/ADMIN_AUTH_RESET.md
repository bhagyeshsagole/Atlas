# Admin Auth Reset

How to delete users from Supabase auth without touching SQL tables directly.

## Dashboard (easiest)
- Go to Supabase Dashboard → Auth → Users.
- Find the user → **Delete**. This uses the service key under the hood and cleans up auth tables safely.

## Admin API (service_role key required)
- Use the service role key (never the anon/public key).
- Example:
  ```bash
  curl -X DELETE \
    -H "apikey: $SUPABASE_SERVICE_ROLE_KEY" \
    -H "Authorization: Bearer $SUPABASE_SERVICE_ROLE_KEY" \
    "https://$PROJECT_REF.supabase.co/auth/v1/admin/users/<user-id>"
  ```
- A 401/“Invalid API key” means you used the wrong key.
- A 500/23503 usually means public tables still reference `auth.users`; remove or null those FK rows first.

## Do NOT
- Do not run `curl` from the SQL editor (network calls are blocked).
- Do not truncate or update `auth.*` tables from the SQL editor unless you own the project and understand the risks.
