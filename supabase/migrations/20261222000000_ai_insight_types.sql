-- Exercise analyses were never stored, because this check did not list their type.
alter table public.ai_insights
    drop constraint if exists ai_insights_insight_type_check;

alter table public.ai_insights
    add constraint ai_insights_insight_type_check
    check (insight_type in ('daily_mini', 'on_demand_weekly', 'on_demand_monthly', 'exercise_analysis'));
