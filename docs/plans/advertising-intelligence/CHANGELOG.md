# Changelog: advertising intelligence plan

## 2026-12-30 (second revision)
- Auth corrected to a **service account** added as a user in Google Ads (Google recommends
  it over single-user OAuth); developer-token header is ignored; no manager account needed.
  The earlier "7-day refresh token" note was removed (not confirmed in Google's docs).
- RUNBOOK §5 rewritten: Cloud project, Explorer, brand verification and Basic, service
  account, Secrets Manager.
- ROADMAP §0: MVP that launches the pilot from eks-prod, created paused, with the owner's approval.

## 2026-12-30
- First draft: campaign proposal (Standard Shopping, foot pegs), console runbook, architecture,
  roadmap M1–M8 and backlog, status. Google facts checked on developers.google.com and
  support.google.com: API v26 is current; developer tokens were retired on 2026-09-09 and
  access levels now belong to the Cloud project; Keyword Planner needs Basic access.
