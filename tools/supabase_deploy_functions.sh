#!/usr/bin/env bash
set -euo pipefail

# Deploy ALL Supabase Edge Functions
# Usage: ./tools/supabase_deploy_functions.sh [function_name]
# If no function_name given, deploys all functions

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_REF="nqaodudipodgtrnxcknv"

# List of all functions to deploy
FUNCTIONS=(
  "openai-proxy"
  "parse_import"
)

if ! command -v supabase >/dev/null 2>&1; then
  echo "supabase CLI not found. Install from https://supabase.com/docs/reference/cli" >&2
  exit 1
fi

cd "$ROOT"

# Link if not already linked
if ! supabase status >/dev/null 2>&1; then
  echo "Linking to Supabase project: ${PROJECT_REF}"
  supabase link --project-ref "$PROJECT_REF"
fi

# Deploy specific function or all
if [[ $# -gt 0 ]]; then
  FUNC="$1"
  echo "Deploying: ${FUNC}"
  supabase functions deploy "$FUNC"
else
  echo "Deploying all functions..."
  for FUNC in "${FUNCTIONS[@]}"; do
    echo ""
    echo "--- Deploying: ${FUNC} ---"
    if [[ -d "${ROOT}/supabase/functions/${FUNC}" ]]; then
      supabase functions deploy "$FUNC"
    else
      echo "  SKIPPED: Function directory not found"
    fi
  done
fi

echo ""
echo "========================================"
echo "Listing deployed functions:"
supabase functions list
echo "========================================"

SUPABASE_URL="https://${PROJECT_REF}.supabase.co"
echo ""
echo "Base URL: ${SUPABASE_URL}/functions/v1/"
echo ""
echo "Required secrets (set via 'supabase secrets set KEY=VALUE'):"
echo "  - OPENAI_API_KEY"
