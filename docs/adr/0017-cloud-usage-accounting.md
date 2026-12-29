# ADR-0017: Cloud Usage and Cost Accounting

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Users connecting BYOK cloud APIs need visibility into token consumption and estimated spending, without floating-point rounding errors or misleading promises that a client app can enforce hard server-side billing caps.

## Decision
Persist usage records locally in SQLite with provider, model, request ID, input/output/cached/reasoning token counts, duration, completion status, and `Decimal` estimated cost. Store pricing tables as versioned, dated, user-editable metadata (`PricingCatalog`) and display "Unavailable" when pricing is unknown rather than fabricating prices. Provide daily/monthly/provider/model summaries, configurable client-side budget warning thresholds, and JSON/CSV export. Explicitly disclose that client-side estimates and warnings are not authoritative provider billing and cannot enforce provider-side spend limits, and that local inference avoids API charges while still using hardware/electricity/battery.

## Alternatives Considered
1. **`Double` floating-point currency math:** Rejected due to binary rounding inaccuracies in monetary totals.

## Consequences
- Exact decimal accumulation, transparent pricing provenance, and honest billing disclaimers.

## Implementation Implications
- `Synora/Services/UsageAccounting/UsageAccountingService.swift`.
