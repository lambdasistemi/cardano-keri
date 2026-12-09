# Data model (#699)

- **registry record (measurement fixture)**: a UTxO with a marker token
  (quantity one) and an inline datum naming at least the registry identity,
  the state script hash and the application policy; size stated in the report.
- **measurement row**: transaction (rotation | freeze) × variant (today |
  with record | with record + lookup) → size bytes, per-script memory and
  steps, totals, margins against the stated limits.
