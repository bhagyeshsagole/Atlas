#!/usr/bin/env bash
set -euo pipefail

# Deploy parse_import Edge Function to Supabase
# This is the SERVER-ONLY workout import parser

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FUNC="parse_import"
PROJECT_REF="nqaodudipodgtrnxcknv"

if ! command -v supabase >/dev/null 2>&1; then
  echo "supabase CLI not found. Install from https://supabase.com/docs/reference/cli" >&2
  exit 1
fi

echo "========================================"
echo "Deploying Supabase Edge Function: ${FUNC}"
echo "Project ref: ${PROJECT_REF}"
echo "========================================"

cd "$ROOT"

# Link if not already linked
if ! supabase status >/dev/null 2>&1; then
  echo "Linking to Supabase project..."
  supabase link --project-ref "$PROJECT_REF"
fi

# Deploy the function
echo "Deploying function..."
supabase functions deploy "$FUNC"

# List functions to verify deployment
echo ""
echo "Verifying deployment..."
supabase functions list | grep -E "(NAME|${FUNC})" || true

# Show health check command
SUPABASE_URL="https://${PROJECT_REF}.supabase.co"
echo ""
echo "========================================"
echo "Deployment complete!"
echo ""
echo "Health check (requires auth token):"
echo "  curl -i ${SUPABASE_URL}/functions/v1/${FUNC}/health \\"
echo "    -H 'Authorization: Bearer <ACCESS_TOKEN>' \\"
echo "    -H 'apikey: <ANON_KEY>'"
echo ""
echo "Test parse (requires auth token):"
echo "  curl -X POST ${SUPABASE_URL}/functions/v1/${FUNC}/parse \\"
echo "    -H 'Authorization: Bearer <ACCESS_TOKEN>' \\"
echo "    -H 'apikey: <ANON_KEY>' \\"
echo "    -H 'Content-Type: application/json' \\"
echo "    -d '{\"text\":\"Bench Press: 135lb x10\",\"preferred_unit\":\"lb\",\"timezone\":\"UTC\"}'"
echo "========================================"
