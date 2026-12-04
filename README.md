# SIGNAL — Autonomous AI/Tech News Wire

Repo: https://github.com/KicKerBNU/tech-news

Local pipeline on this Mac: a **launchd** job runs the digest agent daily at **08:00 Europe/Lisbon**,
commits `digests/data.json`, pushes to GitHub, and emails subscribers. A Vue app on **Netlify**
polls that file for the public feed. No Railway / Express server.

## Architecture

```
launchd (this Mac, 08:00 Europe/Lisbon)
  → scripts/run-daily-digest.sh
       → python agent/news_digest.py
            → crawl agent/sources.json (RSS-first, HTML fallback)
            → cheap LLM refine (Haiku / gpt-5-nano, no web_search)
       → git commit + push digests/data.json
       → send_newsletter.py

Netlify (Vue webapp + subscribe/unsubscribe functions)
  → polls raw.githubusercontent.com/.../digests/data.json

Other local projects
  → read digests/data.json directly (no HTTP API)
```

Discovery is free (HTTP crawl). The LLM only picks and rewrites 2–5 stories from
that candidate list, so daily cost stays near one short completion.

## 1. Local setup

```bash
cd /Users/evertonbuzzi/Dev/signal-news-agent
cp .env.example .env   # fill ANTHROPIC_API_KEY, RESEND_*, etc.
python3 -m pip install -r agent/requirements.txt
```

Git push uses your normal GitHub credentials for this repo (SSH or credential helper).
Mac must be awake/on around 08:00 Lisbon for the scheduled run.

### Install the daily schedule

```bash
./scripts/install-local-schedule.sh
```

launchd fires in **UTC** at **07:00 / 08:00** (Lisbon 08:00 primary window) and again later
(**10/12/14/16/18 UTC**) for same-day catch-up if today’s digest is still missing. The script
no-ops once `digests/data.json` already has today’s entry.

### Manual run (any time)

```bash
DIGEST_SKIP_LISBON_GATE=1 ./scripts/run-daily-digest.sh
# or
./scripts/run-daily-digest.sh --force-now
```

Logs: `logs/digest-YYYYMMDD.log` and `logs/launchd.*.log`.

## 2. Data URL (Netlify webapp)

`webapp/src/App.vue` / the digest repository already points at:

```
https://raw.githubusercontent.com/KicKerBNU/tech-news/master/digests/data.json
```

Nothing to change — once the local job pushes to `master`, the site picks it up.
Override with Netlify env `VITE_DATA_URL` if you fork the repo.

## 3. Deploy the site to Netlify (optional / already done)

- New site from Git → pick this repo
- Netlify reads `netlify.toml` (base: `webapp`, build: `yarn build`, publish: `webapp/dist`)
- For newsletter subscribe/unsubscribe, set on Netlify: `RESEND_API_KEY`, `UNSUBSCRIBE_SECRET`

## 4. Newsletter (email digest)

Subscribers enter their email on the site; after each daily digest run, Resend emails them.
**No database** — subscribers are [Resend Contacts](https://resend.com/docs/dashboard/audiences/contacts).

Local `.env` needs `RESEND_API_KEY`, `RESEND_FROM_EMAIL`, `UNSUBSCRIBE_SECRET`, `SITE_URL`.

## Digest quality: crawl + refine (no paid search)

The agent **crawls** preferred outlets, then uses a cheap LLM **without** web_search
to pick and rewrite 2–5 stories for **non-technical** readers (plain language, human stakes).

### Preferred outlets (`agent/sources.json`)

Edit anytime — the next run loads it automatically.

| Field | Purpose |
|-------|---------|
| `preferred[].name` | Outlet name cited in the digest |
| `preferred[].url` | Homepage / listing page (HTML fallback) |
| `preferred[].rss` | Optional RSS/Atom feed |
| `avoid` | Weak aggregators not to cite as primary |

### Deduping

Each run loads the last **2** digests, excludes near-duplicates in the prompt, and rejects
model output that still rehashes recent coverage.

### Model fallback

1. Crawl preferred sources (no LLM)
2. Claude Haiku refine — up to 2 attempts, **no tools**
3. If both fail → OpenAI `gpt-5-nano` — up to 2 attempts
4. Empty / placeholder digests are rejected

## Repo layout

```
scripts/
  run-daily-digest.sh              Local orchestrator (digest → git → newsletter)
  install-local-schedule.sh        Installs launchd agent
  com.kickerbnu.signal-digest.plist

agent/
  news_digest.py        Crawl → cheap LLM refine
  crawl_sources.py      RSS-first / HTML fallback crawler
  sources.json          Preferred / avoid outlets
  send_newsletter.py    Resend batch email
  email_template.py

digests/data.json       Digest history (newest first) — consumed by Netlify + local apps
webapp/                 Vue site on Netlify
netlify/functions/      Subscribe / unsubscribe
```

## Notes

- **Same-day idempotency** — if today's UTC digest already exists, the agent skips unless
  `FORCE_DIGEST=true`.
- **Raw GitHub caching** — `raw.githubusercontent.com` may lag a few minutes.
- **Uninstall schedule:** `launchctl bootout gui/$(id -u)/com.kickerbnu.signal-digest`
  and remove `~/Library/LaunchAgents/com.kickerbnu.signal-digest.plist`.
