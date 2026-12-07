# Backend CI support

This directory contains the CI and scheduled-publication support scripts and
tests formerly stored with the private backend. Backend services, migrations,
and Worker source remain in NK2552003/alphajournal-private.

The TradeX workflows use the private repository as the source for backend CI
and Cloudflare deployment. They do not contain private credentials.

## Workflows

- ../.github/workflows/backend-ci.yml validates this support package on
  TradeX changes. Its manual backend test and Copilot storage jobs check out
  the latest private backend source.
- ../.github/workflows/supabase-market-sync.yml validates this package and
  schedules the market/news publications.
- ../.github/workflows/cloudflare-deploy.yml builds the public Flutter web
  client and deploys it with the private Worker source.

Backend checks are manual because the private repository no longer contains
workflow triggers. Run **Private Backend, Security & Copilot CI** after private
backend changes and select run_backend_tests.

## Required TradeX Actions secrets

- ALPHAJOURNAL_PRIVATE_REPO_TOKEN: fine-grained token with read-only
  Contents access to NK2552003/alphajournal-private.
- SUPABASE_ACCESS_TOKEN: required only for the manual Copilot storage deploy.
- CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID: required for Worker and
  web deployment.
- SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY: required for live market
  publication.

## Local market-pipeline checks

From the TradeX root:

    python3 -m unittest discover -s ci/backend-tools/test/scripts -p 'test_*.py' -v
    python3 ci/backend-tools/scripts/sync_market_pipeline.py --dry-run --symbols AAPL,RELIANCE.NS,BTC-USD --market-only

The dry run does not publish to Supabase.
